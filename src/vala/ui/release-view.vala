// SPDX-License-Identifier: GPL-3.0-or-later

[GtkTemplate (ui = "/net/armatik/Kitsune/release_view.ui")]
public class Kitsune.ReleaseView : Adw.NavigationPage, Kitsune.RefreshableView {
    private const string[] TAB_NAMES = { "episodes", "related", "team", "torrents" };
    private const string LIST_PROGRESS_CSS = """
        .list-progress { margin-top: 4px; }
        .list-progress trough { min-height: 4px; }
        .list-progress progress { min-height: 4px; background: @accent_bg_color; }
    """;
    private static bool list_progress_css_registered = false;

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
    [GtkChild] private unowned Gtk.Box episodes_controls;
    [GtkChild] private unowned Gtk.SearchEntry episodes_search;
    [GtkChild] private unowned Gtk.FlowBox episodes_grid;
    [GtkChild] private unowned Gtk.Picture gradient_bg;

    public signal void related_activated (Release release);
    public signal void home_requested ();
    public signal void tag_pill_clicked (Tag tag);
    public signal void toast_requested (Adw.Toast toast);
    public signal void episode_activated (Release release, Episode episode);

    public Release release { get; construct set; }
    public ApiClient client { get; construct; }
    public ImageLoader image_loader { get; construct; }
    public Library? library { get; construct; }
    public GLib.Settings settings { get; construct; }
    public ImageLoader preview_image_loader { get; construct; }
    private string episodes_view_mode = "list";
    private TagPopover? tag_popover = null;
    private Adw.WrapBox? tag_pills_wrap = null;
    private Adw.ToggleGroup? episodes_filter = null;
    private Adw.ToggleGroup? episodes_view_toggle = null;
    private Gtk.MenuButton? episodes_filter_menu = null;
    private Gtk.ListBox? episodes_filter_menu_list = null;
    private Gtk.Box? episodes_filter_check_rows = null;
    private Gtk.Button? episodes_sort_button = null;
    private ulong episodes_view_handler = 0;
    private ulong settings_handler = 0;
    private ulong blur_handler = 0;
    private string[] episodes_filter_names = { "all", "watched", "unwatched" };
    private string[] episodes_filter_labels = { "All", "Watched", "Unwatched" };
    private string watch_filter = "all";
    private string search_text = "";
    public string search_proxy { get; set; default = ""; }
    private bool sort_newest_first = false;
    private ulong tags_handler = 0;
    private ulong positions_handler = 0;
    private ulong collection_moved_handler = 0;
    private ulong episodes_filter_handler = 0;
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

    public ReleaseView (Release release, ApiClient client, ImageLoader image_loader,
                        Library? library = null,
                        GLib.Settings? settings = null,
                        ImageLoader? preview_image_loader = null) {
        Release resolved = release;
        if (library != null) {
            var cached = library.release_cache.get (resolved.id);
            if (cached != null) {
                try {
                    resolved = new Release.from_json (cached);
                } catch (CoreError error) {
                }
            }
        }
        Object (title: resolved.name.main, release: resolved, client: client,
                image_loader: image_loader, library: library,
                settings: settings, preview_image_loader: preview_image_loader);
    }

