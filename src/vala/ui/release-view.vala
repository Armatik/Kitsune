// SPDX-License-Identifier: GPL-3.0-or-later

[GtkTemplate (ui = "/net/armatik/Kitsune/release_view.ui")]
public class Kitsune.ReleaseView : Adw.NavigationPage {
    private const string[] TAB_NAMES = { "episodes", "related", "team", "torrents" };

    [GtkChild] private unowned Adw.ToolbarView toolbar;
    [GtkChild] private unowned Adw.HeaderBar header_bar;
    [GtkChild] private unowned Gtk.ScrolledWindow scrolled;
    [GtkChild] private unowned Gtk.Overlay hero;
    [GtkChild] private unowned Gtk.Picture poster;
    [GtkChild] private unowned Gtk.Box info_box;
    [GtkChild] private unowned Gtk.Label description_label;
    [GtkChild] private unowned Gtk.Overlay bg_wrapper;
    [GtkChild] private unowned Gtk.Picture bg_poster;
    [GtkChild] private unowned Adw.Spinner loading_spinner;
    [GtkChild] private unowned Gtk.ScrolledWindow tabs_scroll;
    [GtkChild] private unowned Gtk.Box tabs_header;
    [GtkChild] private unowned Gtk.Stack tabs_stack;
    [GtkChild] private unowned Gtk.Box episodes_page;
    [GtkChild] private unowned Gtk.Box episodes_toolbar;
    [GtkChild] private unowned Adw.Spinner episodes_spinner;
    [GtkChild] private unowned Gtk.Label episodes_empty;
    [GtkChild] private unowned Gtk.ListBox episodes_list;
    [GtkChild] private unowned Gtk.Box related_page;
    [GtkChild] private unowned Adw.Spinner related_spinner;
    [GtkChild] private unowned Gtk.Label related_empty;
    [GtkChild] private unowned Gtk.Box related_header;
    [GtkChild] private unowned Gtk.ListBox related_list;
    [GtkChild] private unowned Gtk.Box team_page;
    [GtkChild] private unowned Gtk.Label team_empty;
    [GtkChild] private unowned Gtk.ListBox team_list;
    [GtkChild] private unowned Gtk.Box torrents_page;
    [GtkChild] private unowned Gtk.Label torrents_empty;
    [GtkChild] private unowned Gtk.ListBox torrents_list;
    [GtkChild] private unowned Adw.SplitButton tag_split_btn;

    public signal void related_activated (Release release);
    public signal void home_requested ();

    public Release release { get; construct set; }
    public ApiClient client { get; construct; }
    public ImageLoader image_loader { get; construct; }
    private Adw.ToggleGroup tabs_toggle;
    private string[] visible_tabs = {};
    private Adw.Spinner header_spinner;
    private Gtk.Image header_check;
    private Gtk.Box header_status;
    private Gtk.Image? header_error = null;
    private Gtk.Button? header_retry = null;
    private Gtk.Box? episodes_error_widget = null;
    private GLib.Cancellable? request_cancellable = null;
    private bool deferred_done = false;
    private bool narrow_mode = false;
    private uint refresh_generation = 0;
    private uint poster_generation = 0;
    private uint refresh_timer = 0;
    private bool disposed = false;

    public ReleaseView (Release release, ApiClient client, ImageLoader image_loader) {
        Object (title: release.name.main, release: release, client: client, image_loader: image_loader);
    }

    construct {
        tag_split_btn.visible = false;
        episodes_toolbar.visible = false;
        setup_tabs ();
        populate_release ();
        setup_header_status ();
        episodes_spinner.visible = true;
        scrolled.get_vadjustment ().value_changed.connect (() => update_toolbar ());
        realize.connect (on_realize);
        shown.connect (on_shown);
        if (release.poster != null && release.poster.length > 0) {
            load_poster.begin (release.poster);
        }
    }

    public override void dispose () {
        disposed = true;
        poster_generation++;
        cancel_requests ();
        if (refresh_timer != 0) {
            GLib.Source.remove (refresh_timer);
            refresh_timer = 0;
        }
        base.dispose ();
    }

