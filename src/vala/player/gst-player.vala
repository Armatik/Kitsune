// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class GstPlayer : Object, PlayerBackend {
        private Gst.Element playbin;
        private Gdk.Paintable? paintable_value;
        private Gst.State target_state = Gst.State.NULL;
        private bool buffering_active = false;
        private double rate = 1.0;
        private double target_rate = 1.0;
        private double volume_value = 1.0;
        private uint position_timer = 0;
        private ulong bus_handler = 0;
        private bool cleaned_up = false;

        public Gdk.Paintable? paintable { get { return paintable_value; } }
        public bool is_playing {
            get {
                Gst.State cur; Gst.State pend;
                playbin.get_state (out cur, out pend, 0);
                return cur == Gst.State.PLAYING;
            }
        }

        public GstPlayer () throws PlayerError {
            if (!Gst.is_initialized ()) {
                unowned string[] argv = null;
                Gst.init (ref argv);
            }
            playbin = make_playbin ();
            setup_video_sink ();
            setup_audio_filter ();
            watch_bus ();
        }

        private static Gst.Element make_playbin () throws PlayerError {
            var bin = Gst.ElementFactory.make ("playbin3", "playbin");
            if (bin == null) {
                bin = Gst.ElementFactory.make ("playbin", "playbin");
            }
            if (bin == null) {
                throw new PlayerError.UNAVAILABLE (
                    "GStreamer playbin not available. Install gstreamer1.0-plugins-base.");
            }
            return bin;
        }

        private void watch_bus () {
            var bus = playbin.get_bus ();
            bus.add_signal_watch ();
            bus_handler = bus.message.connect (on_bus_message);
        }

        private void unwatch_bus () {
            var bus = playbin.get_bus ();
            if (bus_handler != 0) {
                GLib.SignalHandler.disconnect (bus, bus_handler);
                bus_handler = 0;
            }
            bus.remove_signal_watch ();
        }

        private void setup_video_sink () {
            var sink = Gst.ElementFactory.make ("gtk4paintablesink", "gtksink");
            if (sink == null) {
                GLib.warning ("gtk4paintablesink not available");
                return;
            }
            var value = GLib.Value (typeof (Gdk.Paintable));
            sink.get_property ("paintable", ref value);
            paintable_value = (Gdk.Paintable?) value.get_object ();
            // macOS: avoid glsinkbin because GstGL can't wrap the native
            // NSView-backed paintable reliably; use the direct sink (oracle parity).
            if (GLib.Environment.get_os_info ("NAME") == "Darwin") {
                playbin.set_property ("video-sink", sink);
                return;
            }
            var gl_sink = Gst.ElementFactory.make ("glsinkbin", "glsink");
            if (gl_sink != null && gl_context_usable ()) {
                gl_sink.set_property ("sink", sink);
                playbin.set_property ("video-sink", gl_sink);
            } else {
                playbin.set_property ("video-sink", sink);
            }
        }

        private bool gl_context_usable () {
            var display = Gdk.Display.get_default ();
            if (display == null) {
                return false;
            }
            try {
                var context = display.create_gl_context ();
                context.realize ();
                return true;
            } catch (GLib.Error e) {
                GLib.debug ("GL context unusable, using gtk4paintablesink: %s", e.message);
                return false;
            }
        }

        private void setup_audio_filter () {
            string[] names = { "audioconvert", "audioresample", "scaletempo",
                               "audioconvert", "audioresample" };
            Gst.Element[] elements = {};
            foreach (var name in names) {
                var element = Gst.ElementFactory.make (name, null);
                if (element == null) {
                    GLib.warning ("scaletempo pipeline unavailable, pitch may distort");
                    return;
                }
                elements += element;
            }
            var bin = new Gst.Bin ("audiofilterbin");
            foreach (var element in elements) {
                bin.add (element);
            }
            for (int i = 0; i < elements.length - 1; i++) {
                elements[i].link (elements[i + 1]);
            }
            bin.add_pad (new Gst.GhostPad ("sink", elements[0].get_static_pad ("sink")));
            bin.add_pad (new Gst.GhostPad ("src", elements[elements.length - 1].get_static_pad ("src")));
            playbin.set_property ("audio-filter", bin);
        }

        public void reset_pipeline () {
            unwatch_bus ();
            playbin.set_state (Gst.State.NULL);
            try {
                playbin = make_playbin ();
            } catch (PlayerError e) {
                GLib.critical ("%s", e.message);
                return;
            }
            setup_video_sink ();
            setup_audio_filter ();
            target_state = Gst.State.NULL;
            buffering_active = false;
            rate = 1.0;
            target_rate = 1.0;
            volume_value = 1.0;
            watch_bus ();
        }

        public void play_uri (string uri) {
            // TLS-only streams, except the established loopback test seam.
            if (!(uri.has_prefix ("https://") || MediaUrl.is_loopback_stream (uri))) {
                error (_("Invalid stream URL"));
                return;
            }
            playbin.set_state (Gst.State.NULL);
            playbin.set_property ("uri", uri);
            target_state = Gst.State.PLAYING;
            buffering_active = false;
            rate = 1.0;
            playbin.set_state (Gst.State.PLAYING);
            start_position_timer ();
        }

        public void play () {
            target_state = Gst.State.PLAYING;
            playbin.set_state (Gst.State.PLAYING);
            start_position_timer ();
        }

        public void pause () {
            target_state = Gst.State.PAUSED;
            playbin.set_state (Gst.State.PAUSED);
            stop_position_timer ();
        }

        public void stop () {
            stop_position_timer ();
            target_state = Gst.State.NULL;
            buffering_active = false;
            rate = 1.0;
            playbin.set_state (Gst.State.NULL);
        }

        public void toggle_play_pause () {
            if (is_playing) {
                pause ();
            } else {
                play ();
            }
        }

        public void seek (double position_seconds) {
            double pos = double.max (0.0, position_seconds);
            playbin.seek (target_rate, Gst.Format.TIME,
                Gst.SeekFlags.FLUSH | Gst.SeekFlags.ACCURATE,
                Gst.SeekType.SET, (int64) (pos * Gst.SECOND),
                Gst.SeekType.NONE, (int64) (-1));
            rate = target_rate;
        }

        public double get_position () {
            int64 pos;
            return playbin.query_position (Gst.Format.TIME, out pos)
                ? (double) pos / Gst.SECOND : 0.0;
        }

        public double get_duration () {
            int64 dur;
            return playbin.query_duration (Gst.Format.TIME, out dur)
                ? (double) dur / Gst.SECOND : 0.0;
        }

        public double get_buffered_end () {
            var query = new Gst.Query.buffering (Gst.Format.TIME);
            if (!playbin.query (query)) {
                return -1.0;
            }
            int64 max_end = 0;
            uint n = query.get_n_buffering_ranges ();
            for (uint i = 0; i < n; i++) {
                int64 start; int64 stop;
                if (query.parse_nth_buffering_range (i, out start, out stop) && stop > max_end) {
                    max_end = stop;
                }
            }
            return max_end > 0 ? (double) max_end / Gst.SECOND : -1.0;
        }

        public double get_volume () {
            return volume_value;
        }

        public void set_volume (double volume) {
            volume_value = double.max (0.0, double.min (1.0, volume));
            playbin.set_property ("volume", volume_value);
        }

        public void set_rate (double rate) {
            target_rate = double.max (0.25, double.min (3.0, rate));
            Gst.State cur; Gst.State pend;
            playbin.get_state (out cur, out pend, 0);
            if (cur == Gst.State.PLAYING || cur == Gst.State.PAUSED) {
                apply_rate ();
            }
        }

        private void apply_rate () {
            playbin.seek (target_rate, Gst.Format.TIME, Gst.SeekFlags.FLUSH,
                Gst.SeekType.NONE, 0, Gst.SeekType.NONE, (int64) (-1));
            rate = target_rate;
        }

        private void start_position_timer () {
            if (position_timer == 0) {
                position_timer = GLib.Timeout.add (500, () => {
                    position_updated ((int) get_position (), (int) get_duration ());
                    return GLib.Source.CONTINUE;
                });
            }
        }

        private void stop_position_timer () {
            if (position_timer != 0) {
                GLib.Source.remove (position_timer);
                position_timer = 0;
            }
        }

        private static string state_name (Gst.State state) {
            switch (state) {
            case Gst.State.NULL: return "stopped";
            case Gst.State.PAUSED: return "paused";
            case Gst.State.PLAYING: return "playing";
            default: return "unknown";
            }
        }

        private void on_bus_message (Gst.Bus bus, Gst.Message msg) {
            switch (msg.type) {
            case Gst.MessageType.ERROR:
                GLib.Error err; string debug;
                msg.parse_error (out err, out debug);
                GLib.warning ("pipeline error: %s (debug: %s)", err.message, debug);
                error (err.message);
                stop ();
                break;
            case Gst.MessageType.EOS:
                // Stop the OLD pipeline before PlayerView auto-advances; a
                // later stop() would otherwise tear down the new episode.
                stop ();
                eos ();
                break;
            case Gst.MessageType.BUFFERING:
                int percent;
                msg.parse_buffering (out percent);
                buffering (percent);
                if (percent < 100) {
                    if (!buffering_active) {
                        buffering_active = true;
                        playbin.set_state (Gst.State.PAUSED);
                    }
                } else {
                    buffering_active = false;
                    if (target_state == Gst.State.PLAYING) {
                        playbin.set_state (Gst.State.PLAYING);
                    }
                }
                break;
            case Gst.MessageType.STATE_CHANGED:
                if (msg.src != playbin) {
                    break;
                }
                Gst.State old_state; Gst.State new_state; Gst.State pending;
                msg.parse_state_changed (out old_state, out new_state, out pending);
                if (rate != target_rate &&
                    (new_state == Gst.State.PLAYING || new_state == Gst.State.PAUSED)) {
                    apply_rate ();
                }
                state_changed (state_name (new_state));
                break;
            default:
                break;
            }
        }

        public void cleanup () {
            if (cleaned_up) {
                return;
            }
            cleaned_up = true;
            unwatch_bus ();
            stop ();
            playbin.set_state (Gst.State.NULL);
        }
    }
}
