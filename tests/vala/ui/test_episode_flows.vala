// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.Episode episode (string name, double ordinal, int? duration = null) {
    var ep = new Kitsune.Episode ();
    ep.name = name;
    ep.ordinal = ordinal;
    ep.duration = duration;
    return ep;
}

private GLib.HashTable<double?, double?> positions () {
    return new GLib.HashTable<double?, double?> (GLib.double_hash, GLib.double_equal);
}

private void test_filter_watch_before_text_and_casefold () {
    var first = episode ("Beginning", 1.5, 10);
    var second = episode ("Финал", 2.0, 20);
    var pos = positions ();
    pos.insert (1.5, -1.0);

    var result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "ФИН", false, pos);
    assert (result.length == 1 && result[0] == second);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "watched", "", true, pos);
    assert (result.length == 1 && result[0] == first);

    // Watched is excluded before text matching: "1.5" matches the
    // unwatched first episode's ordinal, but the filter drops it first.
    result = Kitsune.EpisodeFlows.filter ({first, second}, "unwatched", "1.5", false, pos);
    assert (result.length == 0);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "", true, pos);
    assert (result.length == 2 && result[0] == second && result[1] == first);
}

private void test_filter_ordinal_and_name_search () {
    var first = episode ("Beginning", 1.5, 10);
    var second = episode ("Финал", 2.0, 20);
    var pos = positions ();

    // Casefold folds both ASCII and non-ASCII cases (GLib and Python agree).
    var result = Kitsune.EpisodeFlows.filter ({new Kitsune.Episode () {name = "Финал", ordinal = 9.0}}, "all", "ФИНАЛ", false, pos);
    assert (result.length == 1);

    result = Kitsune.EpisodeFlows.filter ({new Kitsune.Episode () {name = "Beginning", ordinal = 9.0}}, "all", "gIn", false, pos);
    assert (result.length == 1);

    // "1" also matches the first episode's ordinal "1.5"; only "Фин" is unique.
    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "Фин", false, pos);
    assert (result.length == 1 && result[0] == second);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "нет такого", false, pos);
    assert (result.length == 0);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "  финал  ", false, pos);
    assert (result.length == 1 && result[0] == second);
}

private void test_filter_zero_and_unset_positions_are_unwatched () {
    var first = episode ("A", 1.0, 10);
    var second = episode ("B", 2.0, 10);
    var pos = positions ();
    pos.insert (1.0, 0.0);
    pos.insert (2.0, -1.0);

    var result = Kitsune.EpisodeFlows.filter ({first, second}, "unwatched", "", false, pos);
    assert (result.length == 1 && result[0] == first);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "watched", "", false, pos);
    assert (result.length == 1 && result[0] == second);

    // Missing entries behave as unwatched even with zero duration.
    var third = episode ("C", 3.0, 0);
    result = Kitsune.EpisodeFlows.filter ({first, second, third}, "unwatched", "", false, pos);
    assert (result.length == 2 && result[0] == first && result[1] == third);
}

private void test_filter_newest_first_is_reversal_only () {
    var first = episode ("A", 1.0, 10);
    var second = episode ("B", 2.0, 10);
    var third = episode ("C", 3.0, 10);
    var pos = positions ();

    var result = Kitsune.EpisodeFlows.filter ({first, second, third}, "all", "", false, pos);
    assert (result.length == 3 && result[0] == first && result[2] == third);

    result = Kitsune.EpisodeFlows.filter ({first, second, third}, "all", "", true, pos);
    assert (result.length == 3 && result[0] == third && result[1] == second && result[2] == first);
}

private void test_title_formatting () {
    assert (Kitsune.EpisodeFlows.title (episode ("Beginning", 1.0)) == "1. Beginning");
    assert (Kitsune.EpisodeFlows.title (episode ("Финал", 2.5)) == "2.5. Финал");
    assert (Kitsune.EpisodeFlows.title (episode ("", 3.0)) == "Episode 3");
    // null name must not trip the non-null property assertion.
    assert (Kitsune.EpisodeFlows.title (new Kitsune.Episode () {ordinal = 5.0}) == "Episode 5");
}

