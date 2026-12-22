// SPDX-License-Identifier: GPL-3.0-or-later

// Manual schema check. Do not construct an application, a session manager
// or a library here. Those objects can change the account and local state.
// All output is restricted to fixed labels, flags and HTTP status codes.
internal class AccountContract : Object {
    private Kitsune.ApiClient client;
    internal string step = "profile";
    private const int SAMPLE = 5;
    private const string HISTORY = "/accounts/users/me/views/history?page=%d&limit=%d";

    private DateTime? reference_utc;

    internal AccountContract (Kitsune.ApiTransport transport, DateTime? reference_utc = null) {
        client = new Kitsune.ApiClient (transport);
        this.reference_utc = reference_utc?.to_utc ();
    }

    private static Json.Object? child (Json.Object? value, string key) {
        if (value == null || !value.has_member (key)) {
            return null;
        }
        var node = value.get_member (key);
        return node.get_node_type () == Json.NodeType.OBJECT ? node.get_object () : null;
    }

    private static bool has_personal_rating (Json.Object? object) {
        if (object == null) {
            return false;
        }
        foreach (var key in new string[] {"user_rating", "my_rating", "own_rating", "user_score",
                                          "my_score", "own_score", "personal_rating"}) {
            if (object.has_member (key)) {
                return true;
            }
        }
        // A bare score on an aggregate is not an individual rating.
        if (object.has_member ("distribution")) {
            return object.has_member ("own");
        }
        if (!object.has_member ("release_id") || !object.has_member ("score")) {
            return false;
        }
        try {
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (object);
            new Kitsune.OwnRating.from_json (node);
            return true;
        } catch (Kitsune.CoreError error) {
            return false;
        }
    }

    internal HashTable<string, bool> results = new HashTable<string, bool> (str_hash, str_equal);

    private void report (string name, bool value) {
        results[name] = value;
    }

    private static void check_owner (Kitsune.ViewHistoryEntry item, int uid) throws IOError {
        if (item.user_id != 0 && item.user_id != uid) {
            throw new IOError.INVALID_DATA ("History owner mismatch");
        }
    }

    private static bool complete_counts (Json.Object? counts) {
        if (counts == null) {
            return false;
        }
        foreach (var key in new string[] {"today", "yesterday", "week", "month", "watched", "unwatched"}) {
            var value = counts.get_member (key);
            if (!has_type (value, typeof (int64)) || value.get_int () < 0 || value.get_int () > int.MAX) {
                return false;
            }
        }
        return true;
    }

