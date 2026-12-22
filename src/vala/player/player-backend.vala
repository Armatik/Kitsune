// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public errordomain PlayerError {
        UNAVAILABLE
    }

    // Backends with an initial seek can avoid loading the first segment
    // before resuming or replacing a stream at a different quality.
    public interface PositionedPlayback : Object {
        public abstract void open_at (string uri, double seconds, bool paused);
    }

    public interface PlayerBackend : Object {
        public signal void state_changed (string state);
        public signal void position_updated (int position, int duration);
        public signal void error (string message);
        public signal void eos ();
        public signal void buffering (int percent);

        public abstract Gdk.Paintable? paintable { get; }
        public abstract bool is_playing { get; }
        public abstract void play_uri (string uri);
        public abstract void play ();
        public abstract void pause ();
        public abstract void stop ();
        public abstract void toggle_play_pause ();
        public abstract void seek (double position_seconds);
        public abstract double get_position ();
        public abstract double get_duration ();
        public abstract double get_buffered_end ();
        public abstract double get_volume ();
        public abstract void set_volume (double volume);
        public abstract void set_rate (double rate);
        public abstract void reset_pipeline ();
        public abstract void cleanup ();
    }
}
