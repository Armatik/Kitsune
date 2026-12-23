// SPDX-License-Identifier: GPL-3.0-or-later

private class FeedFixture : Object {
    internal ApiTestServer endpoint;
    internal bool broken;

    internal FeedFixture () throws Error {
        endpoint = new ApiTestServer ();
        endpoint.server.add_handler ("/anime", reply);
        endpoint.server.add_handler ("/media", reply);
    }

    private void reply (Soup.Server server, Soup.ServerMessage message, string path, HashTable? query) {
        assert (message.get_method () == "GET");
        assert (message.get_request_headers ().get_one ("Authorization") == null);
        string body = "{}";
        switch (path) {
            case "/anime/schedule/now":
                if (!broken) {
                    body = """{"yesterday":[],"today":[{"release":{"id":21,"name":{"main":"Today"}},
                        "published_release_episode":{"ordinal":5.5,"duration":600},"full_season_is_released":true}],
                        "tomorrow":[{"release":{"id":22,"name":{"main":"Tomorrow"}},
                        "next_release_episode_number":7}]}""";
                }
                break;
            case "/anime/releases/latest":
                body = """[{"id":21,"name":{"main":"Today"},"episodes_total":12,
                    "episodes":[{"id":"first","ordinal":1}],"latest_episode":{"id":"e","ordinal":5.5}},
                    {"id":22,"name":{"main":"Fallback"},"episodes":[{"ordinal":1},{"ordinal":3},{"ordinal":2}]}]""";
                break;
            case "/anime/releases/recommended":
                if ((message.get_uri ().get_query () ?? "").contains ("release_id")) {
                    assert (message.get_uri ().get_query ().contains ("release_id=21"));
                    body = """[{"id":1,"name":{"main":"Based on Today"}}]""";
                } else {
                    body = "[]";
                }
                break;
            case "/media/videos":
                body = """[{"title":"Trailer","url":"https://www.youtube.com/watch?v=abc",
                    "image":{"preview":"/video.jpg"}},
                    {"title":"Wrong domain","url":"https://youtube.com.example.org/"},
                    {"title":"Wrong scheme","url":"file:///tmp/test"},
                    {"title":"Credentials","url":"https://example.org@youtube.com/"}]""";
                break;
            case "/media/promotions":
                body = """[{"is_ad":true,"title":"Ad"},{"title":"Unknown"},
                    {"is_ad":false,"title":"Bad link","url":"https://invalid.example/"},
                    {"is_ad":false,"title":"Channel","url":"https://t.me/aniliberty_tv"},
                    {"is_ad":false,"release":{"id":21,"name":{"main":"Today"}}},
                    {"is_ad":false,"title":"Notice","description":"Details"}]""";
                break;
            default:
                assert_not_reached ();
        }
        message.set_status (200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }
}

private async void check_feed () throws Error {
    var fixture = new FeedFixture ();
    var transport = new Kitsune.ApiTransport (fixture.endpoint.base_url);
    transport.token = "fixture-token";
    var client = new Kitsune.ApiClient (transport);
    var schedule = yield client.get_home_schedule ();
    assert (schedule.yesterday.length == 0 && schedule.today.length == 1 && schedule.tomorrow.length == 1);
    assert (schedule.today[0].release.id == 21 && schedule.today[0].published == 5.5);
    assert (schedule.today[0].complete && schedule.today[0].expected == 0);
    assert (schedule.tomorrow[0].published == 0 && schedule.tomorrow[0].expected == 7);
    var latest = yield client.get_home_latest ();
    assert (schedule.today[0].duration == 600);
    assert (latest.length == 2 && latest[0].episodes_total == 12);
    assert (latest[1].episodes.length == 1 && latest[1].episodes[0].ordinal == 3);
    assert (latest[0].episodes.length == 1 && latest[0].episodes[0].ordinal == 5.5);
    var recommendations = yield client.get_home_recommendations (21);
    assert (recommendations.length == 1 && recommendations[0].id == 1);
    var generic = yield client.get_home_recommendations (0);
    assert (generic.length == 0);
    var videos = yield client.get_home_videos ();
    assert (videos.length == 1 && videos[0].image.has_suffix ("/video.jpg"));
    var promotions = yield client.get_home_promotions ();
    assert (promotions.length == 3 && promotions[0].url == "https://t.me/aniliberty_tv");
    assert (promotions[1].title == "Today" && promotions[1].release.id == 21);
    assert (promotions[2].release == null && promotions[2].description == "Details");

    fixture.broken = true;
    try {
        yield client.get_home_schedule ();
        assert_not_reached ();
    } catch (Kitsune.ApiError.DECODE expected) {
    }
    var cancel = new Cancellable ();
    cancel.cancel ();
    try {
        yield client.get_home_latest (cancel);
        assert_not_reached ();
    } catch (Kitsune.ApiError.CANCELLED expected) {
    }
    transport.close ();
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/home/public-api", () => {
        var loop = new MainLoop ();
        check_feed.begin ((obj, result) => {
            try {
                check_feed.end (result);
            } catch (Error error) {
                Test.fail_printf ("Home feed failed: %s", error.message);
            }
            loop.quit ();
        });
        loop.run ();
    });
    return Test.run ();
}
