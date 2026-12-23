// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class HomeRow : Object {
        internal HomeEntry entry;
        internal int rank;
        internal string group = "";
        internal int score;
        internal double position;

        internal bool playable {
            get { return entry.published > 0 && !WatchPositions.is_completed (position, entry.duration); }
        }

        internal static int compare (HomeRow a, HomeRow b) {
            if (a.rank != b.rank) return a.rank - b.rank;
            if (a.score != b.score) return b.score - a.score;
            int by_name = a.entry.release.name.main.collate (b.entry.release.name.main);
            return by_name != 0 ? by_name : a.entry.release.id - b.entry.release.id;
        }
    }

    internal class HomeActivity : Object {
        internal int id;
        internal double updated;
        internal double unfinished;
        internal double ordinal;
        internal double position;
        internal double completed;
    }

    internal class HomeHistory : BackgroundJob {
        private WatchPositionsSnapshot? snapshot;
        private Tag? dropped;
        internal GenericArray<HomeActivity> result = new GenericArray<HomeActivity> ();

        internal HomeHistory (Library library) {
            snapshot = library.positions.snapshot ();
            dropped = library.tags_snapshot ()?.find ("abandoned");
        }

        protected override void compute (Cancellable? cancel) throws Error {
            if (snapshot == null) return;
            var current = new HashTable<int,HomeActivity> (direct_hash, direct_equal);
            foreach (var key in snapshot.keys) {
                if (cancel != null) cancel.set_error_if_cancelled ();
                int split = key.index_of_char ('_');
                int id = 0;
                double ordinal = 0;
                if (split < 1 || !int.try_parse (key.substring (0, split), out id) || id <= 0 ||
                    !PositionKey.parse_ordinal (key.substring (split + 1), out ordinal)) continue;
                var entry = snapshot.lookup (key);
                if (entry == null || entry.position == 0) continue;
                var item = current[id];
                if (item == null) {
                    if (dropped != null && dropped.contains_release (id)) continue;
                    item = new HomeActivity ();
                    item.id = id;
                    current[id] = item;
                    result.add (item);
                }
                item.updated = double.max (item.updated, entry.updated_at);
                if (entry.position == -1) {
                    item.completed = double.max (item.completed, ordinal);
                } else if (entry.position > 0 && entry.updated_at >= item.unfinished) {
                    item.unfinished = entry.updated_at;
                    item.position = entry.position;
                    item.ordinal = ordinal;
                }
            }
            result.sort ((a,b) => {
                if ((a.position > 0) != (b.position > 0)) return a.position > 0 ? -1 : 1;
                double delta = a.position > 0 ? b.unfinished - a.unfinished : b.updated - a.updated;
                return delta > 0 ? 1 : delta < 0 ? -1 : a.id - b.id;
            });
        }
    }

    // One snapshot per update. A favorite can also belong to a collection.
    internal class HomeLibrary : Object {
        private const string[] ORDER = { "favorites", "watching", "watched", "postponed", "abandoned", "planned" };
        private Tag?[] groups = new Tag?[ORDER.length];
        private Library library;
        private bool allow_adult;

        internal HomeLibrary (Library library, bool allow_adult) {
            this.library = library;
            this.allow_adult = allow_adult;
            var tags = library.tags_snapshot ();
            if (tags != null) {
                for (int i = 0; i < ORDER.length; i++) groups[i] = tags.find (ORDER[i]);
            }
        }

        internal bool allowed (Release release) {
            return release.id > 0 && (allow_adult || !release.is_adult);
        }

        internal HomeRow[] rank (HomeEntry[] entries) {
            var rows = new GenericArray<HomeRow> ();
            var seen = new GenericSet<int> (direct_hash, direct_equal);
            foreach (var entry in entries) {
                int id = entry.release.id;
                if (!allowed (entry.release) || !seen.add (id)) continue;
                var row = new HomeRow ();
                row.entry = entry;
                if (entry.published > 0) row.position = library.positions.get_position (id, entry.published);
                row.score = library.rating_history.score_for (id) ?? 0;
                row.rank = groups.length;
                for (int i = 0; i < groups.length; i++) {
                    if (groups[i] != null && groups[i].contains_release (id)) {
                        row.rank = i;
                        row.group = TagStyle.display_name (groups[i]);
                        break;
                    }
                }
                rows.add (row);
            }
            rows.sort (HomeRow.compare);
            return rows.data;
        }

        internal HomeSlide? candidate (HomeActivity activity, Release release, double published) {
            if (!allowed (release)) return null;
            Episode? next = null;
            Episode? partial = null;
            double completed = activity.completed;
            foreach (var ep in release.episodes) {
                if (ep.ordinal == activity.ordinal && activity.position > 0) {
                    if (!WatchPositions.is_completed (activity.position, ep.duration ?? 0)) partial = ep;
                    else completed = double.max (completed, ep.ordinal);
                }
            }
            foreach (var ep in release.episodes) {
                if (ep.ordinal > completed && (next == null || ep.ordinal < next.ordinal)) next = ep;
            }
            var episode = partial ?? next;
            double ordinal = episode != null ? episode.ordinal : 0;
            if (partial == null && published == completed + 1 && (ordinal == 0 || published < ordinal)) {
                ordinal = published;
                episode = null;
            }
            if (ordinal <= 0 || (partial == null && (completed <= 0 || ordinal > completed + 1))) return null;
            var slide = new HomeSlide ();
            slide.release_id = release.id;
            slide.ordinal = ordinal;
            slide.heading = partial != null ? _("Continue watching") :
                ordinal == published ? _("New episode available") : _("Return to title");
            slide.title = release.name.main;
            slide.subtitle = episode != null ? episode.name ?? "" : "";
            slide.action = _("Episode %s").printf (EpisodeFlows.format_ordinal (ordinal));
            slide.image = MediaUrl.resolve (episode != null ? episode.preview : null) ??
                MediaUrl.resolve (release.poster ?? release.poster_preview) ?? "";
            if (partial != null && (partial.duration ?? 0) > 0) {
                slide.progress = activity.position / partial.duration;
                int minutes = (int) Math.ceil ((partial.duration - activity.position) / 60);
                slide.remaining = _("Remaining: %d min").printf (minutes);
            }
            return slide;
        }
    }
}