    construct {
        if (settings == null) {
            settings = new GLib.Settings ("net.armatik.Kitsune");
        }
        if (preview_image_loader == null) {
            preview_image_loader = image_loader;
        }
        episodes_view_mode = episodes_view ();
        settings.notify["episodes-view"].connect (on_episodes_view_setting_changed);
        settings.notify["blur-unwatched-episodes"].connect (on_blur_setting_changed);
        if (library != null) {
            tag_popover = new TagPopover (release.id, library);
            collection_moved_handler = connect_collection_moved (tag_popover, this);
            tag_split_btn.popover = tag_popover;
            tag_split_btn.visible = true;
        }
        setup_episodes_controls ();
        episodes_toolbar.visible = true;
        update_favorite_icon ();
        if (library != null) {
            tags_handler = library.tags_changed.connect (on_library_tags_changed);
            positions_handler = library.positions_changed.connect (on_library_positions_changed);
            if (!list_progress_css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (LIST_PROGRESS_CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                list_progress_css_registered = true;
            }
        }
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
        if (disposed) {
            return;
        }
        disposed = true;
        poster_generation++;
        cancel_requests ();
        if (refresh_timer != 0) {
            GLib.Source.remove (refresh_timer);
            refresh_timer = 0;
        }
        if (library != null) {
            if (tags_handler != 0) {
                GLib.SignalHandler.disconnect (library, tags_handler);
                tags_handler = 0;
            }
            if (positions_handler != 0) {
                GLib.SignalHandler.disconnect (library, positions_handler);
                positions_handler = 0;
            }
        }
        if (tag_popover != null) {
            if (collection_moved_handler != 0) {
                GLib.SignalHandler.disconnect (tag_popover, collection_moved_handler);
                collection_moved_handler = 0;
            }
            tag_popover = null;
        }
        if (episodes_filter != null) {
            if (episodes_filter_handler != 0) {
                GLib.SignalHandler.disconnect (episodes_filter, episodes_filter_handler);
                episodes_filter_handler = 0;
            }
            episodes_filter = null;
        }
        if (episodes_view_toggle != null) {
            if (episodes_view_handler != 0) {
                GLib.SignalHandler.disconnect (episodes_view_toggle, episodes_view_handler);
                episodes_view_handler = 0;
            }
            episodes_view_toggle = null;
        }
        if (settings != null) {
            settings.notify["episodes-view"].disconnect (on_episodes_view_setting_changed);
            settings.notify["blur-unwatched-episodes"].disconnect (on_blur_setting_changed);
        }
        base.dispose ();
    }

    private string episodes_view () {
        string saved = settings.get_string ("episodes-view");
        return saved == "list" || saved == "grid" ? saved : "list";
    }

    private void on_episodes_view_setting_changed () {
        string saved = episodes_view ();
        if (saved == episodes_view_mode) {
            return;
        }
        episodes_view_mode = saved;
        if (episodes_view_toggle != null) {
            episodes_view_mode = "list";
            episodes_view_toggle.active_name = "list";
            episodes_view_mode = saved;
            episodes_view_toggle.active_name = episodes_view_mode;
        }
        populate_episodes ();
    }

    private void on_blur_setting_changed () {
        if (episodes_view_mode == "grid") {
            populate_episodes ();
        }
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
        client.get_release_raw.begin (release.alias.length > 0 ? release.alias : release.id.to_string (), cancellable,
            (source, result) => {
                if (generation != refresh_generation) {
                    return;
                }
                try {
                    var raw = client.get_release_raw.end (result);
                    var updated = new Release.from_json (raw);
                    if (library != null) {
                        try {
                            library.release_cache.save (updated.id, raw);
                        } catch (GLib.Error error) {
                        }
                    }
                    release = updated;
                    title = release.name.main;
                    populate_release ();
                    load_poster_if_needed ();
                    show_refresh_done ();
                } catch (GLib.Error error) {
                    if (!(error is ApiError) || ((ApiError) error).code != ApiError.CANCELLED) {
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
        if (library != null) {
            tag_pills_wrap = new Adw.WrapBox () { line_spacing = 6, child_spacing = 6, margin_top = 4 };
            update_tag_pills ();
            info_box.append (tag_pills_wrap);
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
        clear_grid (episodes_grid);
        var data = watch_data ();
        var filtered = EpisodeFlows.filter (release.episodes, watch_filter, search_text,
                                            sort_newest_first, data);
        update_empty_placeholder (filtered);
        if (episodes_view_mode == "grid") {
            foreach (var episode in filtered) {
                double pos = data.contains (episode.ordinal) ? data.lookup (episode.ordinal) : 0.0;
                var card = new EpisodePreviewCard (preview_image_loader);
                card.set_episode (episode, pos, settings.get_boolean ("blur-unwatched-episodes"));
                var weak_view = GLib.WeakRef (this);
                card.episode_activated.connect ((activated) => {
                    var target = weak_view.get () as ReleaseView;
                    if (target != null) {
                        target.episode_activated (target.release, activated);
                    }
                });
                episodes_grid.append (card);
            }
            return;
        }
        foreach (var episode in filtered) {
            double pos = data.contains (episode.ordinal) ? data.lookup (episode.ordinal) : 0.0;
            var row = new Adw.ActionRow () {
                title = EpisodeFlows.title (episode),
                subtitle = EpisodeFlows.subtitle (episode, pos),
                use_markup = false
            };
            row.activatable = true;
            connect_episode_row (row, this, episode);
            if (WatchPositions.is_completed (pos, episode.duration ?? 0)) {
                row.add_suffix (new Gtk.Image.from_icon_name ("net.armatik.Kitsune.object-select-symbolic") {
                    css_classes = { "accent" },
                    valign = Gtk.Align.CENTER
                });
            } else if (pos > 0.0 && episode.duration != null && episode.duration > 0) {
                double fraction = pos / episode.duration;
                if (fraction < 0.0) {
                    fraction = 0.0;
                } else if (fraction > 1.0) {
                    fraction = 1.0;
                }
                var progress = new Gtk.ProgressBar () {
                    fraction = fraction,
                    valign = Gtk.Align.CENTER,
                    css_classes = { "list-progress" }
                };
                progress.set_size_request (60, -1);
                row.add_suffix (progress);
            }
            episodes_list.append (row);
        }
    }

    private void update_empty_placeholder (Episode[] filtered) {
        bool empty = filtered.length == 0;
        if (empty) {
            episodes_empty.label = release.episodes.length == 0
                ? _("Nothing here yet")
                : _("No episodes match your search or filter");
        }
        episodes_empty.visible = empty;
        if (episodes_view_mode == "grid") {
            episodes_grid.visible = !empty;
            episodes_list.visible = false;
        } else {
            episodes_list.visible = !empty;
            episodes_grid.visible = false;
        }
    }

    private static void connect_episode_row (Adw.ActionRow row, ReleaseView view, Episode episode) {
        var weak_view = GLib.WeakRef (view);
        row.activated.connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.episode_activated (target.release, episode);
            }
        });
    }

    private GLib.HashTable<double?, double?> watch_data () {
        var table = new GLib.HashTable<double?, double?> (GLib.double_hash, GLib.double_equal);
        if (library != null) {
            foreach (var entry in library.positions.get_all_for_release (release.id)) {
                table.insert (entry.ordinal, entry.position);
            }
        }
        return table;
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
                image_loader.load_with.begin (member.avatar, null, (source, result) => {
                    var texture = image_loader.load_with.end (result);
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
                image_loader.load_with.begin (related.poster, null, (source, result) => {
                    var texture = image_loader.load_with.end (result);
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
        if (episodes_filter != null) {
            episodes_filter.visible = false;
        }
        if (episodes_filter_menu != null) {
            episodes_filter_menu.visible = true;
        }
        episodes_toolbar.reorder_child_after (episodes_controls, null);
        episodes_controls.halign = Gtk.Align.CENTER;
        update_tag_pills ();
        update_toolbar ();
    }

    [GtkCallback]
    private void on_bp_unapply () {
        narrow_mode = false;
        if (episodes_filter != null) {
            episodes_filter.visible = true;
        }
        if (episodes_filter_menu != null) {
            episodes_filter_menu.visible = false;
        }
        episodes_toolbar.reorder_child_after (episodes_controls, episodes_search);
        episodes_controls.halign = Gtk.Align.FILL;
        update_tag_pills ();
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

    private void update_favorite_icon () {
        if (library == null) {
            return;
        }
        bool is_fav = library.is_favorited (release.id);
        tag_split_btn.icon_name = is_fav
            ? "net.armatik.Kitsune.starred-symbolic"
            : "net.armatik.Kitsune.non-starred-symbolic";
        tag_split_btn.tooltip_text = is_fav ? "Remove from favorites" : "Add to favorites";
        if (is_fav) {
            tag_split_btn.add_css_class ("favorite-active");
        } else {
            tag_split_btn.remove_css_class ("favorite-active");
        }
    }

    private void on_library_tags_changed (int release_id) {
        if (release_id != release.id) {
            return;
        }
        update_favorite_icon ();
        update_tag_pills ();
    }

    private void on_library_positions_changed (int release_id) {
        if (release_id != release.id) {
            return;
        }
        populate_episodes ();
    }

    private static ulong connect_collection_moved (TagPopover popover, ReleaseView view) {
        var weak_view = GLib.WeakRef (view);
        return popover.collection_moved.connect ((from_tag, to_tag) => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.on_collection_moved (from_tag, to_tag);
            }
        });
    }

    private void on_collection_moved (string from_tag, string to_tag) {
        var toast = new Adw.Toast (
            "Moved to \"%s\" (removed from \"%s\")".printf (
                TagStyle.collection_name (to_tag), TagStyle.collection_name (from_tag))) {
            timeout = 4
        };
        toast_requested (toast);
    }

    private void update_tag_pills () {
        if (tag_pills_wrap == null || library == null) {
            return;
        }
        Gtk.Widget? pill;
        while ((pill = tag_pills_wrap.get_first_child ()) != null) {
            tag_pills_wrap.remove (pill);
        }
        var snapshot = library.tags_snapshot ();
        Tag[] tags = snapshot == null ? new Tag[0] : snapshot.tags_for_release (release.id);
        if (tags.length == 0) {
            tag_pills_wrap.visible = false;
            return;
        }
        tag_pills_wrap.visible = true;
        bool compact = tags.length > (narrow_mode ? 3 : 5);
        foreach (var tag in tags) {
            Gtk.Button tag_pill;
            if (compact) {
                tag_pill = new Gtk.Button () {
                    child = TagStyle.create_icon (tag, 16),
                    css_classes = { "release-chip-compact" },
                    tooltip_text = TagStyle.display_name (tag)
                };
            } else {
                var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 5) { halign = Gtk.Align.CENTER };
                box.append (TagStyle.create_icon (tag, 16));
                box.append (new Gtk.Label (TagStyle.display_name (tag)));
                tag_pill = new Gtk.Button () { child = box, css_classes = { "pill", "release-chip" } };
            }
            tag_pill.clicked.connect (() => { tag_pill_clicked (tag); });
            tag_pills_wrap.append (tag_pill);
        }
    }

    private void setup_episodes_controls () {
        episodes_search.visible = true;
        episodes_search.set_text ("");
        episodes_search.search_changed.connect (() => {
            search_text = episodes_search.get_text ().strip ();
            populate_episodes ();
        });
        notify["search-proxy"].connect (() => {
            search_text = search_proxy.strip ();
            populate_episodes ();
        });
        episodes_search.notify["text"].connect (() => {
            search_text = episodes_search.get_text ().strip ();
            populate_episodes ();
        });
        episodes_search.bind_property ("text", this, "search-proxy",
            GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
        notify["search-proxy"].connect (() => {
            search_text = search_proxy.strip ();
            populate_episodes ();
        });
        episodes_controls.spacing = 6;
        episodes_filter = new Adw.ToggleGroup ();
        episodes_filter.add (new Adw.Toggle () { name = "all", label = "All" });
        episodes_filter.add (new Adw.Toggle () { name = "watched", label = "Watched" });
        episodes_filter.add (new Adw.Toggle () { name = "unwatched", label = "Unwatched" });
        episodes_filter.active_name = "all";
        episodes_filter_handler = connect_episodes_filter (episodes_filter, this);
        episodes_controls.append (episodes_filter);

        episodes_filter_menu = new Gtk.MenuButton () {
            icon_name = "net.armatik.Kitsune.funnel-symbolic",
            tooltip_text = "Filter episodes",
            visible = false
        };
        episodes_filter_menu_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE
        };
        episodes_filter_menu_list.add_css_class ("boxed-list");
        episodes_filter_check_rows = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        episodes_filter_menu_list.row_activated.connect ((row) => {
            int index = row.get_index ();
            if (index < 0 || index >= episodes_filter_names.length) {
                return;
            }
            string name = episodes_filter_names[index];
            watch_filter = name;
            episodes_filter.active_name = name;
            update_filter_menu_checks ();
            episodes_filter_menu.popdown ();
            populate_episodes ();
        });
        var popover = new Gtk.Popover ();
        popover.set_child (episodes_filter_menu_list);
        episodes_filter_menu.set_popover (popover);
        episodes_controls.append (episodes_filter_menu);
        update_filter_menu_checks ();

        var sort_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            css_classes = { "linked" }
        };
        episodes_sort_button = new Gtk.Button () {
            icon_name = "view-sort-descending-symbolic",
            tooltip_text = "Newest first"
        };
        episodes_sort_button.clicked.connect (() => {
            sort_newest_first = !sort_newest_first;
            episodes_sort_button.icon_name = sort_newest_first
                ? "view-sort-ascending-symbolic"
                : "view-sort-descending-symbolic";
            episodes_sort_button.tooltip_text = sort_newest_first ? "Oldest first" : "Newest first";
            populate_episodes ();
        });
        sort_box.append (episodes_sort_button);
        episodes_controls.append (sort_box);

        episodes_view_toggle = new Adw.ToggleGroup ();
        episodes_view_toggle.add (new Adw.Toggle () {
            name = "list",
            icon_name = "net.armatik.Kitsune.view-list-symbolic",
            tooltip = "List view"
        });
        episodes_view_toggle.add (new Adw.Toggle () {
            name = "grid",
            icon_name = "net.armatik.Kitsune.view-grid-symbolic",
            tooltip = "Grid view"
        });
        episodes_view_toggle.active_name = episodes_view_mode;
        episodes_view_handler = connect_episodes_view_toggle (episodes_view_toggle, this);
        episodes_controls.append (episodes_view_toggle);

        var mark_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { css_classes = { "linked" } };
        var mark_all = new Gtk.Button.from_icon_name ("net.armatik.Kitsune.object-select-symbolic") {
            tooltip_text = "Mark all as watched"
        };
        mark_all.clicked.connect (on_mark_all_watched);
        var unmark_all = new Gtk.Button.from_icon_name ("net.armatik.Kitsune.cross-large-symbolic") {
            tooltip_text = "Unmark all"
        };
        unmark_all.clicked.connect (on_unmark_all);
        mark_box.append (mark_all);
        mark_box.append (unmark_all);
        episodes_controls.append (mark_box);
    }

    private static ulong connect_episodes_filter (Adw.ToggleGroup filter, ReleaseView view) {
        var weak_view = GLib.WeakRef (view);
        return filter.notify["active-name"].connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.watch_filter = filter.active_name ?? "all";
                target.populate_episodes ();
            }
        });
    }

    private static ulong connect_episodes_view_toggle (Adw.ToggleGroup toggle, ReleaseView view) {
        var weak_view = GLib.WeakRef (view);
        return toggle.notify["active-name"].connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target == null) {
                return;
            }
            string name = toggle.active_name ?? "list";
            if (name != target.episodes_view_mode) {
                target.episodes_view_mode = name;
                target.settings.set_string ("episodes-view", name);
            }
            target.populate_episodes ();
        });
    }

    private void update_filter_menu_checks () {
        if (episodes_filter_menu_list == null) {
            return;
        }
        Gtk.Widget? child;
        while ((child = episodes_filter_menu_list.get_first_child ()) != null) {
            episodes_filter_menu_list.remove (child);
        }
        for (uint index = 0; index < episodes_filter_names.length; index++) {
            var row = new Adw.ActionRow () {
                title = episodes_filter_labels[index],
                activatable = true
            };
            if (episodes_filter_names[index] == watch_filter) {
                row.add_prefix (new Gtk.Image.from_icon_name ("net.armatik.Kitsune.object-select-symbolic"));
            }
            episodes_filter_menu_list.append (row);
        }
    }

    private void on_mark_all_watched () {
        if (library == null) {
            return;
        }
        if (!library.mark_all_watched (release)) {
            return;
        }
    }

    private void on_unmark_all () {
        if (library == null) {
            return;
        }
        var dialog = new Adw.AlertDialog (null, null) {
            heading = "Clear Watch Progress?",
            body = "Progress for all %d episodes will be removed, including partially watched positions. This cannot be undone."
                .printf (release.episodes.length)
        };
        dialog.add_response ("cancel", "Cancel");
        dialog.add_response ("clear", "Clear Progress");
        dialog.set_response_appearance ("clear", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.set_default_response ("cancel");
        dialog.set_close_response ("cancel");
        dialog.response.connect ((response) => {
            if (response == "clear") {
                if (library.unmark_all (release)) {
                    maybe_suggest_remove_from_watched ();
                }
            }
        });
        dialog.present (get_root () as Gtk.Window);
    }

    private void maybe_suggest_remove_from_watched () {
        var snapshot = library.tags_snapshot ();
        if (snapshot == null) {
            return;
        }
        bool in_watched = false;
        foreach (var release_id in snapshot.release_ids_for_tag ("watched")) {
            if (release_id == release.id) {
                in_watched = true;
            }
        }
        if (!in_watched) {
            return;
        }
        var toast = new Adw.Toast ("Remove this title from “Watched”?") {
            button_label = "Remove",
            timeout = 15
        };
        toast.button_clicked.connect (() => {
            library.set_membership ("watched", release.id, false);
        });
        toast_requested (toast);
    }

    [GtkCallback]
    private void on_home_clicked () {
        home_requested ();
    }

    [GtkCallback]
    private void on_favorite_clicked () {
        if (library == null) {
            return;
        }
        library.toggle_favorite (release.id);
        update_favorite_icon ();
    }

    private static void clear_box (Gtk.Box box) {
        Gtk.Widget? child;
        while ((child = box.get_first_child ()) != null) {
            box.remove (child);
        }
    }

    private static void clear_grid (Gtk.FlowBox grid) {
        Gtk.Widget? child;
        while ((child = grid.get_first_child ()) != null) {
            grid.remove (child);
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
