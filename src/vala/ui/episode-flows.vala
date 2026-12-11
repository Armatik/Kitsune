// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class EpisodeFlows : Object {
        public static Episode[] filter (Episode[] source, string watch_filter,
            string search_text, bool newest_first,
            GLib.HashTable<double?, double?> positions) {
            Episode[] result = {};
            string query = search_text.strip ().casefold ();
            foreach (var episode in source) {
                double pos = positions.contains (episode.ordinal)
                    ? positions.lookup (episode.ordinal) : 0.0;
                if ((watch_filter == "watched" && pos == 0.0) ||
                    (watch_filter == "unwatched" && pos != 0.0)) continue;
                string ordinal = format_ordinal (episode.ordinal);
                if (query.length > 0 && !ordinal.casefold ().contains (query) &&
                    (episode.name == null || !episode.name.casefold ().contains (query))) continue;
                result += episode;
            }
            if (newest_first) {
                for (int i = 0; i < result.length / 2; i++) {
                    var tmp = result[i];
                    result[i] = result[result.length - 1 - i];
                    result[result.length - 1 - i] = tmp;
                }
            }
            return result;
        }

        private static string format_ordinal (double ordinal) {
            if (ordinal == Math.floor (ordinal) && Math.fabs (ordinal) < 1e15) {
                return ((int64) ordinal).to_string ();
            }
            return "%.17g".printf (ordinal).replace (",", ".");
        }

        public static string title (Episode episode) {
            string ordinal = format_ordinal (episode.ordinal);
            string? name = episode.name;
            if (name != null && name.length > 0) {
                return "%s. %s".printf (ordinal, name);
            }
            return _("Episode %s").printf (ordinal);
        }

        public static string subtitle (Episode episode, double pos) {
            string[] parts = {};
            int duration = episode.duration ?? 0;
            if (WatchPositions.is_completed (pos, duration)) {
                if (duration > 0) {
                    parts += _("Watched") + " (%d ".printf (duration / 60) + _("min)");
                } else {
                    parts += _("Watched");
                }
            } else if (pos > 0 && duration > 0) {
                int remaining = int.max (0, duration - (int) pos);
                parts += _("Remaining: %d min of %d min").printf (remaining / 60, duration / 60);
            } else if (duration > 0) {
                parts += "%d ".printf (duration / 60) + _("min");
            }
            string[] qualities = {};
            if (episode.hls_1080 != null) qualities += "1080p";
            if (episode.hls_720 != null) qualities += "720p";
            if (episode.hls_480 != null) qualities += "480p";
            if (qualities.length > 0) {
                parts += string.joinv (" / ", qualities);
            }
            return string.joinv (" — ", parts);
        }
    }
}