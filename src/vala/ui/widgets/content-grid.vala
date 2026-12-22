// SPDX-License-Identifier: GPL-3.0-or-later

public interface Kitsune.PosterCard : Object {
    public abstract void set_compact (bool compact);

    internal static void size_poster (bool compact, Gtk.Box box, Adw.Clamp poster, Adw.Clamp text,
                                      Gtk.Overlay overlay, Gtk.Picture image, Gtk.Picture glow) {
        int width = compact ? 150 : 180;
        int height = compact ? 210 : 250;
        box.width_request = width;
        poster.maximum_size = text.maximum_size = width;
        overlay.set_size_request (width, height);
        image.set_size_request (width, height);
        glow.set_size_request (width, height);
    }
}

[GtkTemplate (ui = "/net/armatik/Kitsune/content_grid.ui")]
public class Kitsune.ContentGrid : Gtk.Box {
    private const double SCROLL_UP_THRESHOLD = 600;
    private const double SCROLL_NEAR_END_OFFSET = 200;

    [GtkChild] private unowned Gtk.ScrolledWindow scrolled;
    [GtkChild] private unowned Gtk.Box content_box;
    [GtkChild] private unowned Gtk.FlowBox flowbox;
    [GtkChild] private unowned Adw.Spinner spinner;
    [GtkChild] private unowned Adw.Spinner initial_spinner;
    [GtkChild] private unowned Gtk.Label end_label;
    [GtkChild] private unowned Gtk.Revealer scroll_up_revealer;
    [GtkChild] private unowned Gtk.Revealer pull_refresh_revealer;

    public signal void child_activated (Gtk.FlowBoxChild child);
    public signal void scroll_near_end ();
    public signal void retry ();

    private bool narrow;
    private bool _has_content = false;
    private Gtk.Box? error_widget = null;
    private Gtk.Adjustment vadjustment;
    private ulong scroll_handler_id = 0;
    private double saved_scroll_value = 0;
    private bool has_saved_scroll_value = false;

    // Soft top→fade backdrop for the pull-refresh revealer area, matching
    // the libadwaita overshoot glow tone. One static provider replaces the
    // Python string-identity register_css pattern (per the design spec).
    private static bool pull_refresh_css_registered = false;

    construct {
        register_pull_refresh_css ();
        vadjustment = scrolled.get_vadjustment ();
        scroll_handler_id = vadjustment.value_changed.connect (on_scroll);
    }

    public override void dispose () {
        if (scroll_handler_id != 0) {
            GLib.SignalHandler.disconnect (vadjustment, scroll_handler_id);
            scroll_handler_id = 0;
        }
        base.dispose ();
    }

    private static void register_pull_refresh_css () {
        if (pull_refresh_css_registered) {
            return;
        }
        var provider = new Gtk.CssProvider ();
        provider.load_from_string (
            ".pull-refresh-bg {"
            + " background: linear-gradient(to bottom,"
            + " alpha(currentColor, 0.07),"
            + " alpha(currentColor, 0)); }"
        );
        Gtk.StyleContext.add_provider_for_display (
            Gdk.Display.get_default (), provider,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        );
        pull_refresh_css_registered = true;
    }

    public Gtk.ScrolledWindow get_scrolled_window () {
        return scrolled;
    }

    public void set_narrow (bool narrow) {
        if (this.narrow == narrow) { return; }
        this.narrow = narrow;
        flowbox.set_min_children_per_line (narrow ? 1 : 2);
        flowbox.set_max_children_per_line (narrow ? 2 : 6);
        flowbox.set_column_spacing (narrow ? 6 : 12);
        content_box.set_margin_bottom (narrow ? 52 : 0);
        for (var child = flowbox.get_first_child (); child != null; child = child.get_next_sibling ()) {
            if (child is PosterCard) { ((PosterCard) child).set_compact (narrow); }
        }
    }

    public void set_spinner_visible (bool visible) {
        if (_has_content) {
            spinner.set_visible (visible);
        } else {
            initial_spinner.set_visible (visible);
        }
    }

