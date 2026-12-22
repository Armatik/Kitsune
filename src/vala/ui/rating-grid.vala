// SPDX-License-Identifier: GPL-3.0-or-later

internal class Kitsune.RatingGrid : Gtk.Grid {
    private const int COLUMNS = 5;
    private const int MAX_SCORE = 10;
    private int selected = 5;

    internal signal void preview_changed (int score);

    internal RatingGrid () {
        Object (column_homogeneous: true, row_homogeneous: true, column_spacing: 8,
                row_spacing: 8, hexpand: true, accessible_role: Gtk.AccessibleRole.RADIO_GROUP);
        update_property (Gtk.AccessibleProperty.LABEL, _("Your rating"));
        Gtk.ToggleButton? first = null;
        for (int index = 0; index < MAX_SCORE; index++) {
            int column = index % COLUMNS;
            int row = index / COLUMNS;
            int score = score_at (column, row);
            var button = new Gtk.ToggleButton.with_label (score.to_string ()) {
                tooltip_text = _("Rate %d").printf (score),
                accessible_role = Gtk.AccessibleRole.RADIO
            };
            button.add_css_class ("desktop-rating-score");
            if (first == null) {
                first = button;
            } else {
                button.group = first;
            }
            button.update_property (Gtk.AccessibleProperty.LABEL, button.tooltip_text);
            RatingStyle.apply (button, score);
            update_state_for_score (button);
            button.toggled.connect (update_state_for_score);
            button.clicked.connect (on_clicked);
            attach (button, column, row);
        }
        select_score (selected);
        var keys = new Gtk.EventControllerKey () { propagation_phase = Gtk.PropagationPhase.CAPTURE };
        keys.key_pressed.connect (on_key_pressed);
        add_controller (keys);
    }

    private static void update_state_for_score (Gtk.ToggleButton button) {
        button.update_state (Gtk.AccessibleState.CHECKED,
            button.active ? Gtk.AccessibleTristate.TRUE : Gtk.AccessibleTristate.FALSE);
    }

    private static int score_at (int column, int row) {
        return column + 1 + (row == 0 ? COLUMNS : 0);
    }

    internal Gtk.Widget selected_button () {
        return get_child_at ((selected - 1) % COLUMNS, selected > COLUMNS ? 0 : 1);
    }

    internal void select_score (int score) {
        selected = score.clamp (1, MAX_SCORE);
        var button = (Gtk.ToggleButton) selected_button ();
        button.active = true;
        if (get_focus_child () != null && get_focus_child () != button) {
            button.grab_focus ();
        }
    }

    // Only explicit input establishes a preview, including reselecting the
    // initial score while the account's rating is still loading.
    private void on_clicked (Gtk.Button button) {
        int column, row;
        query_child (button, out column, out row, null, null);
        select_score (score_at (column, row));
        preview_changed (selected);
    }

    public override bool focus (Gtk.DirectionType direction) {
        if (direction == Gtk.DirectionType.TAB_FORWARD || direction == Gtk.DirectionType.TAB_BACKWARD) {
            return get_focus_child () == null && selected_button ().grab_focus ();
        }
        return base.focus (direction);
    }

    private bool on_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
        if (get_focus_child () == null || (state & Gtk.accelerator_get_default_mod_mask ()) != 0) {
            return false;
        }
        int delta;
        switch (keyval) {
            case Gdk.Key.Left:
            case Gdk.Key.KP_Left:
                delta = get_direction () == Gtk.TextDirection.RTL ? 1 : -1;
                break;
            case Gdk.Key.Right:
            case Gdk.Key.KP_Right:
                delta = get_direction () == Gtk.TextDirection.RTL ? -1 : 1;
                break;
            case Gdk.Key.Up:
            case Gdk.Key.KP_Up:
                delta = COLUMNS;
                break;
            case Gdk.Key.Down:
            case Gdk.Key.KP_Down:
                delta = -COLUMNS;
                break;
            default:
                return false;
        }
        int next = selected + delta;
        if (next >= 1 && next <= MAX_SCORE) {
            select_score (next);
            preview_changed (selected);
        }
        return true;
    }
}
