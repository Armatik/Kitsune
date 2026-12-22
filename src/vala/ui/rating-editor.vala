// SPDX-License-Identifier: GPL-3.0-or-later

// Editors own their preview. Only explicit signals may change the account;
// the control supplies verified scores and guards writes across sessions.
public interface Kitsune.RatingEditor : Gtk.Widget {
    public signal void score_confirmed (int score);
    public signal void remove_requested ();
    public signal void dismiss_requested ();

    public abstract void set_server_actions_available (bool available);
    internal abstract void set_confirmed_score (int? score);
    // The desktop default of 5 isn't a choice until the user selects it.
    internal abstract int? preview_score ();
    internal abstract void configure_dialog (Adw.Dialog dialog);
    internal abstract Gtk.Widget initial_focus ();
}
