// SPDX-License-Identifier: GPL-3.0-or-later

private void test_collection_registry_has_exact_server_collections () {
    var collections = Kitsune.CollectionRegistry.all ();
    assert (collections.length == 5);

    string[] types = {"WATCHING", "WATCHED", "PLANNED", "POSTPONED", "ABANDONED"};
    string[] tags = {"watching", "watched", "planned", "postponed", "abandoned"};
    for (int index = 0; index < types.length; index++) {
        assert (collections[index].api_type == types[index]);
        assert (collections[index].tag_id == tags[index]);
        assert (Kitsune.CollectionRegistry.tag_for_type (types[index]) == tags[index]);
        assert (Kitsune.CollectionRegistry.type_for_tag (tags[index]) == types[index]);
        assert (Kitsune.CollectionRegistry.find_by_type (types[index]) == collections[index]);
        assert (Kitsune.CollectionRegistry.find_by_tag (tags[index]) == collections[index]);
    }
}

private void test_collection_registry_excludes_favorites_and_unknown_values () {
    assert (Kitsune.CollectionRegistry.find_by_type ("FAVORITES") == null);
    assert (Kitsune.CollectionRegistry.find_by_tag ("favorites") == null);
    assert (Kitsune.CollectionRegistry.tag_for_type ("FAVORITES") == null);
    assert (Kitsune.CollectionRegistry.type_for_tag ("favorites") == null);
    assert (Kitsune.CollectionRegistry.find_by_type ("UNKNOWN") == null);
    assert (Kitsune.CollectionRegistry.find_by_tag ("unknown") == null);
    assert (Kitsune.CollectionRegistry.tag_for_type ("") == null);
    assert (Kitsune.CollectionRegistry.type_for_tag ("") == null);
}

private void test_collection_registry_identity_is_shared () {
    var first = Kitsune.CollectionRegistry.all ();
    var second = Kitsune.CollectionRegistry.all ();
    for (int index = 0; index < first.length; index++) {
        assert (first[index] == second[index]);
    }
}

private void test_view_history_page_parses_pagination_and_episode_release () {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data ("""{
            "data": [{
                "id": 123,
                "time": 127.45,
                "user_id": 42,
                "is_watched": true,
                "updated_at": "2025-06-23T14:00:00+00:00",
                "release_episode_id": "9b5e26ee-598f-4b8b-b77e-188d3e456318",
                "release_episode": {
                    "id": "9b5e26ee-598f-4b8b-b77e-188d3e456318",
                    "name": "Пролог",
                    "ordinal": 12.5,
                    "hls_480": "480.m3u8",
                    "hls_720": "720.m3u8",
                    "hls_1080": "1080.m3u8",
                    "duration": 1432,
                    "sort_order": 12,
                    "release_id": 9324,
                    "name_english": "Prologue",
                    "release": {
                        "id": 9324,
                        "name": {"main": "Название", "english": "Title"},
                        "alias": "title",
                        "year": 2025,
                        "episodes_total": 24,
                        "is_ongoing": true
                    }
                }
            }],
            "meta": {
                "pagination": {
                    "total": 51,
                    "count": 1,
                    "per_page": 10,
                    "current_page": 3,
                    "total_pages": 6,
                    "links": {"previous": "?page=2", "next": "?page=4"}
                },
                "counts": {"today": 3, "yesterday": 2, "week": 22, "month": 30, "unwatched": 6, "watched": 24}
            }
        }""", -1);
        var page = new Kitsune.ViewHistoryPage.from_json (parser.get_root ());
        assert (page.entries.length == 1);
        assert (page.meta.current_page == 3);
        assert (page.meta.last_page == 6);
        assert (page.meta.total == 51);
        assert (page.counts.today == 3);
        assert (page.counts.yesterday == 2);
        assert (page.counts.week == 22);
        assert (page.counts.month == 30);
        assert (page.counts.unwatched == 6);
        assert (page.counts.watched == 24);

        var entry = page.entries[0];
        assert (entry.id == 123);
        assert (entry.time == 127.45);
        assert (entry.user_id == 42);
        assert (entry.is_watched);
        assert (entry.updated_at == "2025-06-23T14:00:00+00:00");
        assert (entry.release_episode_id == "9b5e26ee-598f-4b8b-b77e-188d3e456318");
        assert (entry.release_episode != null);
        assert (entry.release_episode.name == "Пролог");
        assert (entry.release_episode.ordinal == 12.5);
        assert (entry.release_episode.duration == 1432);
        assert (entry.release_episode.release != null);
        assert (entry.release_episode.release.id == 9324);
        assert (entry.release_episode.release.name.main == "Название");
        assert (entry.release_episode.release.name.english == "Title");
        assert (entry.release_episode.release.episodes_total == 24);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_view_history_page_allows_excluded_episode () {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data ("{\"data\":[{\"id\":1}],\"meta\":{\"pagination\":{\"current_page\":1,\"total_pages\":1,\"total\":1}}}", -1);
        var page = new Kitsune.ViewHistoryPage.from_json (parser.get_root ());
        assert (page.entries.length == 1);
        assert (page.entries[0].release_episode == null);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/collection-registry/server-collections", test_collection_registry_has_exact_server_collections);
    Test.add_func ("/collection-registry/excludes-local-favorites", test_collection_registry_excludes_favorites_and_unknown_values);
    Test.add_func ("/collection-registry/shared-identity", test_collection_registry_identity_is_shared);
    Test.add_func ("/view-history/page", test_view_history_page_parses_pagination_and_episode_release);
    Test.add_func ("/view-history/excluded-episode", test_view_history_page_allows_excluded_episode);
    return Test.run ();
}
