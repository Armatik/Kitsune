// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    private class SearchDialogResultRow : Gtk.ListBoxRow {
        internal string category_id;
        internal string search_id;
        internal Object item;

        internal SearchDialogResultRow (string category, string id, Object item, Gtk.Widget child) {
            Object (child: child);
            this.category_id = category;
            this.search_id = id;
            this.item = item;
        }
    }

    public class SearchDialog : Adw.Dialog {
        private const string SEARCH_CSS = """
            .search-tab { padding: 4px 10px; min-height: 0; min-width: 0; font-size: 12px; border-radius: 99px; }
            .search-tab:checked { background: @accent_bg_color; color: @accent_fg_color; }
            .search-result { background: alpha(currentColor, 0.04); border-radius: 12px; padding: 10px; margin: 3px 6px; }
            .search-poster { border-radius: 8px; }
            .search-section-header { margin: 8px 12px 2px; }
            .search-episode-bar { background: @accent_bg_color; border-radius: 8px; padding: 6px 10px; margin-top: 4px; }
            .search-episode-bar label { color: @accent_fg_color; }
            .search-episode-bar image { color: @accent_fg_color; }
            .search-episode-btn { margin: 0; padding: 0; background: none; outline: none; border: none; box-shadow: none; }
            .search-episode-btn:hover, .search-episode-btn:focus, .search-episode-btn:active { background: none; outline: none; }
            .search-episode-btn:hover .search-episode-bar { background: alpha(@accent_bg_color, 0.85); }
            .search-episode-btn:active .search-episode-bar { background: alpha(@accent_bg_color, 0.7); }
            .search-dialog-list row { background: none; padding: 0; }
            .search-dialog-list row:hover .search-result { background: alpha(currentColor, 0.07); }
            .search-dialog-list row:selected .search-result, .search-dialog-list row:focus .search-result { background: alpha(@accent_bg_color, 0.12); }
        """;
        private static bool search_css_registered = false;

        public signal void query_changed (string query);
        public signal void request_invalidated ();
        public signal void release_activated (ReleaseMeta meta);
        public signal void genre_activated (Genre genre);
        public signal void franchise_activated (Franchise franchise);
        public signal void tag_activated (Tag tag);
        public signal void quick_play_requested (ReleaseMeta meta, double ordinal);

        public bool closed_by_navigation { get; private set; }

        private ApiClient client;
        private ImageLoader images;
        private Library? library;
        private GLib.Settings settings;
        private AdultContentPolicy? adult_policy;
        private class PosterBinding : Object {
            public Gtk.Picture picture { get; construct; }
            public Release release { get; construct; }
            public PosterBinding (Gtk.Picture picture, Release release) {
                Object (picture: picture, release: release);
            }
        }
        private GLib.GenericArray<PosterBinding> poster_bindings = new GLib.GenericArray<PosterBinding> ();
        private ulong adult_policy_handler = 0;

        private Gtk.SearchEntry search_entry;
        private Gtk.Box search_row;
        private Gtk.Box tabs_box;
        private Gtk.Stack stack;
        private Gtk.ScrolledWindow scrolled;
        private Gtk.ListBox listbox;
        private Adw.Banner error_banner;
        private Adw.Banner quick_play_banner;

        private SearchResults results = new SearchResults ();
        private ReleaseMeta[] local_anime = {};
        private TagsSnapshot? current_tags = null;
        private string current_query = "";
        private string[] section_categories = {};
        private Gtk.ListBoxRow[] section_headers = {};
        private int[] section_loaded = {};
        private Genre[]? row_genres;
        private uint append_idle;
        private ulong size_handler;
        private const int ROW_BATCH = 16;
        private string[] tab_categories = {};
        private Gtk.ToggleButton[] tab_buttons = {};
        private bool suppress_entry = false;
        private string? programmatic_entry_text = null;
        private bool suppress_tabs = false;

        private uint debounce_id = 0;
        private uint generation = 0;
        private GLib.Cancellable? api_cancellable = null;
        private GLib.GenericArray<GLib.Cancellable> metadata_cancellables =
            new GLib.GenericArray<GLib.Cancellable> ();
        private bool index_preloaded = false;
        private int lazy_pending = 0;
        private GLib.GenericArray<int> refreshed_ids = new GLib.GenericArray<int> ();
        private ulong settings_changed_handler = 0;
        private ulong session_handler;
        private Cancellable poster_cancel = new Cancellable ();
        private ulong scroll_handler = 0;
        private bool is_closed = false;
        private bool disposed = false;

        public SearchDialog (ApiClient client, ImageLoader images, Library? library,
                             GLib.Settings settings, AdultContentPolicy? adult_policy = null) {
            Object (content_width: 460, content_height: 520, title: _("Search"));
            this.client = client;
            this.images = images;
            this.library = library;
            this.settings = settings;
            this.adult_policy = adult_policy;
            session_handler = client.transport.notify["token-generation"].connect (on_session_changed);
        }

        construct {
            if (!search_css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (SEARCH_CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                search_css_registered = true;
            }
            build_ui ();
            closed.connect (on_closed);
        }

        public override void dispose () {
            if (!disposed) {
                disposed = true;
                client.transport.disconnect (session_handler);
                cancel_pending ();
                disconnect_settings ();
                disconnect_scroll ();
            }
            base.dispose ();
        }

        public void prepare_for_present () {
            if (disposed) {
                return;
            }
            is_closed = false;
            if (settings_changed_handler == 0) {
                settings_changed_handler = settings.changed["search-category-order"].connect (() => {
                    if (!is_closed && !disposed) {
                        render_results ();
                    }
                });
            }
            if (adult_policy != null && adult_policy_handler == 0) {
                adult_policy_handler = adult_policy.changed.connect (() => {
                    if (!is_closed && !disposed) {
                        apply_adult_policy ();
                    }
                });
            }
            ensure_index_populated ();
            render_results ();
        }

        private void ensure_index_populated () {
            if (disposed || index_preloaded || library == null) {
                return;
            }
            index_preloaded = true;
            var index = library.search_index;
            var reader = new ApiClient.background (client.transport);
            if (index.get_genres () == null) {
                preload.begin (reader, index, true, new_metadata_cancellable ());
            }
            if (index.get_franchises () == null) {
                preload.begin (reader, index, false, new_metadata_cancellable ());
            }
        }

        private static async void preload (ApiClient reader, SearchIndex index,
                                           bool genres, Cancellable cancel) {
            try {
                if (genres) {
                    var items = yield reader.get_genres (cancel);
                    if (items.length != 0 && !cancel.is_cancelled ()) {
                        index.update_genres (items);
                    }
                } else {
                    var items = yield reader.get_franchises (cancel);
                    if (items.length != 0 && !cancel.is_cancelled ()) {
                        index.update_franchises (items);
                    }
                }
            } catch (GLib.Error error) {
                if (!cancel.is_cancelled ()) {
                    debug ("Search metadata unavailable (%s:%d)", error.domain.to_string (), error.code);
                }
            }
        }

        public void set_query (string query) {
            if (disposed) {
                return;
            }
            suppress_entry = true;
            bool text_changed = search_entry.get_text () != query;
            search_entry.set_text (query);
            suppress_entry = false;
            programmatic_entry_text = text_changed ? query : null;
            apply_query (query);
        }

#if ANDROID
        internal void focus_on_open () {
            set_focus (search_entry);
            var reference = WeakRef (this);
            search_entry.add_tick_callback ((widget, clock) => {
                var dialog = reference.get () as SearchDialog;
                if (dialog == null || dialog.disposed || dialog.is_closed) {
                    return Source.REMOVE;
                }
                var entry = (Gtk.SearchEntry) widget;
                if (entry.get_mapped () && entry.grab_focus ()) {
                    entry.set_position (-1);
                    AndroidDialogs.show_keyboard (entry);
                }
                return Source.REMOVE;
            });
        }
#endif

        public void focus_search_entry () {
            search_entry.grab_focus ();
            search_entry.set_position (-1);
        }

        public void close_for_navigation () {
            if (disposed) {
                return;
            }
            closed_by_navigation = true;
            close ();
            is_closed = true;
            cancel_pending ();
            disconnect_settings ();
            disconnect_scroll ();
        }

        public bool consume_navigation_close () {
            bool result = closed_by_navigation;
            closed_by_navigation = false;
            return result;
        }

        public void show_quick_play_error () {
            quick_play_banner.revealed = true;
        }

        private void build_ui () {
            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            var header = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            search_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
                margin_start = 12, margin_end = 12, margin_top = 10, margin_bottom = 10
            };
            search_entry = new Gtk.SearchEntry () {
                placeholder_text = _("Search anime..."), hexpand = true
            };
            search_entry.search_changed.connect (() => {
                if (suppress_entry) {
                    return;
                }
                string text = search_entry.get_text ();
                if (programmatic_entry_text != null && text == programmatic_entry_text) {
                    programmatic_entry_text = null;
                    return;
                }
                programmatic_entry_text = null;
                apply_query (text);
            });
            search_row.append (search_entry);
            var cancel = new Gtk.Button.with_label (_("Cancel"));
            cancel.add_css_class ("flat");
            cancel.clicked.connect (close_explicit);
            search_row.append (cancel);
            header.append (search_row);

            tabs_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
                margin_start = 12, margin_end = 12, margin_top = 10,
                margin_bottom = 10, visible = false
            };
            header.append (tabs_box);
            header.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
            root.append (header);

            error_banner = new Adw.Banner (_("Search is unavailable. Local results are still shown.")) {
                revealed = false, button_label = _("Retry")
            };
            error_banner.button_clicked.connect (retry_search);
            root.append (error_banner);
            quick_play_banner = new Adw.Banner (_("Unable to start playback. Try again.")) {
                revealed = false
            };
            root.append (quick_play_banner);

            stack = new Gtk.Stack () { vexpand = true, hhomogeneous = false };
            stack.add_named (make_empty_page (_("Search anime, genres, franchises and tags"), false), "empty");

            scrolled = new Gtk.ScrolledWindow () {
                hscrollbar_policy = Gtk.PolicyType.NEVER, vexpand = true
            };
            listbox = new Gtk.ListBox () {
                selection_mode = Gtk.SelectionMode.BROWSE,
                activate_on_single_click = true, valign = Gtk.Align.START
            };
            listbox.add_css_class ("search-dialog-list");
            listbox.row_activated.connect (on_row_activated);
            scrolled.set_child (listbox);
            stack.add_named (scrolled, "results");
            stack.add_named (make_empty_page (_("No Results"), true), "no-results");
            root.append (stack);
            set_child (root);
            stack.set_visible_child_name ("empty");

            var keys = new Gtk.EventControllerKey ();
            keys.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            keys.key_pressed.connect (on_key_pressed);
            ((Gtk.Widget) this).add_controller (keys);
        }

        private Gtk.Widget make_empty_page (string message, bool no_results) {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
                halign = Gtk.Align.CENTER, valign = Gtk.Align.CENTER, vexpand = true
            };
            box.append (new Gtk.Image.from_icon_name ("net.armatik.Kitsune.system-search-symbolic") {
                pixel_size = 48, opacity = 0.4
            });
            if (no_results) {
                var title = new Gtk.Label (message) {
                    wrap = true, justify = Gtk.Justification.CENTER
                };
                title.add_css_class ("title-3");
                box.append (title);
                var subtitle = new Gtk.Label (_("Try a different search query")) {
                    wrap = true, justify = Gtk.Justification.CENTER
                };
                subtitle.add_css_class ("dim-label");
                box.append (subtitle);
            } else {
                var subtitle = new Gtk.Label (message) {
                    wrap = true, justify = Gtk.Justification.CENTER,
                    max_width_chars = 40, opacity = 0.5
                };
                subtitle.add_css_class ("dim-label");
                box.append (subtitle);
            }
            return box;
        }

        private void apply_query (string text) {
            if (disposed || is_closed) {
                return;
            }
            cancel_pending ();
            string query = text.strip ();
            current_query = query;
            error_banner.revealed = false;
            quick_play_banner.revealed = false;
            query_changed (query);
            request_invalidated ();

            if (query.length == 0) {
                local_anime = {};
                results = new SearchResults ();
                current_tags = null;
                render_results ();
                stack.set_visible_child_name ("empty");
                return;
            }

            SearchIndex? index = library == null ? null : library.search_index;
            current_tags = library == null ? null : library.tags_snapshot ();
            results = SearchResults.local (index, current_tags, query);
            local_anime = results.anime;
            render_results ();
            if (query.char_count () >= 2) {
                schedule_api_search (query);
            }
        }

        private void schedule_api_search (string query) {
            uint request_generation = generation;
            debounce_id = GLib.Timeout.add (300, () => {
                debounce_id = 0;
                if (disposed || is_closed || request_generation != generation || query != current_query) {
                    return GLib.Source.REMOVE;
                }
                start_api_search (query);
                return GLib.Source.REMOVE;
            });
        }

        private void start_api_search (string query) {
            if (disposed || is_closed || query.char_count () < 2 || query != current_query) {
                return;
            }
            generation++;
            if (api_cancellable != null) {
                api_cancellable.cancel ();
            }
            api_cancellable = new Cancellable ();
            var request = new PublicReleaseCache.for_search (library, client, query);
            request.updated.connect (on_search_updated);
            request.failed.connect (on_search_failed);
            request.fetch.begin (api_cancellable);
        }

        private void on_session_changed () {
            // Gtk.SearchEntry may already contain an edit while its delayed
            // search-changed signal has not yet updated current_query.
            if (disposed || (current_query == "" && search_entry.get_text () == "")) {
                return;
            }
            cancel_pending ();
            clear_content ();
            request_invalidated ();
        }

        private void on_search_updated (CatalogResponse response, bool cached, bool unchanged) {
            if (disposed || is_closed) {
                return;
            }
            if (!cached) {
                api_cancellable = null;
            }
            if (!unchanged) {
                SearchIndex? index = library == null ? null : library.search_index;
                // Merge both responses against the same local snapshot. This
                // avoids another index scan and drops obsolete network rows.
                results.anime = local_anime;
                SearchResults.merge_api (results, response.releases, index);
                error_banner.revealed = false;
                render_results ();
            }
            if (!cached) {
                lazy_cache_releases (response.releases);
            }
        }

        private void on_search_failed (bool has_fallback) {
            if (!disposed && !is_closed) {
                api_cancellable = null;
                error_banner.revealed = true;
            }
        }

        private void lazy_cache_releases (Release[] releases) {
            if (library == null || releases.length == 0) {
                return;
            }
            SearchIndex index = library.search_index;
            int[] uncached = {};
            foreach (var release in releases) {
                if (index.get_release_meta (release.id) == null) {
                    uncached += release.id;
                }
            }
            if (uncached.length == 0) {
                return;
            }
            var cancellable = new_metadata_cancellable ();
            lazy_pending = uncached.length;
            foreach (var release_id in uncached) {
                load_metadata (this, release_id, cancellable, false);
            }
        }

        // The outstanding request owns its reader and the cache, never the dialog.
        // Disposal can therefore cancel both the exchange and the queued disk write.
        private static void load_metadata (SearchDialog dialog, int id, Cancellable cancel, bool ongoing) {
            var reference = WeakRef (dialog);
            var reader = new ApiClient.background (dialog.client.transport);
            fetch_metadata.begin (reader, dialog.library.release_cache, id, cancel, (source, result) => {
                bool saved = fetch_metadata.end (result);
                var target = reference.get () as SearchDialog;
                if (target == null || target.disposed) {
                    return;
                }
                if (target.is_closed || cancel.is_cancelled ()) {
                    if (ongoing) {
                        target.forget_refreshed_id (id);
                    }
                    return;
                }
                if (ongoing) {
                    if (saved) { target.update_ongoing (id); }
                } else {
                    if (saved && !contains_id (target.refreshed_ids, id)) {
                        // This response already contains the latest episodes.
                        target.refreshed_ids.add (id);
                    }
                    if (--target.lazy_pending == 0) {
                        target.enrich_lazy_genres ();
                        target.render_results ();
                    }
                }
            });
        }

        private static async bool fetch_metadata (ApiClient reader, ReleaseCache cache,
                                                  int id, Cancellable cancel) {
            try {
                uint64 before = cache.generation;
                var document = yield reader.get_release_document (id.to_string (), cancel);
                if (before != cache.generation || cancel.is_cancelled ()) {
                    return false;
                }
                yield cache.save_async (id, document, cancel);
                return true;
            } catch (GLib.Error error) {
                // Metadata is optional. Search results are already visible.
                return false;
            }
        }

        private void enrich_lazy_genres () {
            if (library == null) {
                return;
            }
            SearchIndex index = library.search_index;
            bool changed = false;
            for (int index_pos = 0; index_pos < results.anime.length; index_pos++) {
                var meta = results.anime[index_pos];
                if (meta.genre_ids.length > 0) {
                    continue;
                }
                var indexed = index.get_release_meta (meta.id);
                if (indexed != null && indexed.genre_ids.length > 0) {
                    var updated = results.anime;
                    updated[index_pos] = indexed;
                    results.anime = updated;
                    changed = true;
                }
            }
            if (changed) {
                current_tags = library.tags_snapshot ();
            }
        }

        private void check_ongoing_refresh () {
            if (disposed || is_closed || library == null) {
                return;
            }
            SearchIndex index = library.search_index;
            foreach (var meta in results.anime) {
                if (!meta.is_ongoing || contains_id (refreshed_ids, meta.id)) {
                    continue;
                }
                IndexedEpisode[]? episodes = index.get_episodes (meta.id);
                if (episodes == null || episodes.length == 0) {
                    continue;
                }
                bool has_positions = false;
                bool all_completed = true;
                foreach (var episode in episodes) {
                    double position = library.positions.get_position (meta.id, episode.ordinal);
                    if (position != 0.0) {
                        has_positions = true;
                    }
                    if (!WatchPositions.is_completed (position, episode.duration ?? 0)) {
                        all_completed = false;
                        break;
                    }
                }
                if (!has_positions || !all_completed) {
                    continue;
                }
                refreshed_ids.add (meta.id);
                load_metadata (this, meta.id, new_metadata_cancellable (), true);
            }
        }

        private void update_ongoing (int release_id) {
            var meta = library.search_index.get_release_meta (release_id);
            if (meta != null) {
                for (int index = 0; index < results.anime.length; index++) {
                    if (results.anime[index].id == release_id) {
                        var refreshed = results.anime;
                        refreshed[index] = meta;
                        results.anime = refreshed;
                        refresh_anime_row (index, meta);
                        return;
                    }
                }
            }
        }

        private void refresh_anime_row (int index, ReleaseMeta meta) {
            for (int section = 0; section < section_categories.length; section++) {
                if (section_categories[section] != "anime" || index >= section_loaded[section]) {
                    continue;
                }
                int at = section_headers[section].get_index () + 1 + index;
                var row = listbox.get_row_at_index (at);
                for (uint i = 0; i < poster_bindings.length; i++) {
                    if (poster_bindings.get (i).picture.is_ancestor (row)) {
                        poster_bindings.remove_index (i);
                        break;
                    }
                }
                listbox.remove (row);
                listbox.insert (make_anime_row (meta), at);
                return;
            }
        }

        private static bool contains_id (GLib.GenericArray<int> ids, int value) {
            for (uint index = 0; index < ids.length; index++) {
                if (ids.get (index) == value) {
                    return true;
                }
            }
            return false;
        }

        private void forget_refreshed_id (int release_id) {
            for (uint index = 0; index < refreshed_ids.length; index++) {
                if (refreshed_ids.get (index) == release_id) {
                    refreshed_ids.remove_index (index);
                    return;
                }
            }
        }

        private void retry_search () {
            if (!is_closed && !disposed && current_query.char_count () >= 2) {
                if (debounce_id != 0) {
                    GLib.Source.remove (debounce_id);
                    debounce_id = 0;
                }
                error_banner.revealed = false;
                start_api_search (current_query);
            }
        }

        private void cancel_pending () {
            generation++;
            poster_cancel.cancel ();
            if (debounce_id != 0) {
                GLib.Source.remove (debounce_id);
                debounce_id = 0;
            }
            if (api_cancellable != null) {
                api_cancellable.cancel ();
                api_cancellable = null;
            }
            if (metadata_cancellables.length > 0) {
                for (uint index = 0; index < metadata_cancellables.length; index++) {
                    metadata_cancellables.get (index).cancel ();
                }
                metadata_cancellables = new GLib.GenericArray<GLib.Cancellable> ();
            }
        }

        private GLib.Cancellable new_metadata_cancellable () {
            var cancellable = new GLib.Cancellable ();
            metadata_cancellables.add (cancellable);
            return cancellable;
        }

        private static string canonical_category (string category) {
            switch (category) {
                case "anime": return "anime";
                case "genres": return "genres";
                case "franchises": return "franchises";
                case "tags": return "tags";
                default: return "";
            }
        }

        private static string category_label (string category) {
            switch (category) {
                case "anime": return _("Anime");
                case "genres": return _("Genres");
                case "franchises": return _("Franchises");
                case "tags": return _("Tags");
                default: return category;
            }
        }

        private int category_count (string category) {
            switch (category) {
                case "anime": return results.anime.length;
                case "genres": return results.genres.length;
                case "franchises": return results.franchises.length;
                case "tags": return results.tags.length;
                default: return 0;
            }
        }

        private void clear_rows () {
            poster_cancel.cancel ();
            poster_cancel = new Cancellable ();
            disconnect_scroll ();
            poster_bindings = new GLib.GenericArray<PosterBinding> ();
            Gtk.Widget? child;
            while ((child = listbox.get_first_child ()) != null) {
                listbox.remove ((Gtk.ListBoxRow) child);
            }
            row_genres = null;
            section_categories = {};
            section_headers = {};
            section_loaded = {};
        }

        private void render_results () {
            if (disposed) {
                return;
            }
            clear_rows ();
            foreach (var category in SearchResults.ordered_categories (settings)) {
                if (category_count (category) == 0) {
                    continue;
                }
                var header = make_section_header (category_label (category), category);
                listbox.append (header);
                section_categories += category;
                section_headers += header;
                section_loaded += 0;
                append_section (section_categories.length - 1);
            }
            rebuild_tabs ();
            if (section_categories.length > 0) {
                stack.set_visible_child_name ("results");
                setup_scroll_tracking ();
                check_ongoing_refresh ();
            } else {
                stack.set_visible_child_name (current_query.length == 0 ? "empty" : "no-results");
            }
        }

        // A broad one-letter match may span thousands of titles. Materialize
        // only the first screen of each category until scrolling approaches it.
        // Header widgets stay valid when earlier sections acquire more rows.
        private void append_section (int section) {
            var category = section_categories[section];
            int limit = int.min (category_count (category), section_loaded[section] + ROW_BATCH);
            int next = section_headers[section].get_index () + 1 + section_loaded[section];
            int64 deadline = get_monotonic_time () + 4000;
            while (section_loaded[section] < limit) {
                int i = section_loaded[section]++;
                Gtk.ListBoxRow row;
                switch (category) {
                    case "anime": row = make_anime_row (results.anime[i]); break;
                    case "genres": row = make_genre_row (results.genres[i]); break;
                    case "franchises": row = make_franchise_row (results.franchises[i]); break;
                    case "tags": row = make_tag_row (results.tags[i]); break;
                    default: assert_not_reached ();
                }
                listbox.insert (row, next++);
                if (get_monotonic_time () >= deadline) {
                    break;
                }
            }
        }

        private void schedule_more_rows () {
            if (append_idle != 0 || disposed || is_closed) {
                return;
            }
            append_idle = Idle.add (() => {
                append_idle = 0;
                var adjustment = scrolled.get_vadjustment ();
                double top = adjustment.value;
                double bottom = top + adjustment.page_size;
                for (int i = 0; i < section_categories.length; i++) {
                    if (section_loaded[i] >= category_count (section_categories[i])) {
                        continue;
                    }
                    var last = listbox.get_row_at_index (section_headers[i].get_index () + section_loaded[i]);
                    double x, y = 0;
                    if (last != null && last.translate_coordinates (listbox, 0, 0, out x, out y) &&
                        y + last.get_height () > top && y < bottom + 240) {
                        append_section (i);
                        break;
                    }
                }
                return Source.REMOVE;
            });
        }

        private Gtk.ListBoxRow make_section_header (string label, string category) {
            var text = new Gtk.Label (label) { xalign = 0 };
            text.add_css_class ("heading");
            text.add_css_class ("dim-label");
            text.add_css_class ("search-section-header");
            var row = new Gtk.ListBoxRow () {
                child = text, activatable = false, selectable = false, can_focus = false
            };
            row.set_data<bool> ("kitsune-search-header", true);
            row.set_data<string> ("kitsune-search-category", canonical_category (category));
            return row;
        }

        private SearchDialogResultRow result_row (string category, string id, Object item,
                                                  Gtk.Widget child) {
            var row = new SearchDialogResultRow (category, id, item, child);
            row.set_data<string> ("kitsune-search-category", row.category_id);
            row.set_data<string> ("kitsune-search-id", row.search_id);
            return row;
        }

        private static void load_thumbnail (ImageLoader images, string url, Gtk.Picture picture,
                                            Cancellable cancel) {
            var reference = WeakRef (picture);
            images.load_with.begin (url, cancel, (obj, res) => {
                var texture = images.load_with.end (res);
                var target = reference.get () as Gtk.Picture;
                if (texture != null && target != null && !cancel.is_cancelled ()) {
                    target.set_paintable (texture);
                }
            });
        }

        private Gtk.Widget thumbnail (string? url, int width, int height, Release? release = null) {
            var inner = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                hexpand = true, vexpand = true, overflow = Gtk.Overflow.HIDDEN
            };
            inner.set_size_request (width, height);
            inner.add_css_class ("search-poster");
            if (url != null && url.length > 0) {
                var picture = new Gtk.Picture () {
                    content_fit = Gtk.ContentFit.COVER, can_shrink = true,
                    hexpand = true, vexpand = true
                };
                if (release != null) {
                    poster_bindings.add (new PosterBinding (picture, release));
                    if (adult_policy != null) {
                        adult_policy.apply_poster (picture, release);
                    } else if (release.is_adult) {
                        picture.add_css_class ("adult-blur");
                    }
                }
                inner.append (picture);
                load_thumbnail (images, url, picture, poster_cancel);
            } else {
                inner.append (new Gtk.Image.from_icon_name (
                    "net.armatik.Kitsune.image-missing-symbolic") {
                    pixel_size = (int) int.min (width, height) * 45 / 100,
                    opacity = 0.3, halign = Gtk.Align.CENTER, valign = Gtk.Align.CENTER,
                    hexpand = true, vexpand = true
                });
            }
            return new Adw.Clamp () {
                maximum_size = width, tightening_threshold = width, child = inner,
                hexpand = false, vexpand = false,
                halign = Gtk.Align.START, valign = Gtk.Align.START,
                width_request = width, height_request = height
            };
        }

        private Gtk.ListBoxRow make_anime_row (ReleaseMeta meta) {
            var outer = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            outer.add_css_class ("search-result");
            var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            var poster_release = new Release ();
            poster_release.id = meta.id;
            poster_release.is_adult = meta.is_adult;
            top.append (thumbnail (meta.poster_preview, 56, 80, poster_release));
            var info = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
                hexpand = true, valign = Gtk.Align.CENTER
            };
            var title = new Gtk.Label (meta.name == null ? "" : meta.name.main) {
                xalign = 0, ellipsize = Pango.EllipsizeMode.END, lines = 2, wrap = true
            };
            title.add_css_class ("heading");
            info.append (title);

            string[] parts = {};
            if (meta.type.length > 0) {
                parts += meta.type;
            }
            if (meta.year > 0) {
                parts += meta.year.to_string ();
            }
            if (meta.episodes_total != null && meta.episodes_total > 0) {
                parts += _("%d ep.").printf (meta.episodes_total);
            }
            if (meta.is_ongoing) {
                parts += _("ongoing");
            }
            if (parts.length > 0) {
                var metadata = new Gtk.Label (string.joinv (" · ", parts)) {
                    xalign = 0, ellipsize = Pango.EllipsizeMode.END
                };
                metadata.add_css_class ("dim-label");
                metadata.add_css_class ("caption");
                info.append (metadata);
            }

            if (library != null && meta.genre_ids.length > 0) {
                if (row_genres == null) {
                    row_genres = library.search_index.get_genres (false) ?? new Genre[0];
                }
                unowned Genre[] genres = row_genres;
                if (genres != null) {
                    string[] names = {};
                    foreach (var id in meta.genre_ids) {
                        if (names.length >= 3) {
                            break;
                        }
                        foreach (var genre in genres) {
                            if (genre.id == id) {
                                names += genre.name;
                                break;
                            }
                        }
                    }
                    if (names.length > 0) {
                        var label = new Gtk.Label (string.joinv (" · ", names)) {
                            xalign = 0, ellipsize = Pango.EllipsizeMode.END, margin_top = 2
                        };
                        label.add_css_class ("caption");
                        label.add_css_class ("dim-label");
                        info.append (label);
                    }
                }
            }
            add_tag_badges (info, meta.id);
            top.append (info);

            bool have_positions = library != null && has_positions (meta);
            if (have_positions && meta.episodes_total != null && meta.episodes_total > 0) {
                int completed = 0;
                foreach (var episode in meta.episodes) {
                    double position = library.positions.get_position (meta.id, episode.ordinal);
                    if (WatchPositions.is_completed (position, episode.duration ?? 0)) {
                        completed++;
                    }
                }
                string check = completed >= meta.episodes_total ? " ✓" : "";
                var progress = new Gtk.Label ("%d / %d%s".printf (
                    completed, meta.episodes_total, check)) { valign = Gtk.Align.START };
                progress.add_css_class ("caption");
                progress.add_css_class ("dim-label");
                top.append (progress);
            }
            outer.append (top);

            if (have_positions && current_tags != null) {
                var decision = QuickPlaySelector.select (meta, library.positions);
                if (decision != null) {
                    outer.append (make_quick_play_button (meta, decision));
                }
            }
            return result_row ("anime", meta.id.to_string (), meta, outer);
        }

        private bool has_positions (ReleaseMeta meta) {
            if (library == null) {
                return false;
            }
            foreach (var episode in meta.episodes) {
                if (library.positions.get_position (meta.id, episode.ordinal) != 0.0) {
                    return true;
                }
            }
            return false;
        }

        private void add_tag_badges (Gtk.Box info, int release_id) {
            if (current_tags == null) {
                return;
            }
            var tags = current_tags.tags_for_release (release_id);
            if (tags.length == 0) {
                return;
            }
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) { margin_top = 2 };
            for (int index = 0; index < tags.length && index < 4; index++) {
                box.append (make_tag_icon (tags[index], 16));
            }
            if (tags.length > 4) {
                var more = new Gtk.Label ("+%d".printf (tags.length - 4));
                more.add_css_class ("dim-label");
                more.add_css_class ("caption");
                box.append (more);
            }
            info.append (box);
        }

        private Gtk.Widget make_quick_play_button (ReleaseMeta meta, QuickPlayDecision decision) {
            var bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) { valign = Gtk.Align.CENTER };
            bar.add_css_class ("search-episode-bar");
            string title = decision.kind == QuickPlayKind.CONTINUE ? _("Episode %s") : _("New episode %s");
            var label = new Gtk.Label (title.printf (ordinal_text (decision.ordinal))) {
                hexpand = true, xalign = 0
            };
            label.add_css_class ("caption");
            bar.append (label);
            if (decision.kind == QuickPlayKind.CONTINUE) {
                foreach (var episode in meta.episodes) {
                    if (episode.ordinal == decision.ordinal && episode.duration != null && episode.duration > 0) {
                        int position = (int) decision.position;
                        int duration = episode.duration;
                        var time = new Gtk.Label ("%d:%02d / %d:%02d".printf (
                            position / 60, position % 60, duration / 60, duration % 60));
                        time.add_css_class ("caption");
                        bar.append (time);
                        break;
                    }
                }
            }
            bar.append (new Gtk.Image.from_icon_name ("go-next-symbolic") { pixel_size = 16 });
            var button = new Gtk.Button () { child = bar, overflow = Gtk.Overflow.HIDDEN };
            button.add_css_class ("flat");
            button.add_css_class ("search-episode-btn");
            connect_quick_play (this, button, meta, decision.ordinal);
            return button;
        }

        private static void connect_quick_play (SearchDialog dialog, Gtk.Button button,
                                                ReleaseMeta meta, double ordinal) {
            var reference = WeakRef (dialog);
            button.clicked.connect (() => {
                var target = reference.get () as SearchDialog;
                if (target != null && !target.disposed && !target.is_closed) {
                    target.quick_play_requested (meta, ordinal);
                }
            });
        }

        private static string ordinal_text (double ordinal) {
            int integer = (int) ordinal;
            return ordinal == integer ? integer.to_string () : ordinal.to_string ();
        }

        private Gtk.ListBoxRow make_genre_row (Genre genre) {
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            box.add_css_class ("search-result");
            box.append (thumbnail (genre.image, 56, 80));
            var label_box = centered_label_box (genre.name);
            box.append (label_box);
            if (genre.total_releases > 0) {
                box.append (count_label (genre.total_releases));
            }
            return result_row ("genre", genre.id.to_string (), genre, box);
        }

        private Gtk.ListBoxRow make_franchise_row (Franchise franchise) {
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            box.add_css_class ("search-result");
            box.append (thumbnail (franchise.image, 56, 80));
            var label_box = centered_label_box (franchise.name);
            string[] parts = {};
            if (franchise.first_year != null && franchise.last_year != null) {
                parts += "%d–%d".printf (franchise.first_year, franchise.last_year);
            }
            if (franchise.total_releases != null && franchise.total_releases > 0) {
                parts += GLib.ngettext ("%d title", "%d titles", (ulong) franchise.total_releases)
                    .printf (franchise.total_releases);
            }
            if (parts.length > 0) {
                var label = new Gtk.Label (string.joinv (" · ", parts)) { xalign = 0 };
                label.add_css_class ("dim-label");
                label.add_css_class ("caption");
                label_box.append (label);
            }
            box.append (label_box);
            return result_row ("franchise", franchise.id, franchise, box);
        }

        private Gtk.ListBoxRow make_tag_row (Tag tag) {
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            box.add_css_class ("search-result");
            box.append (make_tag_icon (tag, 28));
            box.append (centered_label_box (TagStyle.display_name (tag)));
            int count = tag.get_releases ().length;
            if (count > 0) {
                box.append (count_label (count));
            }
            return result_row ("tag", tag.id, tag, box);
        }

        private Gtk.Box centered_label_box (string text) {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                hexpand = true, valign = Gtk.Align.CENTER
            };
            box.append (new Gtk.Label (text) {
                xalign = 0, ellipsize = Pango.EllipsizeMode.END, lines = 2, wrap = true
            });
            return box;
        }

        private static Gtk.Label count_label (int count) {
            var label = new Gtk.Label (count.to_string ()) { valign = Gtk.Align.CENTER };
            label.add_css_class ("dim-label");
            label.add_css_class ("caption");
            return label;
        }

        private Gtk.Widget make_tag_icon (Tag tag, int size) {
            if (tag.icon_type == "emoji") {
                return new Gtk.Label (tag.icon_value) { width_request = size == 28 ? 28 : -1 };
            }
            if (tag.icon_type == "symbolic") {
                var image = new Gtk.Image.from_icon_name (tag.icon_value) {
                    pixel_size = size == 28 ? 20 : size, valign = Gtk.Align.CENTER
                };
                image.set_size_request (size == 28 ? 28 : -1, -1);
                if (tag.color != null) {
                    var provider = new Gtk.CssProvider ();
                    provider.load_from_string ("image { color: %s; }".printf (tag.color));
                    image.get_style_context ().add_provider (provider,
                        Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                }
                return image;
            }
            return TagStyle.create_color_circle (tag.icon_value, size);
        }

        private void on_row_activated (Gtk.ListBox list, Gtk.ListBoxRow row) {
            var result = row as SearchDialogResultRow;
            if (result == null || is_closed || disposed) {
                return;
            }
            switch (result.category_id) {
                case "anime":
                    var meta = (ReleaseMeta) result.item;
                    close_for_navigation ();
                    release_activated (meta);
                    break;
                case "genre":
                    var genre = (Genre) result.item;
                    close_for_navigation ();
                    genre_activated (genre);
                    break;
                case "franchise":
                    var franchise = (Franchise) result.item;
                    close_for_navigation ();
                    franchise_activated (franchise);
                    break;
                case "tag":
                    var tag = (Tag) result.item;
                    close_for_navigation ();
                    tag_activated (tag);
                    break;
            }
        }

        private void rebuild_tabs () {
            string? active = null;
            foreach (var button in tab_buttons) {
                if (button.get_active ()) {
                    active = button.get_data<string> ("kitsune-search-category");
                    break;
                }
            }
            Gtk.Widget? child;
            while ((child = tabs_box.get_first_child ()) != null) {
                tabs_box.remove (child);
            }
            tab_categories = {};
            tab_buttons = {};
            string? first_visible = null;
            bool active_visible = false;
            foreach (var category in SearchResults.ordered_categories (settings)) {
                var button = new Gtk.ToggleButton.with_label (category_label (category));
                button.add_css_class ("pill");
                button.add_css_class ("search-tab");
                button.set_data<string> ("kitsune-search-category", canonical_category (category));
                button.visible = category_count (category) > 0;
                button.toggled.connect (on_tab_toggled);
                tabs_box.append (button);
                tab_categories += category;
                tab_buttons += button;
                if (button.visible) {
                    if (first_visible == null) {
                        first_visible = category;
                    }
                    if (active == category) {
                        active_visible = true;
                    }
                }
            }
            tabs_box.visible = first_visible != null;
            search_row.margin_bottom = first_visible == null ? 10 : 0;
            set_active_tab (active_visible ? active : first_visible);
        }

        private void on_tab_toggled (Gtk.ToggleButton button) {
            if (suppress_tabs || !button.get_active ()) {
                return;
            }
            int position = 0;
            while (position < tab_buttons.length && tab_buttons[position] != button) {
                position++;
            }
            if (position == tab_buttons.length) {
                return;
            }
            string category = tab_categories[position];
            set_active_tab (category);
            for (int index = 0; index < section_categories.length; index++) {
                if (section_categories[index] == category) {
                    var row = section_headers[index];
                    if (row != null) {
                        double x;
                        double y;
                        if (row.translate_coordinates (listbox, 0, 0, out x, out y)) {
                            scrolled.get_vadjustment ().set_value (y);
                        }
                    }
                    break;
                }
            }
        }

        private void set_active_tab (string? category) {
            suppress_tabs = true;
            for (int index = 0; index < tab_buttons.length; index++) {
                tab_buttons[index].set_active (category != null && tab_categories[index] == category);
            }
            suppress_tabs = false;
        }

        private void setup_scroll_tracking () {
            disconnect_scroll ();
            var adjustment = scrolled.get_vadjustment ();
            if (adjustment == null) {
                return;
            }
            scroll_handler = adjustment.value_changed.connect (on_scroll_changed);
            size_handler = adjustment.changed.connect (schedule_more_rows);
            schedule_more_rows ();
        }

        private void on_scroll_changed (Gtk.Adjustment adjustment) {
            schedule_more_rows ();
            if (section_categories.length == 0) {
                return;
            }
            double bottom = adjustment.value + adjustment.page_size;
            string? active = null;
            for (int index = 0; index < section_categories.length; index++) {
                var row = section_headers[index];
                if (row == null) {
                    continue;
                }
                double x;
                double y;
                if (row.translate_coordinates (listbox, 0, 0, out x, out y) && y < bottom) {
                    active = section_categories[index];
                }
            }
            if (active != null) {
                set_active_tab (active);
            }
        }

        private void disconnect_scroll () {
            if (append_idle != 0) {
                Source.remove (append_idle);
                append_idle = 0;
            }
            if (size_handler != 0) {
                scrolled.get_vadjustment ().disconnect (size_handler);
                size_handler = 0;
            }
            if (scroll_handler != 0) {
                var adjustment = scrolled.get_vadjustment ();
                if (adjustment != null) {
                    adjustment.disconnect (scroll_handler);
                }
                scroll_handler = 0;
            }
        }

        private bool on_key_pressed (Gtk.EventControllerKey controller, uint keyval,
                                     uint keycode, Gdk.ModifierType state) {
            if (keyval == Gdk.Key.Escape) {
                close_explicit ();
                return true;
            }
            var focus = get_focus ();
            bool in_entry = focus == search_entry ||
                (focus != null && focus.is_ancestor (search_entry));
            if (!in_entry) {
                if (keyval == Gdk.Key.Left) {
                    switch_tab (-1);
                    return true;
                }
                if (keyval == Gdk.Key.Right) {
                    switch_tab (1);
                    return true;
                }
                if (keyval == Gdk.Key.BackSpace) {
                    string text = search_entry.get_text ();
                    if (text.length > 0) {
                        int last = text.index_of_nth_char (text.char_count () - 1);
                        search_entry.set_text (text.substring (0, last));
                        search_entry.set_position (-1);
                    }
                    focus_search_entry ();
                    return true;
                }
                if (keyval >= 32 && (state & (Gdk.ModifierType.CONTROL_MASK |
                                              Gdk.ModifierType.ALT_MASK)) == 0) {
                    focus_search_entry ();
                    return false;
                }
            }
            return false;
        }

        private void switch_tab (int direction) {
            int[] visible = {};
            int current = -1;
            for (int index = 0; index < tab_buttons.length; index++) {
                if (tab_buttons[index].get_visible ()) {
                    visible += index;
                    if (tab_buttons[index].get_active ()) {
                        current = visible.length - 1;
                    }
                }
            }
            if (visible.length == 0) {
                return;
            }
            int target = current < 0 ? 0 : (current + direction + visible.length) % visible.length;
            tab_buttons[visible[target]].set_active (true);
        }

        private void close_explicit () {
            if (disposed) {
                return;
            }
            closed_by_navigation = false;
            close ();
            is_closed = true;
            cancel_pending ();
            disconnect_settings ();
            disconnect_scroll ();
            clear_content ();
        }

        private void clear_content () {
            suppress_entry = true;
            bool text_changed = search_entry.get_text ().length > 0;
            search_entry.set_text ("");
            suppress_entry = false;
            programmatic_entry_text = text_changed ? "" : null;
            current_query = "";
            current_tags = null;
            local_anime = {};
            results = new SearchResults ();
            refreshed_ids = new GLib.GenericArray<int> ();
            error_banner.revealed = false;
            quick_play_banner.revealed = false;
            clear_rows ();
            rebuild_tabs ();
            stack.set_visible_child_name ("empty");
        }

        private void disconnect_settings () {
            if (settings_changed_handler != 0) {
                settings.disconnect (settings_changed_handler);
                settings_changed_handler = 0;
            }
            if (adult_policy_handler != 0 && adult_policy != null) {
                adult_policy.disconnect (adult_policy_handler);
                adult_policy_handler = 0;
            }
        }

        private void apply_adult_policy () {
            if (adult_policy == null) {
                return;
            }
            for (uint index = 0; index < poster_bindings.length; index++) {
                var binding = poster_bindings.get (index);
                adult_policy.apply_poster (binding.picture, binding.release);
            }
        }

        private void on_closed () {
            is_closed = true;
            cancel_pending ();
            disconnect_settings ();
            disconnect_scroll ();
            if (!closed_by_navigation) {
                clear_content ();
            }
        }
    }
}
