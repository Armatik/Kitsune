// SPDX-License-Identifier: GPL-3.0-or-later

// Track one horizontal step. The owner handles selection and its animation.
internal class Kitsune.HomeSwipeBox : Gtk.Box, Adw.Swipeable {
    internal signal void stepped (int delta);
    internal bool swiping { get; private set; }
    public Adw.SwipeTracker tracker { get; private set; }
    private double progress;
    private bool previous;
    private bool next;

    internal HomeSwipeBox (Gtk.Widget child) {
        Object (orientation: Gtk.Orientation.VERTICAL);
        append (child);
        tracker = new Adw.SwipeTracker (this) { orientation = Gtk.Orientation.HORIZONTAL };
        sync_direction ();
        direction_changed.connect (sync_direction);
        tracker.begin_swipe.connect (begin);
        tracker.update_swipe.connect (update);
        tracker.end_swipe.connect (end);
    }

    private void sync_direction () {
        tracker.reversed = get_direction () == Gtk.TextDirection.RTL;
    }

    internal void set_steps (bool previous, bool next) {
        this.previous = previous;
        this.next = next;
        tracker.enabled = previous || next;
    }

    private void begin () {
        swiping = true;
    }

    private void update (double value) {
        progress = value;
    }

    private void end (double velocity, double target) {
        progress = 0;
        swiping = false;
        if (previous && target < 0) stepped (-1);
        else if (next && target > 0) stepped (1);
    }

    public double get_cancel_progress () { return 0; }
    public double get_progress () { return progress; }
    public double get_distance () { return int.max (1, get_width ()); }

    public double[] get_snap_points () {
        if (previous && next) return { -1.0, 0.0, 1.0 };
        if (previous) return { -1.0, 0.0 };
        if (next) return { 0.0, 1.0 };
        return { 0.0 };
    }

    public Gdk.Rectangle get_swipe_area (Adw.NavigationDirection direction, bool is_drag) {
        return Gdk.Rectangle () { width = get_width (), height = get_height () };
    }
}
