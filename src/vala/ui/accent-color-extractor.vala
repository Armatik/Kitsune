// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public struct RgbPoint {
        public uint8 r;
        public uint8 g;
        public uint8 b;

        public bool equal (RgbPoint other) {
            return r == other.r && g == other.g && b == other.b;
        }
    }

    public class AccentColorExtractor : Object {
        public const int FALLBACK_R = 80;
        public const int FALLBACK_G = 80;
        public const int FALLBACK_B = 120;
        private const int SAMPLE_SIZE = 32;
        private const uint64 CSS_SEED = 20261211;

        public static RgbPoint fallback_point () {
            var point = RgbPoint ();
            point.r = (uint8) FALLBACK_R;
            point.g = (uint8) FALLBACK_G;
            point.b = (uint8) FALLBACK_B;
            return point;
        }

        public static bool is_interesting (RgbPoint point) {
            int brightness = (point.r + point.g + point.b) / 3;
            if (brightness < 20 || brightness > 240) {
                return false;
            }
            uint8 high = point.r;
            uint8 low = point.r;
            if (point.g > high) high = point.g;
            if (point.b > high) high = point.b;
            if (point.g < low) low = point.g;
            if (point.b < low) low = point.b;
            return (high - low) > 15;
        }

        public static RgbPoint[] extract_from_pixels (RgbPoint[] pixels, int count) {
            RgbPoint[] interesting = {};
            foreach (var pixel in pixels) {
                if (is_interesting (pixel)) {
                    interesting += pixel;
                }
            }
            if (interesting.length == 0) {
                return { fallback_point () };
            }
            int target = count;
            if (target < 2) target = 2;
            if (target > 6) target = 6;
            return median_cut (interesting, target);
        }

        private static RgbPoint average (RgbPoint[] pixels) {
            uint sum_r = 0;
            uint sum_g = 0;
            uint sum_b = 0;
            foreach (var pixel in pixels) {
                sum_r += pixel.r;
                sum_g += pixel.g;
                sum_b += pixel.b;
            }
            var point = RgbPoint ();
            point.r = (uint8) (sum_r / pixels.length);
            point.g = (uint8) (sum_g / pixels.length);
            point.b = (uint8) (sum_b / pixels.length);
            return point;
        }

        private static int compare_pixel (RgbPoint a, RgbPoint b, int split) {
            uint8 left = 0;
            uint8 right = 0;
            switch (split) {
                case 1:
                    left = a.g;
                    right = b.g;
                    break;
                case 2:
                    left = a.b;
                    right = b.b;
                    break;
                default:
                    left = a.r;
                    right = b.r;
                    break;
            }
            if (left < right) return -1;
            if (left > right) return 1;
            return 0;
        }

        private static RgbPoint[] median_cut (RgbPoint[] pixels, int depth) {
            if (depth <= 1 || pixels.length <= 1) {
                return { average (pixels) };
            }
            int min_r = 255;
            int min_g = 255;
            int min_b = 255;
            int max_r = 0;
            int max_g = 0;
            int max_b = 0;
            foreach (var pixel in pixels) {
                if (pixel.r < min_r) min_r = pixel.r;
                if (pixel.g < min_g) min_g = pixel.g;
                if (pixel.b < min_b) min_b = pixel.b;
                if (pixel.r > max_r) max_r = pixel.r;
                if (pixel.g > max_g) max_g = pixel.g;
                if (pixel.b > max_b) max_b = pixel.b;
            }
            int range_r = max_r - min_r;
            int range_g = max_g - min_g;
            int range_b = max_b - min_b;
            int split = 0;
            int widest = range_r;
            if (range_g > widest) {
                widest = range_g;
                split = 1;
            }
            if (range_b > widest) {
                split = 2;
            }
            var sorted = pixels.copy ();
            for (int i = 1; i < sorted.length; i++) {
                var key = sorted[i];
                int j = i - 1;
                while (j >= 0 && compare_pixel (sorted[j], key, split) > 0) {
                    sorted[j + 1] = sorted[j];
                    j--;
                }
                sorted[j + 1] = key;
            }
            int mid = sorted.length / 2;
            RgbPoint[] first = {};
            RgbPoint[] second = {};
            for (int index = 0; index < sorted.length; index++) {
                if (index < mid) {
                    first += sorted[index];
                } else {
                    second += sorted[index];
                }
            }
            var result = median_cut (first, depth / 2);
            foreach (var point in median_cut (second, depth - depth / 2)) {
                result += point;
            }
            return result;
        }

        private static void throw_if_cancelled (GLib.Cancellable? cancellable) throws GLib.Error {
            if (cancellable != null && cancellable.is_cancelled ()) {
                throw new GLib.IOError.CANCELLED ("Accent extraction cancelled");
            }
        }

        private static async void yield_to_main_context () {
            GLib.Idle.add (() => {
                yield_to_main_context.callback ();
                return GLib.Source.REMOVE;
            });
            yield;
        }

        public async RgbPoint[] extract (Gdk.Texture texture, int count,
                                         GLib.Cancellable? cancellable = null) throws GLib.Error {
            throw_if_cancelled (cancellable);
            var pixbuf = yield decode_texture (texture, cancellable);
            throw_if_cancelled (cancellable);
            yield yield_to_main_context ();
            throw_if_cancelled (cancellable);
            var small = pixbuf;
            if (pixbuf.get_width () != SAMPLE_SIZE || pixbuf.get_height () != SAMPLE_SIZE) {
                small = pixbuf.scale_simple (SAMPLE_SIZE, SAMPLE_SIZE,
                    Gdk.InterpType.BILINEAR);
            }
            throw_if_cancelled (cancellable);
            var colors = extract_pixbuf (small, count, cancellable);
            throw_if_cancelled (cancellable);
            return colors;
        }

        public static RgbPoint[] extract_pixbuf (Gdk.Pixbuf pixbuf, int count,
                                                 GLib.Cancellable? cancellable = null) throws GLib.Error {
            var pixels = pixels_from_pixbuf (pixbuf, cancellable);
            return extract_from_pixels (pixels, count);
        }

        private static async Gdk.Pixbuf decode_texture (Gdk.Texture texture,
                                                        GLib.Cancellable? cancellable) throws GLib.Error {
            throw_if_cancelled (cancellable);
            var loader = new Gdk.PixbufLoader ();
            var loader_ref = new GLib.WeakRef (loader);
            loader.size_prepared.connect (() => {
                var active_loader = (Gdk.PixbufLoader?) loader_ref.get ();
                if (active_loader != null) {
                    active_loader.set_size (SAMPLE_SIZE, SAMPLE_SIZE);
                }
            });
            loader.write_bytes (texture.save_to_png_bytes ());
            throw_if_cancelled (cancellable);
            loader.close ();
            throw_if_cancelled (cancellable);
            var pixbuf = loader.get_pixbuf ();
            if (pixbuf == null) {
                throw new GLib.IOError.FAILED ("Could not decode texture");
            }
            return pixbuf;
        }

        private static RgbPoint[] pixels_from_pixbuf (Gdk.Pixbuf pixbuf,
                                                       GLib.Cancellable? cancellable) throws GLib.Error {
            RgbPoint[] pixels = {};
            int channels = pixbuf.get_n_channels ();
            int rowstride = pixbuf.get_rowstride ();
            unowned uint8[] data = pixbuf.get_pixels ();
            for (int y = 0; y < pixbuf.get_height (); y++) {
                throw_if_cancelled (cancellable);
                for (int x = 0; x < pixbuf.get_width (); x++) {
                    int offset = y * rowstride + x * channels;
                    var point = RgbPoint ();
                    point.r = data[offset];
                    point.g = data[offset + 1];
                    point.b = data[offset + 2];
                    pixels += point;
                }
            }
            throw_if_cancelled (cancellable);
            return pixels;
        }

        private static string noise_data_uri () {
            const int size = 64;
            var pixbuf = new Gdk.Pixbuf (Gdk.Colorspace.RGB, true, 8, size, size);
            unowned uint8[] data = pixbuf.get_pixels ();
            int rowstride = pixbuf.get_rowstride ();
            var random = new GLib.Rand.with_seed ((uint32) (CSS_SEED + 1));
            for (int y = 0; y < size; y++) {
                for (int x = 0; x < size; x++) {
                    int offset = y * rowstride + x * 4;
                    uint8 value = (uint8) random.int_range (0, 256);
                    data[offset] = value;
                    data[offset + 1] = value;
                    data[offset + 2] = value;
                    data[offset + 3] = (uint8) random.int_range (4, 13);
                }
            }
            try {
                uint8[] png;
                pixbuf.save_to_bufferv (out png, "png", {}, {});
                return "url(\"data:image/png;base64,%s\")".printf (GLib.Base64.encode (png));
            } catch (GLib.Error error) {
                return "";
            }
        }

        private static string css_number (double value, int precision) {
            return "%.*f".printf (precision, value).replace (",", ".");
        }

        public static string gradient_css (RgbPoint[] colors, int points, bool glass) {
            RgbPoint[] source = colors;
            if (source.length == 0) {
                source = { fallback_point () };
            }
            int chosen_count = points;
            if (chosen_count < 2) chosen_count = 2;
            if (chosen_count > source.length) chosen_count = (int) source.length;
            if (chosen_count > 6) chosen_count = 6;
            var seed = new GLib.Rand.with_seed ((uint32) CSS_SEED);
            RgbPoint[] chosen = {};
            int[] remaining = {};
            for (int index = 0; index < source.length; index++) {
                remaining += index;
            }
            for (int index = 0; index < chosen_count; index++) {
                int selected = seed.int_range (0, remaining.length);
                chosen += source[remaining[selected]];
                for (int tail = selected; tail < remaining.length - 1; tail++) {
                    remaining[tail] = remaining[tail + 1];
                }
                remaining.length -= 1;
            }
            string[] layers = {};
            for (int index = 0; index < chosen.length; index++) {
                var point = chosen[index];
                double cx = (0.1 + seed.next_double () * 0.8) * 100.0;
                double cy = (0.05 + seed.next_double () * 0.5) * 100.0;
                double radius = (0.25 + seed.next_double () * 0.25) * 100.0;
                double alpha = 0.6 + seed.next_double () * 0.35;
                layers += "radial-gradient(circle at %s%% %s%%, rgba(%u,%u,%u,%s) 0%%, rgba(%u,%u,%u,0) %s%%)".printf (
                    css_number (cx, 2), css_number (cy, 2), point.r, point.g, point.b,
                    css_number (alpha, 3), point.r, point.g, point.b, css_number (radius, 2));
            }
            if (glass) {
                layers += noise_data_uri ();
            }
            string[] blend_modes = {};
            string[] sizes = {};
            for (int index = 0; index < chosen.length; index++) {
                blend_modes += "normal";
                sizes += "cover";
            }
            if (glass) {
                blend_modes += "normal";
                sizes += "64px 64px";
            }
            var css = new StringBuilder ();
            css.append ("background-image: ");
            css.append_printf ("%s;", string.joinv (", ", layers));
            if (glass) {
                css.append_printf (" background-blend-mode: %s;", string.joinv (", ", blend_modes));
                css.append_printf (" background-size: %s;", string.joinv (", ", sizes));
            }
            return css.str;
        }
    }
}