    private async int history (int uid) throws Error {
        step = "history";
        var seen = new GenericSet<string> (str_hash, str_equal);
        DateTime? last = null;
        bool ordered = true;
        bool different_dates = false;
        bool distinct = true;
        bool dated = true;
        bool progress = true;
        bool has_nested = false;
        bool personal = false;
        bool aggregate = false;
        int release = 0;
        int pages = 1;
        int total = -1;
        int rows = 0;
        Json.Object? counts = null;
        for (int page = 1; page <= int.min (2, pages); page++) {
            // Validate both pages exactly as the regular client does. Inspect
            // the raw fields before the model drops unrecognized rating keys.
            var response = yield client.transport.request_json ("GET", HISTORY.printf (page, SAMPLE));
            if (response.status != 200 || response.body == null) {
                throw new IOError.INVALID_DATA ("Incomplete history");
            }
            var slice = Kitsune.ApiClient.decode_history_page (response.body, page, SAMPLE);
            var root = response.body.get_object ();
            var meta = root.get_object_member ("meta");
            int reported = slice.has_total ? slice.meta.total : -1;
            step = "pagination";
            if (page == 1) {
                report ("history.pagination", true);
                counts = child (meta, "counts");
                report ("history.counts", counts != null);
                report ("history.complete_counts", complete_counts (counts));
                pages = int.max (1, slice.meta.last_page);
                total = reported;
            } else if (slice.meta.last_page != pages || reported != total) {
                throw new IOError.INVALID_DATA ("Unstable pagination");
            }
            rows += slice.entries.length;
            if (total >= 0 && (page == pages ? rows != total : rows >= total)) {
                throw new IOError.INVALID_DATA ("Incomplete history sample");
            }
            foreach (var item in slice.entries) {
                check_owner (item, uid);
                progress &= item.has_progress;
                distinct &= seen.add (item.release_episode_id);
                var date = new DateTime.from_iso8601 (item.updated_at, null);
                dated &= date != null;
                if (date != null && last != null) {
                    int order = date.compare (last);
                    ordered &= order <= 0;
                    different_dates |= order != 0;
                }
                last = date;
                if (release == 0 && item.release_episode != null) {
                    release = item.release_episode.release_id;
                }
            }
            foreach (var node in root.get_array_member ("data").get_elements ()) {
                var entry = node.get_object ();
                var episode = child (entry, "release_episode");
                var title = child (episode, "release");
                has_nested |= title != null;
                var rating = child (title, "rating");
                aggregate |= rating != null && rating.has_member ("distribution");
                personal |= has_personal_rating (entry) || has_personal_rating (episode) ||
                    has_personal_rating (title) || has_personal_rating (rating);
            }
        }
        report ("history.nested_release", has_nested);
        report ("history.rating_field", aggregate);
        report ("history.known_personal_rating_fields", personal);
        report ("history.nonempty_sample", seen.length > 0);
        report ("history.progress_fields", seen.length > 0 && progress);
        report ("history.timestamps", seen.length > 0 && dated);
        report ("history.second_page_checked", pages > 1);
        report ("history.descending_sample", seen.length > 1 && dated && different_dates && ordered);
        report ("history.distinct_sample", seen.length > 1 && distinct);
        // An empty filtered page is meaningful if its explicit total
        // agrees with the unfiltered counts for this same snapshot.
        bool valid_counts = complete_counts (counts);
        report ("history.status_counts_cover_history", valid_counts && total >= 0 &&
            counts.get_int_member ("watched") + counts.get_int_member ("unwatched") == total);
        step = "period filters";
        bool period_totals = valid_counts;
        int observed = 0;
        bool in_period = true;
        foreach (string period in new string[] {"today", "yesterday", "week", "month"}) {
            var now = reference_utc ?? new DateTime.now_utc ();
            var today = new DateTime.utc (now.get_year (), now.get_month (), now.get_day_of_month (), 0, 0, 0);
            var first_day = today.add_days (period == "today" ? 0 : period == "yesterday" ? -1 :
                period == "week" ? -6 : -29);
            var end = period == "yesterday" ? today : today.add_days (1);
            var slice = yield client.get_filtered_history (1, 1, period, null);
            period_totals = period_totals && slice.has_total && slice.meta.total == counts.get_int_member (period);
            foreach (var item in slice.entries) {
                check_owner (item, uid);
                var date = new DateTime.from_iso8601 (item.updated_at, null);
                observed++;
                in_period &= date != null && date.compare (first_day) >= 0 && date.compare (end) < 0;
            }
        }
        report ("history.period_filters_decoded", true);
        report ("history.period_totals_match_counts", period_totals);
        report ("history.period_sample_available", observed > 0);
        report ("history.all_period_samples_available", observed == 4);
        report ("history.period_sample_within_utc_bounds", observed > 0 && in_period);
        step = "status filters";
        observed = 0;
        bool matches = true;
        bool status_totals = valid_counts;
        foreach (string status in new string[] {"watched", "unwatched"}) {
            var slice = yield client.get_filtered_history (1, 1, null, status);
            status_totals = status_totals && slice.has_total && slice.meta.total == counts.get_int_member (status);
            foreach (var entry in slice.entries) {
                check_owner (entry, uid);
                observed++;
                matches &= entry.has_progress;
                if (entry.has_progress && entry.is_watched != (status == "watched")) {
                    throw new IOError.INVALID_DATA ("Unexpected status");
                }
            }
        }
        report ("history.status_filters_decoded", true);
        report ("history.status_totals_match_counts", status_totals);
        report ("history.status_sample_available", observed > 0);
        report ("history.both_status_samples_available", observed == 2);
        report ("history.status_sample_matches", observed > 0 && matches);
        return release;
    }

    private static bool has_type (Json.Node? node, Type type) {
        return node != null && node.get_node_type () == Json.NodeType.VALUE && node.get_value_type () == type;
    }

    private static bool valid_time (Json.Node? node) {
        return (has_type (node, typeof (int64)) && node.get_int () >= 0) ||
            (has_type (node, typeof (double)) && node.get_double ().is_finite () && node.get_double () >= 0);
    }

