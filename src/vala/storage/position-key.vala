// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class PositionClock : Object {
        public virtual double now () {
            return GLib.get_real_time () / 1e6;
        }
    }

    public class PositionKey : Object {
        // G_ASCII_DTOSTR_BUF_SIZE from glib/gstrfuncs.h; the C macro is not
        // exposed in the Vala glib-2.0 vapi.
        private const int DTOSTR_BUF_SIZE = 39;

        // Python str(float): shortest decimal digits that round-trip to the
        // same double, ".0" for integral fixed values, scientific notation
        // exactly when the decimal exponent is < -4 or >= 16. g_ascii_dtostr
        // is NOT suitable: it renders %.17g-style digits (0.1 becomes
        // "0.10000000000000001"), which would create duplicate position keys
        // after rollback to Python 1.0.0. Search precision 1..17 with a
        // round-trip check, then re-render in Python's format rules.
        public static string format_ordinal (double ordinal) {
            if (ordinal.is_nan ()) {
                return "nan";
            }
            if (!ordinal.is_finite ()) {
                return ordinal > 0.0 ? "inf" : "-inf";
            }
            char buffer[DTOSTR_BUF_SIZE];
            string scientific = "";
            int precision = 17;
            for (int candidate = 1; candidate <= 17; candidate++) {
                scientific = ordinal.format (buffer, "%%.%de".printf (candidate - 1));
                if (double.parse (scientific) == ordinal) {
                    precision = candidate;
                    break;
                }
            }
            int exponent = int.parse (scientific.split ("e")[1]);
            if (exponent >= -4 && exponent < 16) {
                int decimals = int.max (0, (precision - 1) - exponent);
                string fixed = ordinal.format (buffer, "%%.%df".printf (decimals));
                if (!fixed.contains (".")) {
                    fixed += ".0";
                }
                return fixed;
            }
            // C %e already emits at least two exponent digits, matching
            // Python ("1e-05", "1e+16"); the mantissa keeps shortest digits.
            return scientific;
        }

        public static string make (int release_id, double ordinal) {
            return "%d_%s".printf (release_id, format_ordinal (ordinal));
        }

        // Python round(x, 1) correctly rounds the exact binary value to one
        // decimal place, ties-to-even. g_ascii_formatd (double.format) is the
        // locale-independent, correctly rounded fixed conversion, so "%.1f"
        // followed by parsing back reproduces it exactly: 240.25 -> 240.2
        // (exact binary tie, even), 120.55 -> 120.5 (binary value below the
        // decimal tie), 0.05 -> 0.1 (binary value above it). Math.round is
        // half-away-from-zero (240.25 -> 240.3, wrong); rounding a %.17g
        // string is also wrong because 17-digit rounding can land exactly on
        // a tie the binary value is not on (120.55 -> "120.55" -> 120.6).
        public static double round_position (double position) {
            if (!position.is_finite ()) {
                return position;
            }
            // At |x| >= 2^52 every double is integral, so Python round(x, 1)
            // returns x unchanged. The guard also keeps the %.1f expansion
            // inside DTOSTR_BUF_SIZE: g_ascii_formatd truncates longer fixed
            // renderings (|x| >= ~1e38), which would corrupt the result.
            if (position.abs () >= 4503599627370496.0) {
                return position;
            }
            char buffer[DTOSTR_BUF_SIZE];
            string text = position.format (buffer, "%.1f");
            return double.parse (text);
        }

        public static bool parse_ordinal (string text, out double ordinal) {
            ordinal = 0.0;
            if (text.length == 0) {
                return false;
            }
            double value;
            string unparsed;
            if (!double.try_parse (text, out value, out unparsed) || !value.is_finite ()) {
                return false;
            }
            ordinal = value;
            return true;
        }
    }
}