private void test_subtitle_formatting () {
    // Completed via sentinel -1 with duration.
    // Completed subtitle uses the standalone "min" msgid, not "min)".
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), -1.0) == "Watched (2 min)");
    // Completed via sentinel without duration.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, null), -1.0) == "Watched");
    // Completed via 90% threshold.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 100), 95.0) == "Watched (1 min)");
    // Partial progress.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), 62.0) == "Remaining: 1 min of 2 min");
    // Zero position with duration: plain duration, not remaining.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), 0.0) == "2 min");
    // Zero position without duration: empty.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, null), 0.0) == "");
    // Qualities follow Python truthiness: null and empty are both absent.
    var mixed = episode ("A", 1.0, 125);
    mixed.hls_1080 = "";
    mixed.hls_720 = "720";
    mixed.hls_480 = null;
    assert (Kitsune.EpisodeFlows.subtitle (mixed, 0.0) == "2 min — 720p");
    var empty_all = episode ("A", 1.0, 125);
    empty_all.hls_1080 = "";
    empty_all.hls_720 = "";
    empty_all.hls_480 = "";
    assert (Kitsune.EpisodeFlows.subtitle (empty_all, 0.0) == "2 min");
    var full = episode ("A", 1.0, 125);
    full.hls_1080 = "1080";
    full.hls_720 = "720";
    full.hls_480 = "480";
    assert (Kitsune.EpisodeFlows.subtitle (full, 0.0) == "2 min — 1080p / 720p / 480p");
}

private void test_ordinal_formatting_parity () {
    // Fractional ordinals use the shortest round-tripping representation,
    // matching Python 1.0.0 str(float) rather than raw binary noise.
    assert (Kitsune.EpisodeFlows.title (episode ("A", 0.1)) == "0.1. A");
    assert (Kitsune.EpisodeFlows.title (episode ("A", 1e15)) == "1000000000000000. A");
    assert (Kitsune.EpisodeFlows.title (episode ("A", 1e15 + 2)) == "1000000000000002. A");
    // The decimal separator must be a dot regardless of the active locale.
    GLib.Environment.set_variable ("LC_NUMERIC", "de_DE.UTF-8", true);
    assert (Kitsune.EpisodeFlows.title (episode ("A", 2.5)) == "2.5. A");
    GLib.Environment.set_variable ("LC_NUMERIC", "C.UTF-8", true);
}

private void test_gettext_msgids () {
    // The msgids must match upstream 1.0.0 exactly: "Episode {}",
    // "Remaining: {} min of {} min", and a standalone "min".
    GLib.Environment.set_variable ("LC_MESSAGES", "C", true);
    assert (Kitsune.EpisodeFlows.title (new Kitsune.Episode () {ordinal = 7.0}) == "Episode 7");
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), 62.0) == "Remaining: 1 min of 2 min");
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), -1.0) == "Watched (2 min)");
    // The Russian catalog is only loaded when the app initializes gettext
    // (approved Phase 6C scope), so the pure suite asserts the msgid-bearing
    // English behavior and the standalone "min" msgid instead.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), -1.0) == "Watched (2 min)");
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/episode-flows/watch-before-text-and-casefold", test_filter_watch_before_text_and_casefold);
    Test.add_func ("/episode-flows/ordinal-and-name-search", test_filter_ordinal_and_name_search);
    Test.add_func ("/episode-flows/zero-and-unset-positions", test_filter_zero_and_unset_positions_are_unwatched);
    Test.add_func ("/episode-flows/newest-first-reversal", test_filter_newest_first_is_reversal_only);
    Test.add_func ("/episode-flows/title-formatting", test_title_formatting);
    Test.add_func ("/episode-flows/subtitle-formatting", test_subtitle_formatting);
    Test.add_func ("/episode-flows/ordinal-formatting-parity", test_ordinal_formatting_parity);
    Test.add_func ("/episode-flows/gettext-msgids", test_gettext_msgids);
    return Test.run ();
}