    private async void timecodes (int uid) throws Error {
        step = "timecodes";
        var result = yield client.get_timecodes ();
        var rows = result.get_array ();
        bool tuples = false;
        bool objects = false;
        bool dates = false;
        bool undated = false;
        bool iso = false;
        bool numeric = false;
        bool unexpected = false;
        var seen = new GenericSet<string> (str_hash, str_equal);
        foreach (var row in rows.get_elements ()) {
            Json.Node? date = null;
            Json.Node? id = null;
            Json.Node? seconds;
            Json.Node? watched;
            if (row.get_node_type () == Json.NodeType.ARRAY && row.get_array ().get_length () >= 3) {
                tuples = true;
                var tuple = row.get_array ();
                id = tuple.get_element (0);
                seconds = tuple.get_element (1);
                watched = tuple.get_element (2);
                if (tuple.get_length () >= 4) {
                    date = tuple.get_element (3);
                }
            } else if (row.get_node_type () == Json.NodeType.OBJECT) {
                objects = true;
                var object = row.get_object ();
                var owner = object.get_member ("user_id");
                if (owner != null && (!has_type (owner, typeof (int64)) || owner.get_int () != uid)) {
                    throw new IOError.INVALID_DATA ("Timecode owner mismatch");
                }
                foreach (var key in new string[] {"episode_id", "release_episode_id", "id"}) {
                    var value = object.get_member (key);
                    if (has_type (value, typeof (string)) && value.get_string ().length > 0) {
                        id = value;
                        break;
                    }
                }
                seconds = object.get_member ("time");
                watched = object.get_member ("is_watched");
                date = object.get_member ("updated_at");
            } else {
                throw new IOError.INVALID_DATA ("Unexpected timecode");
            }
            // A date on a malformed or duplicate row cannot establish the
            // timestamp contract used for normal progress reconciliation.
            if (!has_type (id, typeof (string)) || id.get_string ().strip () == "" ||
                !valid_time (seconds) || !has_type (watched, typeof (bool)) || !seen.add (id.get_string ())) {
                throw new IOError.INVALID_DATA ("Invalid timecode row");
            }
            bool present = date != null && date.get_node_type () != Json.NodeType.NULL;
            dates |= present;
            undated |= !present;
            if (present) {
                if (has_type (date, typeof (string))) {
                    var parsed = new DateTime.from_iso8601 (date.get_string (), null);
                    iso |= parsed != null;
                    unexpected |= parsed == null;
                } else if (valid_time (date)) {
                    numeric = true;
                } else {
                    unexpected = true;
                }
            }
        }
        report ("timecodes.nonempty_sample", rows.get_length () > 0);
        report ("timecodes.tuples", tuples);
        report ("timecodes.objects", objects);
        report ("timecodes.timestamp_slot_present", dates);
        report ("timecodes.iso_timestamp", iso);
        report ("timecodes.numeric_timestamp", numeric);
        report ("timecodes.unrecognized_timestamp", unexpected);
        report ("timecodes.rows_without_timestamp", undated);
    }

    internal async void inspect (bool history_only = false) throws Error {
        results.remove_all ();
        // Check the saved login without starting automatic session recovery.
        // An expired login must stop here before reading any library data.
        step = "profile";
        int uid = (yield client.get_profile ()).id;
        report ("profile.accepted", true);
        int release = yield history (uid);
        if (history_only) {
            return;
        }
        if (release > 0) {
            step = "rating";
            yield client.get_own_rating (release);
            report ("rating.response_decoded", true);
        }
        yield timecodes (uid);
        step = "collections";
        var entries = yield client.get_collection_ids ();
        var by_id = new HashTable<int, string> (direct_hash, direct_equal);
        bool multiple = false;
        bool known = true;
        foreach (var entry in entries) {
            var status = entry.type_of_collection;
            multiple |= by_id.contains (entry.release_id) && by_id[entry.release_id] != status;
            known &= Kitsune.CollectionRegistry.find_by_type (status) != null;
            by_id[entry.release_id] = status;
        }
        report ("collections.nonempty_sample", entries.length > 0);
        report ("collections.recognized_statuses", entries.length > 0 && known);
        report ("collections.multiple_statuses_observed", multiple);
    }
}
