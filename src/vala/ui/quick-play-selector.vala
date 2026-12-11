// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public enum QuickPlayKind {
        CONTINUE,
        NEW_EPISODE
    }

    public class QuickPlayDecision : Object {
        public QuickPlayKind kind { get; construct; }
        public double ordinal { get; construct; }
        public double position { get; construct; }

        public QuickPlayDecision (QuickPlayKind kind, double ordinal, double position = 0.0) {
            Object (kind: kind, ordinal: ordinal, position: position);
        }
    }

    public class QuickPlaySelector : Object {
        // Mirrors the Python 1.0.0 quick-play block: an unfinished episode with
        // a stored position wins over the first fresh episode, and a stored
        // position of -1 or >= 90% of a positive duration counts as completed.
        public static QuickPlayDecision? select (ReleaseMeta meta, WatchPositions positions) {
            var episodes = meta.episodes;
            if (episodes.length == 0 || positions == null) {
                return null;
            }

            double? watching_ordinal = null;
            double watching_position = 0.0;
            double max_completed = 0.0;
            foreach (var episode in episodes) {
                double position = positions.get_position (meta.id, episode.ordinal);
                double duration = (double) (episode.duration ?? 0);
                if (WatchPositions.is_completed (position, duration)) {
                    max_completed = double.max (max_completed, episode.ordinal);
                } else if (position > 0.0) {
                    if (watching_ordinal == null || episode.ordinal > watching_ordinal) {
                        watching_ordinal = episode.ordinal;
                        watching_position = position;
                    }
                }
            }
            if (watching_ordinal != null) {
                return new QuickPlayDecision (QuickPlayKind.CONTINUE,
                                              watching_ordinal, watching_position);
            }

            var ordered = new GLib.List<IndexedEpisode> ();
            foreach (var episode in episodes) {
                ordered.append (episode);
            }
            ordered.sort ((a, b) => {
                if (a.sort_order < b.sort_order) {
                    return -1;
                }
                if (a.sort_order > b.sort_order) {
                    return 1;
                }
                return 0;
            });
            foreach (var episode in ordered) {
                if (episode.ordinal <= max_completed) {
                    continue;
                }
                if (positions.get_position (meta.id, episode.ordinal) != 0.0) {
                    continue;
                }
                return new QuickPlayDecision (QuickPlayKind.NEW_EPISODE, episode.ordinal);
            }
            return null;
        }
    }
}
