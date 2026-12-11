// SPDX-License-Identifier: GPL-3.0-or-later

private class DiscoveryOutcome : Object {
    internal Kitsune.ApiError? error;
    internal int completions = 0;
}

private class CatalogOutcome : DiscoveryOutcome {
    internal Kitsune.CatalogResponse? response;
}

private class ReleasesOutcome : DiscoveryOutcome {
    internal Kitsune.Release[]? response;
}

private class GenresOutcome : DiscoveryOutcome {
    internal Kitsune.Genre[]? response;
}

private class FranchisesOutcome : DiscoveryOutcome {
    internal Kitsune.Franchise[]? response;
}

private class FranchiseOutcome : DiscoveryOutcome {
    internal Kitsune.Franchise? response;
}

private class YearRangeOutcome : DiscoveryOutcome {
    internal Kitsune.YearRange? response;
}

private void spin_until_done (DiscoveryOutcome outcome) {
    while (outcome.completions == 0) {
        GLib.MainContext.default ().iteration (true);
    }
}

private CatalogOutcome run_catalog (Kitsune.ApiClient client) {
    var outcome = new CatalogOutcome ();
    client.get_catalog.begin (2, 20, null, (obj, res) => {
        try {
            outcome.response = client.get_catalog.end (res);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    spin_until_done (outcome);
    return outcome;
}

private CatalogOutcome run_filtered_catalog (Kitsune.ApiClient client, Kitsune.CatalogFilters? filters) {
    var outcome = new CatalogOutcome ();
    client.get_catalog_filtered.begin (2, 20, filters, null, (obj, res) => {
        try {
            outcome.response = client.get_catalog_filtered.end (res);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    spin_until_done (outcome);
    return outcome;
}

private ReleasesOutcome run_search (Kitsune.ApiClient client, string query) {
    var outcome = new ReleasesOutcome ();
    client.search_releases.begin (query, null, (obj, res) => {
        try {
            outcome.response = client.search_releases.end (res);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    spin_until_done (outcome);
    return outcome;
}

private GenresOutcome run_genres (Kitsune.ApiClient client) {
    var outcome = new GenresOutcome ();
    client.get_genres.begin (null, (obj, res) => {
        try {
            outcome.response = client.get_genres.end (res);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    spin_until_done (outcome);
    return outcome;
}

private FranchisesOutcome run_franchises (Kitsune.ApiClient client) {
    var outcome = new FranchisesOutcome ();
    client.get_franchises.begin (null, (obj, res) => {
        try {
            outcome.response = client.get_franchises.end (res);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    spin_until_done (outcome);
    return outcome;
}

private FranchiseOutcome run_franchise (Kitsune.ApiClient client, string id) {
    var outcome = new FranchiseOutcome ();
    client.get_franchise.begin (id, null, (obj, res) => {
        try {
            outcome.response = client.get_franchise.end (res);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    spin_until_done (outcome);
    return outcome;
}

private YearRangeOutcome start_year_range (Kitsune.ApiClient client) {
    var outcome = new YearRangeOutcome ();
    client.get_year_range.begin (null, (obj, res) => {
        try {
            outcome.response = client.get_year_range.end (res);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private YearRangeOutcome run_year_range (Kitsune.ApiClient client) {
    var outcome = start_year_range (client);
    spin_until_done (outcome);
    return outcome;
}

private void test_filter_encoding () {
    var filters = new Kitsune.CatalogFilters ();
    filters.genre_ids = { 3, 7 };
    filters.types = { "TV" };
    filters.seasons = { "winter" };
    filters.age_ratings = { "R18_PLUS" };
    filters.sorting = "YEAR_DESC";
    filters.publish_statuses = { "IS_ONGOING" };
    filters.production_statuses = { "IS_IN_PRODUCTION" };
    filters.from_year = 2001;
    filters.to_year = 2024;
    assert (filters.query_suffix () == "&f%5Bgenres%5D%5B%5D=3&f%5Bgenres%5D%5B%5D=7"
        + "&f%5Btypes%5D%5B%5D=TV&f%5Bseasons%5D%5B%5D=winter"
        + "&f%5Bage_ratings%5D%5B%5D=R18_PLUS&f%5Bsorting%5D=YEAR_DESC"
        + "&f%5Bpublish_statuses%5D%5B%5D=IS_ONGOING"
        + "&f%5Bproduction_statuses%5D%5B%5D=IS_IN_PRODUCTION"
        + "&f%5Byears%5D%5Bfrom_year%5D=2001&f%5Byears%5D%5Bto_year%5D=2024");

    var escaped = new Kitsune.CatalogFilters ();
    escaped.types = { "TV & OVA" };
    assert (escaped.query_suffix () == "&f%5Btypes%5D%5B%5D=TV%20%26%20OVA");
}

private void test_filter_copy_deep_clones_arrays () {
    var filters = new Kitsune.CatalogFilters ();
    filters.genre_ids = { 3, 7 };
    filters.types = { "TV" };
    filters.seasons = { "winter" };
    filters.age_ratings = { "R18_PLUS" };
    filters.sorting = "YEAR_DESC";
    filters.publish_statuses = { "IS_ONGOING" };
    filters.production_statuses = { "IS_IN_PRODUCTION" };
    filters.from_year = 2001;
    filters.to_year = 2024;
    var copy = filters.copy ();
    var expected = filters.query_suffix ();

    filters.genre_ids.resize (3);
    filters.genre_ids[0] = 99;
    filters.genre_ids[2] = 9;
    filters.types.resize (2);
    filters.types[0] = "ONA";
    filters.types[1] = "MOVIE";
    filters.seasons.resize (2);
    filters.seasons[0] = "spring";
    filters.seasons[1] = "summer";
    filters.age_ratings.resize (2);
    filters.age_ratings[0] = "R0_PLUS";
    filters.age_ratings[1] = "R16_PLUS";
    filters.publish_statuses.resize (2);
    filters.publish_statuses[0] = "CHANGED";
    filters.publish_statuses[1] = "IS_NOT_ONGOING";
    filters.production_statuses.resize (2);
    filters.production_statuses[0] = "CHANGED";
    filters.production_statuses[1] = "IS_NOT_IN_PRODUCTION";
    filters.sorting = "YEAR_ASC";
    filters.from_year = 1990;
    filters.to_year = 2030;

    assert (copy.query_suffix () == expected);
    assert (copy.genre_ids.length == 2 && copy.genre_ids[0] == 3 && copy.genre_ids[1] == 7);
    assert (copy.types.length == 1 && copy.types[0] == "TV");
    assert (copy.seasons.length == 1 && copy.seasons[0] == "winter");
    assert (copy.age_ratings.length == 1 && copy.age_ratings[0] == "R18_PLUS");
    assert (copy.publish_statuses.length == 1 && copy.publish_statuses[0] == "IS_ONGOING");
    assert (copy.production_statuses.length == 1 && copy.production_statuses[0] == "IS_IN_PRODUCTION");
    assert (copy.sorting == "YEAR_DESC" && copy.from_year == 2001 && copy.to_year == 2024);
}

private void test_catalog_legacy_null_and_empty_queries () {
    try {
        var fixture = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));

        var legacy = run_catalog (client);
        assert (legacy.error == null && legacy.response.releases.length == 1);
        assert (fixture.last_query == "page=2&limit=20");

        var null_filters = run_filtered_catalog (client, null);
        assert (null_filters.error == null);
        assert (fixture.last_query == "page=2&limit=20");

        var empty = new Kitsune.CatalogFilters ();
        assert (empty.is_empty ());
        var empty_filters = run_filtered_catalog (client, empty);
        assert (empty_filters.error == null);
        assert (fixture.last_query == "page=2&limit=20");
        assert (fixture.queries.length == 3);
        foreach (var query in fixture.queries) {
            assert (query == "page=2&limit=20");
        }
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_filtered_catalog_wire_query () {
    try {
        var fixture = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));
        var filters = new Kitsune.CatalogFilters ();
        filters.genre_ids = { 3, 7 };
        filters.types = { "TV" };
        filters.seasons = { "winter" };
        filters.age_ratings = { "R18_PLUS" };
        filters.sorting = "YEAR_DESC";
        filters.publish_statuses = { "IS_ONGOING" };
        filters.production_statuses = { "IS_IN_PRODUCTION" };
        filters.from_year = 2001;
        filters.to_year = 2024;

        var outcome = run_filtered_catalog (client, filters);
        assert (outcome.error == null && outcome.response.releases[0].name.main == "Fixture");
        assert (fixture.last_query == "page=2&limit=20&f%5Bgenres%5D%5B%5D=3"
            + "&f%5Bgenres%5D%5B%5D=7&f%5Btypes%5D%5B%5D=TV&f%5Bseasons%5D%5B%5D=winter"
            + "&f%5Bage_ratings%5D%5B%5D=R18_PLUS&f%5Bsorting%5D=YEAR_DESC"
            + "&f%5Bpublish_statuses%5D%5B%5D=IS_ONGOING"
            + "&f%5Bproduction_statuses%5D%5B%5D=IS_IN_PRODUCTION"
            + "&f%5Byears%5D%5Bfrom_year%5D=2001&f%5Byears%5D%5Bto_year%5D=2024");
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_search_escapes_and_decodes () {
    try {
        var fixture = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));
        var outcome = run_search (client, "Мой fox");
        assert (outcome.error == null);
        assert (outcome.response.length == 1 && outcome.response[0].name.main == "Fixture");
        assert (fixture.last_query == "query=%D0%9C%D0%BE%D0%B9%20fox");
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_genres_decode () {
    try {
        var fixture = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));
        var outcome = run_genres (client);
        assert (outcome.error == null && outcome.response.length == 1);
        assert (outcome.response[0].id == 7 && outcome.response[0].name == "Seinen");
        assert (fixture.last_query == "");
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_franchises_decode () {
    try {
        var fixture = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));
        var outcome = run_franchises (client);
        assert (outcome.error == null && outcome.response.length == 1);
        assert (outcome.response[0].id == "franchise" && outcome.response[0].name == "Fixture Franchise");
        assert (fixture.last_query == "");
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_franchise_id_escapes_and_decodes () {
    try {
        var listener = new GLib.SocketListener ();
        GLib.SocketAddress effective_address;
        var loopback = new GLib.InetSocketAddress (new GLib.InetAddress.loopback (GLib.SocketFamily.IPV4), 0);
        listener.add_address (loopback, GLib.SocketType.STREAM, GLib.SocketProtocol.TCP, null, out effective_address);
        var port = ((GLib.InetSocketAddress) effective_address).get_port ();
        string request_line = "";
        listener.accept_async.begin (null, (obj, res) => {
            try {
                var connection = listener.accept_async.end (res);
                var buffer = new uint8[4096];
                connection.input_stream.read_async.begin (buffer, GLib.Priority.DEFAULT, null, (read_obj, read_res) => {
                    try {
                        var count = connection.input_stream.read_async.end (read_res);
                        var request = (string) buffer[0:(int) count];
                        request_line = request.split ("\r\n")[0];
                        var body = "{\"id\":\"franchise\",\"name\":\"Fixture Franchise\"}";
                        var response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
                            + "Content-Length: %d\r\nConnection: close\r\n\r\n%s".printf (body.length, body);
                        size_t written;
                        connection.output_stream.write_all (response.data, out written, null);
                        connection.close (null);
                    } catch (GLib.Error error) {
                        GLib.error ("Unexpected raw server error: %s", error.message);
                    }
                });
            } catch (GLib.Error error) {
                GLib.error ("Unexpected raw server error: %s", error.message);
            }
        });
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport ("http://127.0.0.1:%u".printf (port)));
        var outcome = run_franchise (client, "a/b ?");
        assert (outcome.error == null && outcome.response.name == "Fixture Franchise");
        assert (request_line == "GET /anime/franchises/a%2Fb%20%3F HTTP/1.1");
        listener.close ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_year_range_asc_then_desc () {
    try {
        var fixture = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));
        var outcome = run_year_range (client);
        assert (outcome.error == null && outcome.response.minimum == 1998 && outcome.response.maximum == 2024);
        assert (fixture.queries.length == 2);
        assert (fixture.queries[0] == "page=1&limit=1&f%5Bsorting%5D=YEAR_ASC");
        assert (fixture.queries[1] == "page=1&limit=1&f%5Bsorting%5D=YEAR_DESC");
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_year_range_empty_arrays_fall_back () {
    try {
        var fixture = new ApiTestServer ();
        fixture.catalog_asc_response = "{\"data\":[]}";
        fixture.catalog_desc_response = "{\"data\":[]}";
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));
        var outcome = run_year_range (client);
        assert (outcome.error == null && outcome.response.minimum == 2000);
        assert (outcome.response.maximum == new GLib.DateTime.now_local ().get_year ());
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_year_range_asc_missing_year_falls_back () {
    try {
        var fixture = new ApiTestServer ();
        fixture.catalog_asc_response = "{\"data\":[{\"id\":2,\"name\":{\"main\":\"Oldest\"}}]}";
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));
        var outcome = run_year_range (client);
        assert (outcome.error == null && outcome.response.minimum == 2000 && outcome.response.maximum == 2024);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_year_range_desc_missing_year_falls_back () {
    try {
        var fixture = new ApiTestServer ();
        fixture.catalog_desc_response = "{\"data\":[{\"id\":3,\"name\":{\"main\":\"Newest\"}}]}";
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));
        var outcome = run_year_range (client);
        assert (outcome.error == null && outcome.response.minimum == 1998);
        assert (outcome.response.maximum == new GLib.DateTime.now_local ().get_year ());
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_year_range_error_completes_once_without_desc () {
    try {
        var fixture = new ApiTestServer ();
        fixture.delay_discovery = true;
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url, "test", 30, 20));
        var outcome = start_year_range (client);
        while (!fixture.delayed_request_arrived) {
            GLib.MainContext.default ().iteration (true);
        }
        spin_until_done (outcome);
        assert (outcome.error != null && outcome.error.code == Kitsune.ApiError.TIMEOUT);
        assert (outcome.response == null && outcome.completions == 1);
        assert (fixture.queries.length == 1 && fixture.queries[0].contains ("YEAR_ASC"));
        fixture.release_delayed ();
        for (var index = 0; index < 10; index++) {
            GLib.MainContext.default ().iteration (false);
        }
        assert (outcome.completions == 1 && fixture.queries.length == 1);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/discovery/filter-encoding", test_filter_encoding);
    Test.add_func ("/discovery/filter-copy", test_filter_copy_deep_clones_arrays);
    Test.add_func ("/discovery/catalog-legacy-null-empty", test_catalog_legacy_null_and_empty_queries);
    Test.add_func ("/discovery/catalog-filtered-query", test_filtered_catalog_wire_query);
    Test.add_func ("/discovery/search", test_search_escapes_and_decodes);
    Test.add_func ("/discovery/genres", test_genres_decode);
    Test.add_func ("/discovery/franchises", test_franchises_decode);
    Test.add_func ("/discovery/franchise", test_franchise_id_escapes_and_decodes);
    Test.add_func ("/discovery/year-range-order", test_year_range_asc_then_desc);
    Test.add_func ("/discovery/year-range-empty", test_year_range_empty_arrays_fall_back);
    Test.add_func ("/discovery/year-range-asc-missing", test_year_range_asc_missing_year_falls_back);
    Test.add_func ("/discovery/year-range-desc-missing", test_year_range_desc_missing_year_falls_back);
    Test.add_func ("/discovery/year-range-error-once", test_year_range_error_completes_once_without_desc);
    return Test.run ();
}
