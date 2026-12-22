// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {

    public class EpisodeFlows : Object {
        public static Episode[] filter (Episode[] source, string watch_filter,
            string search_text, bool newest_first,
            GLib.HashTable<double?, double?> positions) {
            Episode[] result = new Episode[source.length];
            int count = 0;
            string query = search_text.strip ().casefold ();
            foreach (var episode in source) {
                double pos = 0.0;
                unowned double? saved = positions.lookup (episode.ordinal);
                if (saved != null) {
                    pos = saved;
                }
                if ((watch_filter == "watched" && pos == 0.0) ||
                    (watch_filter == "unwatched" && pos != 0.0)) continue;
                string ordinal = format_ordinal (episode.ordinal);
                if (query.length > 0 && !ordinal.casefold ().contains (query) &&
                    (episode.name == null || !episode.name.casefold ().contains (query))) continue;
                result[count++] = episode;
            }
            result.resize (count);
            if (newest_first) {
                for (int i = 0; i < count / 2; i++) {
                    var tmp = result[i];
                    result[i] = result[count - 1 - i];
                    result[count - 1 - i] = tmp;
                }
            }
            return result;
        }

        public static string format_ordinal (double ordinal) {
            if (ordinal == Math.floor (ordinal) && Math.fabs (ordinal) <= 1e15) {
                return ((int64) ordinal).to_string ();
            }
            // Python 1.0.0 prints fractional ordinals with str(float), i.e.
            // the shortest round-tripping representation.
            for (int precision = 1; precision <= 17; precision++) {
                string candidate = ("%" + precision.to_string () + "g").printf (ordinal).replace (",", ".");
                if (double.parse (candidate) == ordinal) {
                    return candidate;
                }
            }
            return "%.17g".printf (ordinal).replace (",", ".");
        }

        public static string title (Episode episode) {
            string ordinal = format_ordinal (episode.ordinal);
            string? name = episode.name;
            if (name != null && name.length > 0) {
                return "%s. %s".printf (ordinal, name);
            }
            return _("Episode {}").replace ("{}", ordinal);
        }

        public static string subtitle (Episode episode, double pos) {
            string[] parts = {};
            int duration = episode.duration ?? 0;
            if (WatchPositions.is_completed (pos, duration)) {
                if (duration > 0) {
                    parts += _("Watched (%d min)").printf (duration / 60);
                } else {
                    parts += _("Watched");
                }
            } else if (pos > 0 && duration > 0) {
                int remaining = int.max (0, duration - (int) pos);
                parts += _("Remaining: %d min of %d min").printf (remaining / 60, duration / 60);
            } else if (duration > 0) {
                parts += _("%d min").printf (duration / 60);
            }
            string[] qualities = {};
            string? hls_1080 = episode.hls_1080;
            string? hls_720 = episode.hls_720;
            string? hls_480 = episode.hls_480;
            if (hls_1080 != null && hls_1080.length > 0) qualities += "1080p";
            if (hls_720 != null && hls_720.length > 0) qualities += "720p";
            if (hls_480 != null && hls_480.length > 0) qualities += "480p";
            if (qualities.length > 0) {
                parts += string.joinv (" / ", qualities);
            }
            return string.joinv (" — ", parts);
        }
    }
}