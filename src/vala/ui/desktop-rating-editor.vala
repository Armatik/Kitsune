// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.DesktopRatingEditor : Gtk.Box {
    private const string RATING_CSS = """
        .desktop-rating-current {
            background: @headerbar_bg_color;
            border-radius: 999px;
            font-weight: 700;
            min-width: 72px;
            min-height: 72px;
        }
        .desktop-rating-score {
            background: alpha(@window_fg_color, 0.05);
            border-radius: 10px;
            padding: 0;
        }
        .desktop-rating-score:hover { background: alpha(@window_fg_color, 0.12); }
        .desktop-rating-score-selected {
            background: alpha(currentColor, 0.18);
            box-shadow: inset 0 0 0 1px alpha(currentColor, 0.45);
        }
        .desktop-rating-remove {
            background: alpha(@window_fg_color, 0.055);
            border-radius: 8px;
            padding: 8px 16px;
        }
        .desktop-rating-remove:hover { background: alpha(@window_fg_color, 0.12); }
        .desktop-rating-match {
            background: transparent;
            border-radius: 12px;
            padding: 8px;
        }
        .desktop-rating-match:hover { background: alpha(@window_fg_color, 0.06); }
        .desktop-rating-poster { border-radius: 12px; }
        .desktop-rating-match-poster { border-radius: 8px; }
        .own-rating-low { color: @error_color; }
        .own-rating-neutral { color: alpha(@window_fg_color, 0.6); }
        .own-rating-high { color: @success_color; text-shadow: none; }
        .rating-number-glow-8 { text-shadow: 0 0 8px alpha(@success_color, 0.22); }
        .rating-number-glow-9 {
            text-shadow: 0 0 16px alpha(@success_color, 0.8), 0 0 30px alpha(@success_color, 0.4);
        }
        .own-rating-perfect { color: #ffb21c; text-shadow: 0 0 26px alpha(#ffb21c, 0.95); }
        .rating-ambilight-8 {
            opacity: 0.16;
            filter: blur(16px) saturate(1.4) brightness(1.05);
            transform: translateY(5px) scale(1.03);
        }
        .rating-ambilight-9 {
            opacity: 0.3;
            filter: blur(18px) saturate(1.6) brightness(1.1);
            transform: translateY(6px) scale(1.05);
        }
        .rating-ambilight-10 {
            opacity: 0.58;
            filter: blur(22px) saturate(2.0) brightness(1.25);
            transform: translateY(7px) scale(1.09);
        }
    """;
    private static bool css_registered = false;

    public signal void score_confirmed (int score);
    public signal void remove_requested ();
    public signal void release_activated (Release release);

    private Release release;
    private ImageLoader image_loader;
    private RatingHistoryStore? history;
    private ulong history_handler;
    private bool previewing;
    private int? initial_score;
    private int selected_score;
    private Gtk.Label current_label;
    private Gtk.Button remove_button;
    private Gtk.Button confirm;
    private Gtk.Box matches;
    private Gtk.Label matches_subtitle;
    private Gtk.Label matches_empty;
    private HashTable<int, Gtk.Widget> match_rows = new HashTable<int, Gtk.Widget> (direct_hash, direct_equal);
    private Gtk.Picture poster;
    private CardAmbilight ambilight;
    private GLib.GenericArray<Gtk.Button> score_buttons = new GLib.GenericArray<Gtk.Button> ();
    private GLib.Cancellable poster_cancellable = new GLib.Cancellable ();
    private bool disposed = false;

    public DesktopRatingEditor (Release release, ImageLoader image_loader, int? own_score,
                                RatingHistoryStore? history = null) {
        Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 0,
            width_request: 860, height_request: 570, focusable: true);
        this.release = release;
        this.image_loader = image_loader;
        this.history = history;
        initial_score = own_score;
        selected_score = own_score ?? 5;
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (RATING_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
        append (editor_column ());
        append (new Gtk.Separator (Gtk.Orientation.VERTICAL));
        append (matches_column ());
        render_selection ();
        if (history != null) {
            history_handler = history.changed.connect (on_history_changed);
        }
        install_input ();
        load_poster (image_loader, release, ambilight, poster_cancellable);
    }

    private Gtk.Widget editor_column () {
        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 10) {
            width_request = 400,
            margin_top = 24,
            margin_bottom = 24,
            margin_start = 24,
            margin_end = 24
        };
        var summary = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) { halign = Gtk.Align.CENTER };
        poster = new Gtk.Picture () {
            width_request = 144,
            height_request = 204,
            content_fit = Gtk.ContentFit.CONTAIN,
            can_shrink = true,
            overflow = Gtk.Overflow.HIDDEN,
            css_classes = { "desktop-rating-poster" }
        };
        var overlay = new Gtk.Overlay ();
        var surface = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            overflow = Gtk.Overflow.HIDDEN,
            css_classes = { "desktop-rating-poster" }
        };
        surface.append (poster);
        var glow = new Gtk.Picture () {
            width_request = 144,
            height_request = 204,
            content_fit = Gtk.ContentFit.CONTAIN,
            overflow = Gtk.Overflow.HIDDEN,
            css_classes = { "desktop-rating-poster" },
            can_target = false
        };
        overlay.set_child (glow);
        overlay.add_overlay (surface);
        ambilight = new CardAmbilight (overlay, poster, glow);
        summary.append (overlay);
        summary.append (new Gtk.Label (release.name.main) {
            xalign = 0.5f,
            justify = Gtk.Justification.CENTER,
            wrap = true,
            css_classes = { "heading" }
        });
        if (release.year > 0) {
            summary.append (new Gtk.Label (release.year.to_string ()) {
                xalign = 0.5f,
                css_classes = { "dim-label" }
            });
        }
        content.append (summary);
        current_label = new Gtk.Label ("") {
            name = "desktop-rating-current",
            halign = Gtk.Align.CENTER,
            css_classes = { "desktop-rating-current" }
        };
        var attributes = new Pango.AttrList ();
        attributes.insert (new Pango.AttrSize (48 * Pango.SCALE));
        current_label.attributes = attributes;
        content.append (current_label);

        var grid = new Gtk.Grid () {
            column_spacing = 8,
            row_spacing = 8,
            halign = Gtk.Align.CENTER
        };
        for (int score = 1; score <= 10; score++) {
            var button = new Gtk.Button.with_label (score.to_string ()) {
                tooltip_text = _("Rate %d").printf (score),
                width_request = 48,
                height_request = 40,
                css_classes = { "desktop-rating-score" }
            };
            connect_score (this, button, score);
            score_buttons.add (button);
            grid.attach (button, (score - 1) % 5, (score - 1) / 5);
        }
        content.append (grid);
        remove_button = new Gtk.Button.with_label (_("Do not rate")) {
            css_classes = { "desktop-rating-remove" },
            halign = Gtk.Align.CENTER,
            width_request = 296,
            visible = initial_score != null
        };
        connect_remove (this, remove_button);
        content.append (remove_button);
        confirm = new Gtk.Button.with_label (_("Set rating")) {
            css_classes = { "suggested-action", "pill" },
            hexpand = true,
            height_request = 44
        };
        connect_confirm (this, confirm);
        content.append (confirm);
        return content;
    }

    private Gtk.Widget matches_column () {
        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 10) {
            width_request = 420,
            hexpand = true,
            margin_top = 28,
            margin_bottom = 24,
            margin_start = 24,
            margin_end = 24
        };
        content.append (new Gtk.Label (_("With the same rating")) {
            xalign = 0,
            css_classes = { "title-2" }
        });
        matches_subtitle = new Gtk.Label ("") {
            xalign = 0,
            css_classes = { "dim-label" }
        };
        content.append (matches_subtitle);
        matches = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
        matches_empty = new Gtk.Label (_("No other known titles with this rating")) {
            xalign = 0,
            wrap = true,
            margin_top = 18,
            css_classes = { "dim-label" }
        };
        var scroller = new Gtk.ScrolledWindow () {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vexpand = true,
            child = matches
        };
        content.append (scroller);
        return content;
    }

    private void render_selection () {
        current_label.label = selected_score.to_string ();
        add_score_style (current_label, selected_score);
        current_label.remove_css_class ("rating-number-glow-8");
        current_label.remove_css_class ("rating-number-glow-9");
        if (selected_score >= 8 && selected_score <= 9) {
            current_label.add_css_class ("rating-number-glow-%d".printf (selected_score));
        }
        for (int index = 0; index < score_buttons.length; index++) {
            var button = score_buttons.get (index);
            add_score_style (button, index + 1);
            if (index + 1 == selected_score) {
                button.add_css_class ("desktop-rating-score-selected");
            } else {
                button.remove_css_class ("desktop-rating-score-selected");
            }
        }
        ambilight.picture.remove_css_class ("rating-ambilight-8");
        ambilight.picture.remove_css_class ("rating-ambilight-9");
        ambilight.picture.remove_css_class ("rating-ambilight-10");
        if (selected_score >= 8) {
            ambilight.picture.add_css_class ("rating-ambilight-%d".printf (selected_score));
        }
        render_matches ();
    }

    private void render_matches () {
        match_rows.remove_all ();
        for (var child = matches.get_first_child (); child != null;
             child = matches.get_first_child ()) {
            matches.remove (child);
        }
        RatedRelease[] entries = history == null
            ? new RatedRelease[0]
            : history.matching (selected_score, release.id);
        matches.append (matches_empty);
        foreach (var entry in entries) {
            var row = match_row (entry);
            match_rows.insert (entry.release.id, row);
            matches.append (row);
        }
        update_match_count ();
    }

    private void update_match_count () {
        int count = (int) match_rows.size ();
        matches_subtitle.label = "%s %d · %s".printf (_("Your rating"), selected_score,
            GLib.ngettext ("%d known title", "%d known titles", count).printf (count));
        matches_empty.visible = count == 0;
    }

    private void on_history_changed (int id, int previous, int current) {
        if (disposed || id == release.id) {
            return;
        }
        if (id == 0) {
            render_matches ();
            return;
        }
        if (previous != selected_score && current != selected_score) {
            return;
        }
        // Keep unaffected rows (and their poster downloads) alive while the
        // background sweep fills in results for the selected score.
        var old = match_rows.lookup (id);
        if (old != null) {
            matches.remove (old);
            match_rows.remove (id);
        }
        var entry = history.matching_title (id, selected_score);
        if (entry != null) {
            var row = match_row (entry);
            match_rows.insert (id, row);
            matches.prepend (row);
        }
        update_match_count ();
    }

    private Gtk.Widget match_row (RatedRelease entry) {
        var row_release = entry.release;
        var content = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
        var picture = new Gtk.Picture () {
            width_request = 68,
            height_request = 96,
            content_fit = Gtk.ContentFit.COVER,
            overflow = Gtk.Overflow.HIDDEN,
            css_classes = { "desktop-rating-match-poster" }
        };
        content.append (picture);
        var labels = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            valign = Gtk.Align.CENTER,
            hexpand = true
        };
        labels.append (new Gtk.Label (row_release.name.main) {
            xalign = 0,
            wrap = true,
            css_classes = { "heading" }
        });
        string[] metadata = {};
        if (row_release.year > 0) {
            metadata += row_release.year.to_string ();
        }
        if (row_release.type.length > 0) {
            metadata += row_release.type;
        }
        labels.append (new Gtk.Label (string.joinv (" · ", metadata)) {
            xalign = 0,
            css_classes = { "dim-label", "caption" }
        });
        var score = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 5);
        score.append (new Gtk.Image.from_icon_name ("net.armatik.Kitsune.starred-symbolic"));
        score.append (new Gtk.Label (entry.score.to_string ()) { xalign = 0 });
        add_score_style (score, entry.score);
        labels.append (score);
        content.append (labels);
        var button = new Gtk.Button () {
            name = "matching-release-%d".printf (row_release.id),
            child = content,
            css_classes = { "desktop-rating-match" }
        };
        connect_match (this, button, row_release);
        load_poster (image_loader, row_release, picture, poster_cancellable);
        return button;
    }

    private static void load_poster (ImageLoader loader, Release release, Object target, Cancellable cancel) {
        string? url = release.poster != null && release.poster.length > 0
            ? release.poster
            : release.poster_preview;
        if (url == null || url.length == 0) {
            return;
        }
        // An instance async method would retain the whole editor across
        // yield, preventing dispose() from cancelling the download.
        var weak_target = WeakRef (target);
        loader.load_with.begin (url, cancel, (source, result) => {
            var texture = loader.load_with.end (result);
            if (texture == null || cancel.is_cancelled ()) {
                return;
            }
            var destination = weak_target.get ();
            if (destination is CardAmbilight) {
                ((CardAmbilight) destination).set_paintable (texture);
            } else if (destination is Gtk.Picture) {
                ((Gtk.Picture) destination).paintable = texture;
            }
        });
    }

    private static void add_score_style (Gtk.Widget widget, int score) {
        widget.remove_css_class ("own-rating-low");
        widget.remove_css_class ("own-rating-neutral");
        widget.remove_css_class ("own-rating-high");
        widget.remove_css_class ("own-rating-perfect");
        widget.add_css_class (score <= 4 ? "own-rating-low"
            : score <= 6 ? "own-rating-neutral"
            : score <= 9 ? "own-rating-high"
            : "own-rating-perfect");
    }

    private void select_preview (int score) {
        previewing = true;
        selected_score = score.clamp (1, 10);
        render_selection ();
    }

    internal void set_confirmed_score (int? score) {
        remove_button.visible = score != null;
        if (!previewing && selected_score != (score ?? 5)) {
            selected_score = score ?? 5;
            render_selection ();
        }
    }

    private static void connect_score (DesktopRatingEditor editor, Gtk.Button button, int score) {
        var weak_editor = GLib.WeakRef (editor);
        button.clicked.connect (() => {
            var target = weak_editor.get () as DesktopRatingEditor;
            if (target != null && !target.disposed) {
                target.select_preview (score);
            }
        });
    }

    public void set_server_actions_available (bool available) {
        remove_button.sensitive = available;
        confirm.sensitive = available;
    }

    private static void connect_confirm (DesktopRatingEditor editor, Gtk.Button button) {
        var weak_editor = GLib.WeakRef (editor);
        button.clicked.connect (() => {
            var target = weak_editor.get () as DesktopRatingEditor;
            if (target != null && !target.disposed) {
                target.score_confirmed (target.selected_score);
            }
        });
    }

    private static void connect_remove (DesktopRatingEditor editor, Gtk.Button button) {
        var weak_editor = GLib.WeakRef (editor);
        button.clicked.connect (() => {
            var target = weak_editor.get () as DesktopRatingEditor;
            if (target != null && !target.disposed) {
                target.remove_requested ();
            }
        });
    }

    private static void connect_match (DesktopRatingEditor editor, Gtk.Button button, Release release) {
        var weak_editor = GLib.WeakRef (editor);
        button.clicked.connect (() => {
            var target = weak_editor.get () as DesktopRatingEditor;
            if (target != null && !target.disposed) {
                target.release_activated (release);
            }
        });
    }

    private void install_input () {
        var keys = new Gtk.EventControllerKey () {
            propagation_phase = Gtk.PropagationPhase.CAPTURE
        };
        keys.key_pressed.connect ((keyval, keycode, state) => {
            if (keyval == 0xff51 || keyval == 0xff52) {
                select_preview (selected_score - (keyval == 0xff51 ? 1 : 5));
                return true;
            }
            if (keyval == 0xff53 || keyval == 0xff54) {
                select_preview (selected_score + (keyval == 0xff53 ? 1 : 5));
                return true;
            }
            return false;
        });
        add_controller (keys);
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        if (history_handler != 0) {
            SignalHandler.disconnect (history, history_handler);
            history_handler = 0;
        }
        poster_cancellable.cancel ();
        base.dispose ();
    }
}