    public void set_pull_refresh_active (bool active) {
        pull_refresh_revealer.set_reveal_child (active);
    }

    public void show_error () {
        spinner.set_visible (false);
        initial_spinner.set_visible (false);
        clear_error ();
        var error = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
        };
        var image = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.cross-large-symbolic") {
            pixel_size = 48,
        };
        image.add_css_class ("error");
        error.append (image);
        var label = new Gtk.Label (_("Failed to load content"));
        label.add_css_class ("dim-label");
        error.append (label);
        // Python parity: the Retry button only exists when a retry handler
        // is wired; with signals that means a pending handler.
        if (GLib.Signal.has_handler_pending (
                this, GLib.Signal.lookup ("retry", typeof (ContentGrid)), 0, true)) {
            var button = new Gtk.Button.with_label (_("Retry")) {
                halign = Gtk.Align.CENTER,
            };
            button.add_css_class ("pill");
            button.clicked.connect (() => { retry (); });
            error.append (button);
        }
        error_widget = error;
        if (!_has_content) {
            var overlay = initial_spinner.get_parent () as Gtk.Overlay;
            overlay.add_overlay (error);
        } else {
            error.set_margin_top (24);
            error.set_margin_bottom (24);
            var parent = spinner.get_parent () as Gtk.Box;
            parent.insert_child_after (error, spinner);
        }
    }

    public void clear_error () {
        if (error_widget != null) {
            var parent = error_widget.get_parent ();
            if (parent != null) {
                if (parent is Gtk.Overlay) {
                    ((Gtk.Overlay) parent).remove_overlay (error_widget);
                } else {
                    ((Gtk.Box) parent).remove (error_widget);
                }
            }
            error_widget = null;
        }
    }

    public void show_end (string? text = null) {
        spinner.set_visible (false);
        initial_spinner.set_visible (false);
        if (text != null) {
            end_label.set_label (text);
        }
        end_label.set_visible (true);
    }

    public void clear (bool preserve_scroll = false) {
        // Sync-triggered repopulations must not teleport the user to the
        // top of the list.
        if (preserve_scroll) {
            saved_scroll_value = vadjustment.get_value ();
            has_saved_scroll_value = true;
        }
        _has_content = false;
        end_label.set_visible (false);
        clear_error ();
        var child = flowbox.get_first_child ();
        while (child != null) {
            var next = child.get_next_sibling ();
            flowbox.remove (child);
            child = next;
        }
        if (preserve_scroll) {
            GLib.Idle.add_full (GLib.Priority.LOW, restore_scroll);
        } else {
            vadjustment.set_value (0);
        }
    }

    private bool restore_scroll () {
        if (has_saved_scroll_value) {
            has_saved_scroll_value = false;
            double upper = vadjustment.get_upper () - vadjustment.get_page_size ();
            if (upper < 0) {
                upper = 0;
            }
            vadjustment.set_value (saved_scroll_value < upper ? saved_scroll_value : upper);
        }
        return GLib.Source.REMOVE;
    }

    public bool has_content () {
        return _has_content;
    }

    public void append_child (Gtk.Widget widget) {
        if (!_has_content) {
            _has_content = true;
            initial_spinner.set_visible (false);
        }
        if (widget is PosterCard) { ((PosterCard) widget).set_compact (narrow); }
        flowbox.append (widget);
    }

    private void on_scroll (Gtk.Adjustment adjustment) {
        double value = adjustment.get_value ();
        scroll_up_revealer.set_reveal_child (value > SCROLL_UP_THRESHOLD);
        if (value + adjustment.get_page_size () >= adjustment.get_upper () - SCROLL_NEAR_END_OFFSET) {
            scroll_near_end ();
        }
    }

    [GtkCallback]
    private void on_scroll_up () {
        vadjustment.set_value (0);
    }

    [GtkCallback]
    private void on_activated (Gtk.FlowBoxChild child) {
        child_activated (child);
    }
}
