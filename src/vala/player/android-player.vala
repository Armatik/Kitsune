// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class AndroidPlayer : Object, PlayerBackend, PositionedPlayback {
        // Only accessed from the GTK thread. Each load gets a new identifier
        // so queued callbacks cannot advance a replacement stream.
        private static HashTable<uint, unowned AndroidPlayer>? sessions;
        private static uint sequence;
        private uint session;
        private Gdk.Surface surface;
        private double volume = 1;
        private double rate = 1;
        private double position;
        private double duration;
        private double buffered;
        // Must match VideoLayer.report in the Android bridge.
        private enum State { BUFFERING, PLAYING, PAUSED, ENDED, ERROR, IDLE }
        private State last_state = State.IDLE;
        private bool closed;

        public AndroidPlayer (Gdk.Surface surface) {
            this.surface = surface;
            if (sessions == null) {
                sessions = new HashTable<uint, unowned AndroidPlayer> (direct_hash, direct_equal);
            }
        }

        // SurfaceView supplies the pixels directly to the Android compositor.
        public Gdk.Paintable? paintable { get { return null; } }
        public bool is_playing { get { return last_state == State.PLAYING; } }

        [CCode (cname = "kitsune_android_command", cheader_filename = "player.h")]
        private static extern bool send_command (Gdk.Surface surface, uint session,
                                                  string command, double value, string? uri);

        private void send (string command, double value = 0, string? uri = null) {
            if (session != 0 && !send_command (surface, session, command, value, uri)) {
                error (_("Player backend unavailable"));
            }
        }

        public void play_uri (string uri) {
            open_at (uri, 0, false);
        }

        public void open_at (string uri, double seconds, bool paused) {
            if (closed) { return; }
            if (session != 0) { sessions.remove (session); }
            session = ++sequence;
            sessions.insert (session, this);
            position = seconds;
            duration = buffered = 0;
            last_state = State.IDLE;
            send (paused ? "open-paused" : "open", seconds, uri);
            send ("volume", volume);
            if (rate != 1) { send ("rate", rate); }
        }

        internal void rotate () { send ("rotate"); }
        public void play () { send ("play"); }
        public void pause () { send ("pause"); }
        public void toggle_play_pause () { send ("toggle"); }
        public void seek (double position_seconds) {
            position = double.max (0, position_seconds);
            send ("seek", position);
        }
        public double get_position () { return position; }
        public double get_duration () { return duration; }
        public double get_buffered_end () { return buffered; }
        public double get_volume () { return volume; }
        public void set_volume (double volume) {
            this.volume = volume.clamp (0, 1);
            send ("volume", this.volume);
        }
        public void set_rate (double rate) {
            this.rate = rate;
            send ("rate", rate);
        }
        public void stop () {
            if (session == 0) { return; }
            sessions.remove (session);
            send ("stop");
            last_state = State.IDLE;
        }
        // Reuse the surface and orientation when PlayerView replaces the episode.
        public void reset_pipeline () {}
        public void cleanup () {
            closed = true;
            if (session != 0) {
                sessions.remove (session);
                send_command (surface, session, "release", 0, null);
                session = 0;
            }
        }
        public override void dispose () {
            cleanup ();
            base.dispose ();
        }

        [CCode (cname = "kitsune_android_report")]
        public static void report (uint id, int code, double position, double duration, double buffered) {
            State state = (State) code;
            AndroidPlayer? player = sessions.lookup (id);
            if (player == null) { return; }
            player.position = position;
            player.duration = duration;
            player.buffered = buffered;
            if (state != player.last_state) {
                player.last_state = state;
                switch (state) {
                    case State.BUFFERING:
                        player.buffering (0);
                        break;
                    case State.PLAYING:
                    case State.PAUSED:
                        player.buffering (100);
                        player.state_changed (state == State.PLAYING ? "playing" : "paused");
                        break;
                    case State.ENDED:
                        player.eos ();
                        return;
                    default:
                        player.error (_("No playable stream for this episode"));
                        return;
                }
            }
            if (state == State.PLAYING || state == State.PAUSED) {
                player.position_updated ((int) position, (int) duration);
            }
        }
    }
}
