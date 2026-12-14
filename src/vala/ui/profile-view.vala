// SPDX-License-Identifier: GPL-3.0-or-later

// valac 0.56 does not generate [GtkTemplateCallback] bindings, so the shared
// template's handlers are registered on the widget class manually before the
// first instance is initialized (same seam as AuthDialog).
[CCode (cname = "gtk_widget_class_bind_template_callback_full", cheader_filename = "gtk/gtk.h")]
private extern void profile_bind_template_callback (
    [CCode (type = "GtkWidgetClass*")] GLib.TypeClass widget_class,
    string callback_name, GLib.Callback callback_symbol);

[GtkTemplate (ui = "/net/armatik/Kitsune/profile_view.ui")]
public class Kitsune.ProfileView : Gtk.Box {
    // Static port of the Python _PROFILE_CSS card/collection/total chrome.
    // The CDN hero/parallax is intentionally not ported: the native preview
    // never contacts the CDN from the profile.
    private const string PROFILE_CSS = """
        .profile-card { background: @window_bg_color; border-radius: 16px; border: 1px solid alpha(currentColor, 0.1); box-shadow: 0 2px 12px alpha(black, 0.1); }
        .profile-card.profile-card-narrow { background: none; border: none; box-shadow: none; border-radius: 0; }
        .collection-card { border-radius: 14px; padding: 14px 8px; border: 1px solid alpha(currentColor, 0.06); transition: border-color 200ms, box-shadow 200ms; }
        .collection-card:hover { border-color: alpha(currentColor, 0.15); box-shadow: 0 2px 8px alpha(black, 0.1); }
        .collection-card:active { box-shadow: none; opacity: 0.85; }
        .total-card { border-radius: 14px; padding: 20px 16px; background: alpha(@accent_bg_color, 0.08); border: 1px solid alpha(@accent_bg_color, 0.10); }
        .profile-card flowbox > flowboxchild { padding: 0; background: none; }
        .profile-card flowbox > flowboxchild:hover { background: none; }
        .profile-card flowbox > flowboxchild:active { background: none; }
        .profile-card flowboxchild button.flat { padding: 0; min-width: 0; min-height: 0; background: none; box-shadow: none; }
        .profile-card flowboxchild button.flat:hover { background: none; }
        .profile-card flowboxchild button.flat:active { background: none; }
        button.profile-settings-pill { min-width: 56px; min-height: 40px; padding: 8px 14px; }
        button.profile-settings-pill > image { -gtk-icon-size: 20px; }
    """;
    private static bool css_registered = false;
    private static bool template_callbacks_bound = false;

    [GtkChild] private unowned Adw.Clamp clamp;
    [GtkChild] private unowned Gtk.Box card_box;
    [GtkChild] private unowned Gtk.Overlay profile_overlay;
    [GtkChild] private unowned Gtk.Box content_box;
    [GtkChild] private unowned Gtk.Box hero_box;
    [GtkChild] private unowned Adw.Avatar avatar;
    [GtkChild] private unowned Gtk.Label nickname_label;
    [GtkChild] private unowned Gtk.Label email_label;
    [GtkChild] private unowned Gtk.Label member_since_label;
    [GtkChild] private unowned Gtk.Label sync_time_label;
    [GtkChild] private unowned Gtk.Button sync_button;
    [GtkChild] private unowned Gtk.Box pending_row;
    [GtkChild] private unowned Gtk.Label pending_label;
    [GtkChild] private unowned Gtk.Box error_row;
    [GtkChild] private unowned Gtk.Label error_text_label;
    [GtkChild] private unowned Gtk.Button retry_button;
    [GtkChild] private unowned Gtk.FlowBox collections_flow;
    [GtkChild] private unowned Gtk.Box totals_box;
    [GtkChild] private unowned Gtk.Button logout_button;

    public signal void navigate_tag (Tag tag);
    public signal void logged_out ();

