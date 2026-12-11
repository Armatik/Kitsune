// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class QuickPlaySelectorTestCases : Object {
        public static void register_tests () {
            Test.add_func ("/quick-play/watching-precedence", test_watching_precedence_and_holes);
            Test.add_func ("/quick-play/completed-tail-sort-order", test_completed_tail_and_sort_order);
            Test.add_func ("/quick-play/exact-ninety-percent", test_exact_ninety_percent_and_missing_positions);
            Test.add_func ("/quick-play/extreme-sort-order", test_extreme_sort_order);
            Test.add_func ("/quick-play/nonpositive-duration", test_nonpositive_duration_and_no_eligible);
        }

        private static Kitsune.WatchPositions make_positions (string directory) {
            return new Kitsune.WatchPositions (
                GLib.File.new_for_path (GLib.Path.build_filename (directory, "watch_positions.json")));
        }

        private static Kitsune.ReleaseMeta make_meta (int id, IndexedEpisode[] episodes) {
            var meta = new Kitsune.ReleaseMeta ();
            meta.id = id;
            meta.episodes = episodes;
            return meta;
        }

        private static Kitsune.IndexedEpisode episode (double ordinal, int? duration,
                                                        int sort_order) {
            var episode = new Kitsune.IndexedEpisode ();
            episode.ordinal = ordinal;
            episode.duration = duration;
            episode.sort_order = sort_order;
            return episode;
        }

        private static void assert_decision (Kitsune.QuickPlayDecision? decision,
                                              Kitsune.QuickPlayKind kind,
                                              double ordinal, double position) {
            assert (decision != null);
            assert (decision.kind == kind);
            assert (decision.ordinal == ordinal);
            assert (decision.position == position);
        }

        private static void test_watching_precedence_and_holes () {
            var directory = StoreTest.make_directory ();
            var positions = make_positions (directory);
            try {
                positions.save_position (7, 1.0, 120.0, "ep-1");
                positions.save_position (7, 3.0, 60.0, "ep-3");
                positions.save_position (7, 5.0, 30.0, "ep-5");
            } catch (GLib.Error error) {
                GLib.Test.fail_printf ("%s", error.message);
                assert_not_reached ();
            }
            var meta = make_meta (7, {
                episode (1.0, 1440, 10),
                episode (2.0, 1440, 20),
                episode (3.0, 1440, 30),
                episode (4.0, 1440, 40),
                episode (5.0, 1440, 50),
            });
            var decision = Kitsune.QuickPlaySelector.select (meta, positions);
            assert_decision (decision, Kitsune.QuickPlayKind.CONTINUE, 5.0, 30.0);
        }

        private static void test_completed_tail_and_sort_order () {
            var directory = StoreTest.make_directory ();
            var positions = make_positions (directory);
            try {
                positions.mark_completed (8, 1.0, "ep-1");
                positions.mark_completed (8, 2.0, "ep-2");
                positions.mark_completed (8, 4.0, "ep-4");
            } catch (GLib.Error error) {
                GLib.Test.fail_printf ("%s", error.message);
                assert_not_reached ();
            }
            // sort_order puts episode 3 first among the unfinished ones even
            // though its ordinal is larger than episode 1's.
            var meta = make_meta (8, {
                episode (1.0, 1440, 10),
                episode (2.0, 1440, 20),
                episode (4.0, 1440, 30),
                episode (3.0, 1440, 15),
                episode (5.0, 1440, 40),
            });
            var decision = Kitsune.QuickPlaySelector.select (meta, positions);
            assert_decision (decision, Kitsune.QuickPlayKind.NEW_EPISODE, 5.0, 0.0);
        }

        private static void test_exact_ninety_percent_and_missing_positions () {
            var directory = StoreTest.make_directory ();
            var positions = make_positions (directory);
            try {
                positions.save_position (9, 1.0, 900.0, "ep-1");
                positions.save_position (9, 2.0, 899.0, "ep-2");
            } catch (GLib.Error error) {
                GLib.Test.fail_printf ("%s", error.message);
                assert_not_reached ();
            }
            var meta = make_meta (9, {
                episode (1.0, 1000, 10),
                episode (2.0, 1000, 20),
                episode (3.0, 1000, 30),
            });
            var decision = Kitsune.QuickPlaySelector.select (meta, positions);
            assert_decision (decision, Kitsune.QuickPlayKind.CONTINUE, 2.0, 899.0);

            // Without any stored position the first episode by sort_order is fresh.
            var empty = make_positions (StoreTest.make_directory ());
            var fresh = Kitsune.QuickPlaySelector.select (meta, empty);
            assert_decision (fresh, Kitsune.QuickPlayKind.NEW_EPISODE, 1.0, 0.0);
        }

        private static void test_extreme_sort_order () {
            var directory = StoreTest.make_directory ();
            var positions = make_positions (directory);
            var meta = make_meta (12, {
                episode (1.0, 1440, int.MAX),
                episode (2.0, 1440, int.MIN),
                episode (3.0, 1440, 0),
            });
            var decision = Kitsune.QuickPlaySelector.select (meta, positions);
            assert_decision (decision, Kitsune.QuickPlayKind.NEW_EPISODE, 2.0, 0.0);
        }

        private static void test_nonpositive_duration_and_no_eligible () {
            var directory = StoreTest.make_directory ();
            var positions = make_positions (directory);
            try {
                positions.save_position (10, 1.0, 42.0, "ep-1");
            } catch (GLib.Error error) {
                GLib.Test.fail_printf ("%s", error.message);
                assert_not_reached ();
            }
            // Zero and missing duration never produce a 90% completion.
            var meta = make_meta (10, {
                episode (1.0, 0, 10),
                episode (2.0, null, 20),
            });
            var decision = Kitsune.QuickPlaySelector.select (meta, positions);
            assert_decision (decision, Kitsune.QuickPlayKind.CONTINUE, 1.0, 42.0);

            // Every episode completed leaves nothing to play.
            var all_directory = StoreTest.make_directory ();
            var all_positions = make_positions (all_directory);
            try {
                all_positions.mark_completed (11, 1.0, "ep-1");
                all_positions.mark_completed (11, 2.0, "ep-2");
            } catch (GLib.Error error) {
                GLib.Test.fail_printf ("%s", error.message);
                assert_not_reached ();
            }
            var done = make_meta (11, {
                episode (1.0, 1440, 10),
                episode (2.0, 1440, 20),
            });
            assert (Kitsune.QuickPlaySelector.select (done, all_positions) == null);
            assert (Kitsune.QuickPlaySelector.select (make_meta (11, {}), all_positions) == null);
        }
    }
}