    private void setup_header_status () {
        header_spinner = new Adw.Spinner ();
        header_check = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.object-select-symbolic") {
            opacity = 0
        };
        header_check.add_css_class ("success");
        header_status = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        header_status.append (header_spinner);
        header_bar.pack_end (header_status);
    }

    private void on_shown () {
        if (deferred_done) {
            return;
        }
        deferred_done = true;
        loading_spinner.visible = false;
        tabs_scroll.visible = true;
        tabs_stack.visible = true;
        if (release.episodes.length == 0) {
            episodes_spinner.visible = true;
        }
        refresh ();
        load_related ();
    }

    private void cancel_requests () {
        refresh_generation++;
        if (request_cancellable != null) {
            request_cancellable.cancel ();
            request_cancellable = null;
        }
    }

    public void retry () {
        refresh ();
        load_related ();
    }

    public void refresh () {
        cancel_requests ();
        uint generation = refresh_generation;
        var cancellable = new GLib.Cancellable ();
        request_cancellable = cancellable;
        clear_refresh_error ();
        if (release.episodes.length == 0) {
            episodes_spinner.visible = true;
        } else {
            header_spinner.visible = true;
        }
        client.get_release.begin (release.alias.length > 0 ? release.alias : release.id.to_string (), cancellable,
            (source, result) => {
                if (generation != refresh_generation) {
                    return;
                }
                try {
                    release = client.get_release.end (result);
                    title = release.name.main;
                    populate_release ();
                    load_poster_if_needed ();
                    show_refresh_done ();
                } catch (ApiError error) {
                    if (error.code != ApiError.CANCELLED) {
                        show_refresh_error ();
                    }
                }
            });
    }

    private void load_related () {
        related_spinner.visible = true;
        uint generation = refresh_generation;
        var cancellable = request_cancellable;
        client.get_franchise_for_release.begin (release.id, cancellable, (source, result) => {
            related_spinner.visible = false;
            if (generation != refresh_generation) {
                return;
            }
            try {
                var franchise = client.get_franchise_for_release.end (result);
                if (franchise == null) {
                    remove_tab ("related");
                    return;
                }
                populate_related (franchise);
                add_tab ("related");
            } catch (ApiError error) {
            }
        });
    }

    private void populate_release () {
        clear_box (info_box);
        populate_info ();
        description_label.label = release.description ?? "";
        description_label.visible = release.description != null && release.description.length > 0;
        populate_episodes ();
        populate_team ();
        populate_torrents ();
        sync_static_tabs ();
        tabs_stack.queue_resize ();
    }

    private void populate_info () {
        info_box.append (new Gtk.Label (release.name.main) {
            wrap = true,
            xalign = 0,
            use_markup = false,
            css_classes = { "title-1" }
        });
        if (release.name.english != null && release.name.english.length > 0) {
            info_box.append (new Gtk.Label (release.name.english) {
                wrap = true,
                xalign = 0,
                use_markup = false,
                css_classes = { "dim-label" }
            });
        }
        if (release.genres.length > 0) {
            var genres = new Adw.WrapBox () {
                line_spacing = 6,
                child_spacing = 6,
                margin_top = 8
            };
            foreach (var genre in release.genres) {
                genres.append (new Gtk.Button.with_label (genre.name) {
                    css_classes = { "pill", "release-chip" }
                });
            }
            info_box.append (genres);
        }
        var meta_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            margin_top = 12
        };
        if (release.type.length > 0) {
            meta_box.append (meta_row ("Type", release.type));
        }
        if (release.year > 0) {
            meta_box.append (meta_row ("Year", release.year.to_string ()));
        }
        if (release.season != null && release.season.length > 0) {
            meta_box.append (meta_row ("Season", release.season));
        }
        if (release.age_rating.length > 0) {
            meta_box.append (meta_row ("Age rating", format_age_rating (release.age_rating)));
        }
        if (release.episodes_total != null) {
            meta_box.append (meta_row ("Episodes", release.episodes_total.to_string ()));
        }
        meta_box.append (meta_row ("Status", release.is_ongoing ? "Ongoing" : "Completed"));
        if (release.is_ongoing && release.publish_day.length > 0) {
            meta_box.append (meta_row ("Release day", release.publish_day));
        }
        info_box.append (meta_box);
    }

    private static Gtk.Box meta_row (string label, string value) {
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        row.append (new Gtk.Label (label + ":") {
            xalign = 0,
            css_classes = { "dim-label" }
        });
        row.append (new Gtk.Label (value) {
            xalign = 0,
            wrap = true,
            hexpand = true
        });
        return row;
    }

    private static string format_age_rating (string rating) {
        switch (rating) {
            case "R0_PLUS": return "0+";
            case "R6_PLUS": return "6+";
            case "R12_PLUS": return "12+";
            case "R16_PLUS": return "16+";
            case "R18_PLUS": return "18+";
            default: return rating;
        }
    }

    private void populate_episodes () {
        clear_list (episodes_list);
        bool empty = release.episodes.length == 0;
        episodes_empty.visible = empty;
        episodes_list.visible = !empty;
        foreach (var episode in release.episodes) {
            string ordinal = episode.ordinal == (int) episode.ordinal
                ? ((int) episode.ordinal).to_string ()
                : episode.ordinal.to_string ();
            string title = episode.name != null && episode.name.length > 0
                ? "%s. %s".printf (ordinal, episode.name)
                : "Episode %s".printf (ordinal);
            string subtitle = "";
            if (episode.duration != null) {
                subtitle = "%d min".printf (episode.duration / 60);
            }
            episodes_list.append (new Adw.ActionRow () {
                title = title,
                subtitle = subtitle,
                use_markup = false
            });
        }
    }

    private void populate_team () {
        clear_list (team_list);
        team_empty.visible = release.members.length == 0;
        team_list.visible = release.members.length > 0;
        foreach (var member in release.members) {
            var row = new Adw.ActionRow () {
                title = member.nickname,
                subtitle = member.role,
                use_markup = false
            };
            var avatar = new Adw.Avatar (40, member.nickname, false);
            row.add_prefix (avatar);
            team_list.append (row);
            if (member.avatar != null && member.avatar.length > 0) {
                image_loader.load.begin (member.avatar, (source, result) => {
                    var texture = image_loader.load.end (result);
                    if (texture != null) {
                        avatar.custom_image = texture;
                    }
                });
            }
        }
    }

    private void populate_torrents () {
        clear_list (torrents_list);
        torrents_empty.visible = release.torrents.length == 0;
        torrents_list.visible = release.torrents.length > 0;
        foreach (var torrent in release.torrents) {
            string[] title_parts = {};
            if (torrent.episode_range.length > 0) {
                title_parts += "Episodes: %s".printf (torrent.episode_range);
            }
            if (torrent.codec.length > 0) {
                title_parts += torrent.codec;
            }
            string[] subtitle_parts = { format_size (torrent.size) };
            if (torrent.quality.length > 0) {
                subtitle_parts += torrent.quality;
            }
            if (torrent.seeders > 0) {
                subtitle_parts += "↑%d".printf (torrent.seeders);
            }
            if (torrent.leechers > 0) {
                subtitle_parts += "↓%d".printf (torrent.leechers);
            }
            if (torrent.completed_times > 0) {
                subtitle_parts += "✓%d".printf (torrent.completed_times);
            }
            if (torrent.is_hardsub) {
                subtitle_parts += "Hardsub";
            }
            torrents_list.append (new Adw.ActionRow () {
                title = title_parts.length > 0 ? string.joinv ("  ", title_parts) : torrent.label,
                subtitle = string.joinv (" • ", subtitle_parts),
                use_markup = false
            });
        }
    }

    private void populate_related (Franchise franchise) {
        clear_box (related_header);
        clear_list (related_list);
        related_header.visible = true;
        related_header.append (new Gtk.Label (franchise.name) {
            xalign = 0,
            wrap = true,
            margin_start = 16,
            margin_end = 16,
            margin_top = 12,
            css_classes = { "title-4" }
        });
        if (franchise.name_english != null && franchise.name_english.length > 0) {
            related_header.append (new Gtk.Label (franchise.name_english) {
                xalign = 0,
                wrap = true,
                margin_start = 16,
                margin_end = 16,
                css_classes = { "dim-label" }
            });
        }
        string[] meta = {};
        if (franchise.first_year != null && franchise.last_year != null) {
            meta += "%d — %d".printf (franchise.first_year, franchise.last_year);
        } else if (franchise.first_year != null) {
            meta += franchise.first_year.to_string ();
        }
        if (franchise.total_releases != null) {
            meta += franchise.total_releases > 1
                ? "%d seasons".printf (franchise.total_releases)
                : "1 season";
        }
        if (franchise.total_episodes != null) {
            meta += "%d episodes".printf (franchise.total_episodes);
        }
        if (franchise.total_duration != null) {
            meta += franchise.total_duration;
        }
        if (meta.length > 0) {
            related_header.append (new Gtk.Label (string.joinv (" • ", meta)) {
                xalign = 0,
                wrap = true,
                margin_start = 16,
                margin_end = 16,
                margin_bottom = 12,
                css_classes = { "dim-label", "caption" }
            });
        }

        related_empty.visible = false;
        related_list.visible = true;
        for (int index = 0; index < franchise.releases.length; index++) {
            var related = franchise.releases[index];
            bool current = related.id == release.id;
            var row = new Adw.ActionRow () {
                title = related.name.main,
                subtitle = related_subtitle (related),
                activatable = !current,
                use_markup = false,
                css_classes = { "heading" }
            };
            var number = new Gtk.Label ("#%d".printf (index + 1)) {
                valign = Gtk.Align.CENTER,
                css_classes = { "title-2", current ? "accent" : "dim-label" }
            };
            row.add_suffix (number);
            var picture = new Gtk.Picture () {
                width_request = 90,
                height_request = 126,
                content_fit = Gtk.ContentFit.COVER
            };
            var overlay = new Gtk.Overlay () {
                width_request = 90,
                height_request = 126,
                overflow = Gtk.Overflow.HIDDEN,
                child = picture,
                css_classes = { "card" }
            };
            row.add_prefix (new Adw.Clamp () {
                maximum_size = 90,
                valign = Gtk.Align.CENTER,
                margin_top = 8,
                margin_bottom = 8,
                child = overlay
            });
            related_list.append (row);
            if (!current) {
                row.activated.connect (() => related_activated (related));
            }
            if (related.poster != null && related.poster.length > 0) {
                image_loader.load.begin (related.poster, (source, result) => {
                    var texture = image_loader.load.end (result);
                    if (texture != null) {
                        picture.paintable = texture;
                    }
                });
            }
        }
    }

    private static string related_subtitle (Release related) {
        string[] parts = {};
        if (related.year > 0) {
            parts += related.year.to_string ();
        }
        if (related.season != null && related.season.length > 0) {
            parts += related.season;
        }
        if (related.type.length > 0) {
            parts += related.type;
        }
        if (related.episodes_total != null) {
            parts += "%d episodes".printf (related.episodes_total);
        }
        return string.joinv (" • ", parts);
    }

    private async void load_poster (string url) {
        uint generation = ++poster_generation;
        var texture = yield image_loader.load (url);
        if (disposed || generation != poster_generation || release.poster != url) {
            return;
        }
        if (texture != null) {
            poster.paintable = texture;
            bg_poster.paintable = texture;
            bg_wrapper.opacity = 0.15;
            bg_wrapper.queue_draw ();
        }
    }

    private void load_poster_if_needed () {
        poster_generation++;
        poster.paintable = null;
        bg_poster.paintable = null;
        bg_wrapper.opacity = 0;
        if (release.poster != null && release.poster.length > 0) {
            load_poster.begin (release.poster);
        }
    }

    private void show_refresh_error () {
        episodes_spinner.visible = false;
        header_spinner.visible = false;
        header_check.opacity = 0;
        if (header_error == null) {
            header_error = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.cross-large-symbolic");
            header_error.add_css_class ("error");
            header_status.append (header_error);
        }
        if (release.episodes.length > 0) {
            header_retry = new Gtk.Button.with_label ("Retry") {
                valign = Gtk.Align.CENTER,
                css_classes = { "flat" }
            };
            header_retry.clicked.connect (() => retry ());
            header_status.append (header_retry);
        }
        if (release.episodes.length == 0) {
            clear_episodes_error ();
            episodes_error_widget = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.CENTER
            };
            var image = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.cross-large-symbolic") {
                pixel_size = 32
            };
            image.add_css_class ("error");
            episodes_error_widget.append (image);
            episodes_error_widget.append (new Gtk.Label ("Failed to load") {
                css_classes = { "dim-label" }
            });
            var button = new Gtk.Button.with_label ("Retry") {
                halign = Gtk.Align.CENTER,
                css_classes = { "pill" }
            };
            button.clicked.connect (() => retry ());
            episodes_error_widget.append (button);
            var parent = episodes_spinner.get_parent () as Gtk.Box;
            parent.insert_child_after (episodes_error_widget, episodes_spinner);
        }
    }

    private void clear_refresh_error () {
        if (header_error != null) {
            header_status.remove (header_error);
            header_error = null;
        }
        if (header_retry != null) {
            header_status.remove (header_retry);
            header_retry = null;
        }
        header_check.opacity = 0;
        clear_episodes_error ();
    }

    private void clear_episodes_error () {
        if (episodes_error_widget != null) {
            var parent = episodes_error_widget.get_parent () as Gtk.Box;
            if (parent != null) {
                parent.remove (episodes_error_widget);
            }
            episodes_error_widget = null;
        }
    }

    private void show_refresh_done () {
        episodes_spinner.visible = false;
        header_spinner.visible = false;
        clear_refresh_error ();
        if (header_check.get_parent () == null) {
            header_status.append (header_check);
        }
        header_check.opacity = 1;
        if (refresh_timer != 0) {
            GLib.Source.remove (refresh_timer);
        }
        refresh_timer = GLib.Timeout.add (3000, () => {
            refresh_timer = 0;
            header_check.opacity = 0;
            return GLib.Source.REMOVE;
        });
    }

    private void setup_tabs () {
        tabs_toggle = new Adw.ToggleGroup ();
        tabs_stack.get_page (episodes_page).name = "episodes";
        tabs_stack.get_page (related_page).name = "related";
        tabs_stack.get_page (team_page).name = "team";
        tabs_stack.get_page (torrents_page).name = "torrents";
        tabs_toggle.notify["active-name"].connect (() => {
            if (tabs_toggle.active_name != null) {
                tabs_stack.visible_child_name = tabs_toggle.active_name;
            }
        });
        tabs_header.append (tabs_toggle);
        add_tab ("episodes");
        sync_static_tabs ();
    }

    private void sync_static_tabs () {
        if (release.members.length > 0) {
            add_tab ("team");
        } else {
            remove_tab ("team");
        }
        if (release.torrents.length > 0) {
            add_tab ("torrents");
        } else {
            remove_tab ("torrents");
        }
    }

    private void add_tab (string name) {
        if (has_tab (name)) {
            return;
        }
        string[] updated = {};
        bool inserted = false;
        foreach (var existing in visible_tabs) {
            if (!inserted && tab_index (name) < tab_index (existing)) {
                updated += name;
                inserted = true;
            }
            updated += existing;
        }
        if (!inserted) {
            updated += name;
        }
        visible_tabs = updated;
        rebuild_tabs ();
    }

    private void remove_tab (string name) {
        if (!has_tab (name)) {
            return;
        }
        string[] updated = {};
        foreach (var existing in visible_tabs) {
            if (existing != name) {
                updated += existing;
            }
        }
        visible_tabs = updated;
        rebuild_tabs ();
        if (visible_tabs.length > 0) {
            tabs_toggle.active_name = "episodes";
        }
    }

    private bool has_tab (string name) {
        foreach (var existing in visible_tabs) {
            if (existing == name) {
                return true;
            }
        }
        return false;
    }

    private void rebuild_tabs () {
        tabs_toggle.remove_all ();
        foreach (var name in visible_tabs) {
            tabs_toggle.add (new Adw.Toggle () {
                name = name,
                label = tab_label (name)
            });
        }
        if (has_tab ("episodes")) {
            tabs_toggle.active_name = "episodes";
        }
    }

    private static int tab_index (string name) {
        for (int index = 0; index < TAB_NAMES.length; index++) {
            if (TAB_NAMES[index] == name) {
                return index;
            }
        }
        return -1;
    }

    private static string tab_label (string name) {
        switch (name) {
            case "related": return "Related";
            case "team": return "Team";
            case "torrents": return "Torrents";
            default: return "Episodes";
        }
    }

    private void on_realize () {
        var root = get_root () as Gtk.Window;
        if (root != null) {
            loading_spinner.set_size_request (-1, root.get_height ());
        }
        update_toolbar ();
    }

    [GtkCallback]
    private void on_bp_apply () {
        narrow_mode = true;
        update_toolbar ();
    }

    [GtkCallback]
    private void on_bp_unapply () {
        narrow_mode = false;
        update_toolbar ();
    }

    private void update_toolbar () {
        int hero_height = hero.get_height ();
        bool past_hero = hero_height > 0 && scrolled.get_vadjustment ().value > hero_height;
        if (!narrow_mode) {
            toolbar.top_bar_style = Adw.ToolbarStyle.FLAT;
            toolbar.extend_content_to_top_edge = false;
            header_bar.show_title = past_hero;
        } else {
            toolbar.top_bar_style = past_hero ? Adw.ToolbarStyle.RAISED : Adw.ToolbarStyle.FLAT;
            toolbar.extend_content_to_top_edge = !past_hero;
            header_bar.show_title = past_hero;
        }
    }

    [GtkCallback]
    private void on_home_clicked () {
        home_requested ();
    }

    [GtkCallback]
    private void on_favorite_clicked () {
    }

    private static void clear_box (Gtk.Box box) {
        Gtk.Widget? child;
        while ((child = box.get_first_child ()) != null) {
            box.remove (child);
        }
    }

    private static void clear_list (Gtk.ListBox list) {
        Gtk.Widget? child;
        while ((child = list.get_first_child ()) != null) {
            list.remove (child);
        }
    }

    private static string format_size (int64 bytes) {
        string[] units = { "B", "KB", "MB", "GB", "TB" };
        double size = bytes;
        int unit = 0;
        while (size >= 1024 && unit < units.length - 1) {
            size /= 1024;
            unit++;
        }
        return unit == 0 ? "%d %s".printf ((int) size, units[unit]) : "%.1f %s".printf (size, units[unit]);
    }
}