    private SessionManager session;
    private SyncEngine sync;
    private Library library;
    private ImageLoader image_loader;
    private uint avatar_generation = 0;
    private GLib.Cancellable? avatar_cancellable = null;
    private HashTable<string, Gtk.Label> count_labels;
    private Gtk.Label total_label;
    private Gtk.Label episodes_label;
    private bool narrow = false;
    private ulong queue_handler = 0;
    private ulong complete_handler = 0;
    private ulong logout_handler = 0;

    public ProfileView (SessionManager session, SyncEngine sync, Library library, ImageLoader image_loader) {
        if (!template_callbacks_bound) {
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_sync_clicked", (GLib.Callback) on_sync_clicked_cb);
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_retry_clicked", (GLib.Callback) on_retry_clicked_cb);
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_settings_site_clicked", (GLib.Callback) on_settings_site_clicked_cb);
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_clear_data_clicked", (GLib.Callback) on_clear_data_clicked_cb);
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_logout_clicked", (GLib.Callback) on_logout_clicked_cb);
            template_callbacks_bound = true;
        }
        Object ();
        this.session = session;
        this.sync = sync;
        this.library = library;
        this.image_loader = image_loader;

        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (PROFILE_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }

        card_box.overflow = Gtk.Overflow.HIDDEN;
        // Content overlay determines card sizing (not the hidden hero).
        profile_overlay.set_measure_overlay (content_box, true);
        hero_box.visible = false;

        count_labels = new HashTable<string, Gtk.Label> (str_hash, str_equal);
        setup_collection_cards ();
        setup_total_cards ();

        queue_handler = sync.queue_changed.connect ((size) => { refresh_indicator (); });
        complete_handler = sync.sync_complete.connect ((success) => { on_sync_complete (success); });
        logout_handler = session.logged_out.connect (() => {
            update_profile (null);
            logged_out ();
        });
        refresh_counts ();
        refresh_indicator ();
    }

    public override void dispose () {
        avatar_generation++;
        if (avatar_cancellable != null) {
            avatar_cancellable.cancel ();
            avatar_cancellable = null;
        }
        if (queue_handler != 0) {
            GLib.SignalHandler.disconnect (sync, queue_handler);
            queue_handler = 0;
        }
        if (complete_handler != 0) {
            GLib.SignalHandler.disconnect (sync, complete_handler);
            complete_handler = 0;
        }
        if (logout_handler != 0) {
            GLib.SignalHandler.disconnect (session, logout_handler);
            logout_handler = 0;
        }
        base.dispose ();
    }

    private Tag[] builtin_tags () {
        Tag[] builtins = {};
        var snapshot = library.tags_snapshot ();
        if (snapshot != null) {
            foreach (var tag in snapshot.get_tags ()) {
                if (tag.builtin) {
                    builtins += tag;
                }
            }
        }
        // Insertion sort by order (six elements).
        for (int i = 1; i < builtins.length; i++) {
            var current = builtins[i];
            int j = i - 1;
            while (j >= 0 && builtins[j].order > current.order) {
                builtins[j + 1] = builtins[j];
                j--;
            }
            builtins[j + 1] = current;
        }
        return builtins;
    }

    private void setup_collection_cards () {
        foreach (var tag in builtin_tags ()) {
            string color = TagStyle.resolved_color (tag) ?? "#6e7781";
            var card_box_inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                css_classes = { "collection-card" }
            };
            var css = new Gtk.CssProvider ();
            css.load_from_string (
                ".collection-card { background: linear-gradient(135deg, alpha(%s, 0.10), alpha(%s, 0.03)); border-color: alpha(%s, 0.12); } .collection-card > .collection-icon { color: %s; }"
                    .printf (color, color, color, color));
            card_box_inner.get_style_context ().add_provider (css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);

            Gtk.Widget icon;
            if (tag.icon_type == "emoji") {
                var emoji = new Gtk.Label ("");
                emoji.set_markup ("<span size=\"x-large\">%s</span>".printf (tag.icon_value));
                icon = emoji;
            } else {
                icon = new Gtk.Image.from_icon_name (tag.icon_value) { pixel_size = 28 };
            }
            icon.add_css_class ("collection-icon");
            card_box_inner.append (icon);

            var count_label = new Gtk.Label ("");
            card_box_inner.append (count_label);
            count_labels[tag.id] = count_label;

            card_box_inner.append (new Gtk.Label (TagStyle.display_name (tag)) {
                css_classes = { "caption", "dim-label" },
                wrap = true,
                max_width_chars = 10,
                justify = Gtk.Justification.CENTER
            });

            var button = new Gtk.Button () { css_classes = { "flat" } };
            button.child = card_box_inner;
            Tag captured = tag;
            button.clicked.connect (() => { navigate_tag (captured); });
            collections_flow.append (button);
        }
    }

    private void setup_total_cards () {
        var total_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            css_classes = { "total-card" }
        };
        total_label = new Gtk.Label ("");
        total_box.append (total_label);
        total_box.append (new Gtk.Label (_("Total titles")) {
            css_classes = { "caption", "dim-label" },
            wrap = true, max_width_chars = 12, justify = Gtk.Justification.CENTER
        });
        totals_box.append (total_box);

        var episodes_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            css_classes = { "total-card" }
        };
        episodes_label = new Gtk.Label ("");
        episodes_box.append (episodes_label);
        episodes_box.append (new Gtk.Label (_("Episodes watched")) {
            css_classes = { "caption", "dim-label" },
            wrap = true, max_width_chars = 12, justify = Gtk.Justification.CENTER
        });
        totals_box.append (episodes_box);
    }

    public void update_profile (User? user) {
        uint generation = ++avatar_generation;
        if (avatar_cancellable != null) {
            avatar_cancellable.cancel ();
        }
        avatar_cancellable = null;
        avatar.custom_image = null;
        if (user == null) {
            nickname_label.label = "";
            email_label.label = "";
            member_since_label.label = "";
            avatar.set_text ("");
            return;
        }
        nickname_label.label = user.nickname;
        avatar.set_text (user.nickname);
        if (user.avatar != null && user.avatar.length > 0) {
            var cancellable = new GLib.Cancellable ();
            avatar_cancellable = cancellable;
            var self_ref = GLib.WeakRef (this);
            image_loader.load_with.begin (user.avatar, cancellable, (source, result) => {
                var texture = image_loader.load_with.end (result);
                var target = self_ref.get () as ProfileView;
                if (texture != null && target != null && generation == target.avatar_generation &&
                    !cancellable.is_cancelled ()) {
                    target.avatar.custom_image = texture;
                }
            });
        }
        email_label.label = user.email;
        member_since_label.label = "";
        if (user.created_at.length > 0) {
            var parsed = new GLib.DateTime.from_iso8601 (
                user.created_at.replace ("Z", "+00:00"), null);
            if (parsed != null) {
                member_since_label.label = _("Member since %s").printf (parsed.format ("%B %Y"));
            }
        }
    }

    public void refresh_counts () {
        var snapshot = library.tags_snapshot ();
        int total = 0;
        if (snapshot != null) {
            foreach (var tag in builtin_tags ()) {
                int count = snapshot.release_ids_for_tag (tag.id).length;
                total += count;
                var label = count_labels[tag.id];
                if (label != null) {
                    string color = TagStyle.resolved_color (tag) ?? "#6e7781";
                    label.set_markup (
                        "<span size=\"x-large\" weight=\"bold\" color=\"%s\">%d</span>"
                            .printf (color, count));
                }
            }
        }
        total_label.set_markup ("<span size=\"x-large\" weight=\"bold\">%d</span>".printf (total));
        episodes_label.set_markup ("<span size=\"x-large\" weight=\"bold\">%d</span>"
            .printf (library.positions.get_completed_count ()));
    }

    public void set_narrow (bool narrow) {
        if (this.narrow == narrow) {
            return;
        }
        this.narrow = narrow;
        if (narrow) {
            card_box.add_css_class ("profile-card-narrow");
            clamp.margin_start = 0;
            clamp.margin_end = 0;
            clamp.margin_top = 0;
            // Reserve space for the bottom bar so the actions row can scroll
            // fully into view.
            clamp.margin_bottom = 72;
            clamp.maximum_size = int.MAX;
        } else {
            card_box.remove_css_class ("profile-card-narrow");
            clamp.margin_start = 16;
            clamp.margin_end = 16;
            clamp.margin_top = 20;
            clamp.margin_bottom = 20;
            clamp.maximum_size = 520;
        }
    }

    public void set_sync_time (string time_str) {
        sync_time_label.label = time_str.length > 0 ? _("Synced at %s").printf (time_str) : "";
    }

    public static string pending_count_text (int count) {
        return GLib.ngettext ("{n} operation waiting to sync",
            "{n} operations waiting to sync", (ulong) count).replace ("{n}", count.to_string ());
    }

    private void refresh_indicator () {
        int size = sync.queue_size;
        bool has_errors = sync.queue_has_errors;
        pending_row.visible = size > 0;
        if (size > 0) {
            pending_label.label = pending_count_text (size);
        }
        error_row.visible = has_errors;
        if (has_errors) {
            string error = sync.last_queue_error ?? _("Unknown error");
            error_text_label.label = error.length > 80 ? error.substring (0, 80) : error;
        }
        retry_button.visible = has_errors;
    }

    private void on_sync_complete (bool success) {
        if (success) {
            set_sync_time (new GLib.DateTime.now_local ().format ("%H:%M"));
            refresh_counts ();
        }
        refresh_indicator ();
    }

    private static void on_sync_clicked_cb (Gtk.Button button, ProfileView self) {
        self.do_sync ();
    }

    private void do_sync () {
        sync_button.sensitive = false;
        sync_button.child = new Adw.Spinner ();
        sync.sync_now.begin ((obj, res) => {
            bool ok = sync.sync_now.end (res);
            // Restore via set_icon_name: after a custom child, set_child(null)
            // would leave the button empty (GTK does not revive the icon).
            sync_button.set_icon_name ("net.armatik.Kitsune.update-symbolic");
            sync_button.sensitive = true;
            if (ok) {
                set_sync_time (new GLib.DateTime.now_local ().format ("%H:%M"));
            } else {
                var root = get_root () as Kitsune.Window;
                if (root != null) {
                    root.add_toast (new Adw.Toast (_("Sync failed")));
                }
            }
            refresh_counts ();
            // sync_now (MERGE) may have persisted merge intent; replay it
            // once from the initiation site. Never kick from sync_complete:
            // an idle drain (backoff-only queue) also reports success and
            // would feed back into an unbounded drain chain.
            if (sync.queue_size > 0) {
                sync.drain_ready.begin ((drain_obj, drain_res) => {
                    sync.drain_ready.end (drain_res);
                });
            }
        });
    }

    private static void on_retry_clicked_cb (Gtk.Button button, ProfileView self) {
        self.sync.force_drain ();
    }

    private static void on_settings_site_clicked_cb (Gtk.Button button, ProfileView self) {
        var launcher = new Gtk.UriLauncher ("https://anilibria.top/app/settings/");
        launcher.launch (self.get_root () as Gtk.Window, null, null);
    }

    private static void on_clear_data_clicked_cb (Gtk.Button button, ProfileView self) {
        self.confirm_clear_data ();
    }

    private void confirm_clear_data () {
        ConfirmationDialog.confirm (get_root () as Gtk.Window,
            _("Clear Local Data?"),
            _("Watch progress and list memberships (favorites, collections) will be removed from this device. Custom tags, image cache and your account are kept. Synced data will be downloaded again."), () => {
                sync.reset_local_data.begin ((obj, res) => {
                    sync.reset_local_data.end (res);
                });
            });
    }

    private static void on_logout_clicked_cb (Gtk.Button button, ProfileView self) {
        self.confirm_logout ();
    }

    private void confirm_logout () {
        ConfirmationDialog.confirm (get_root () as Gtk.Window,
            _("Log Out?"),
            _("Your watch progress, favorites and collections will be removed from this device. Anything not yet synced to the server will be lost."), () => {
                session.logout.begin ();
            });
    }
}