// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class HomeView : Gtk.Box, RefreshableView {
        public signal void release_activated (Release release);
        public signal void episode_activated (Release release, Episode episode);
        public signal void catalog_requested ();
        public signal void toast_requested (string message);

        private ApiClient client;
        private Library library;
        private ImageLoader loader;
        private GLib.Settings? prefs;
        private HomeLibrary profile;
        private HomeCarousel carousel;
        private HomeAgenda agenda;
        private HomeShelf latest;
        private HomeShelf videos;
        private HomeShelf recommended;
        private Gtk.Box content;
        private HomeTop top;
        private HomeBlock banner_block;
        private HomeBlock agenda_block;
        private HomeBlock latest_block;
        private HomeBlock videos_block;
        private HomeBlock recommended_block;
        private int slide_requests;
        private bool promotions_ready;
        private Gtk.ScrolledWindow scroll;
        private Adw.Spinner spinner;
        private Adw.Banner retry;
        private HomeSchedule? schedule;
        private HomePromotion[] promotions = {};
        private Release[] releases = {};
        private HashTable<int,Release> featured = new HashTable<int,Release> (direct_hash, direct_equal);
        private Cancellable? request;
        private Cancellable? history;
        private Cancellable? playing;
        private Cancellable? recommendations;
        private int seed = -1;
        private int shown_seed = -1;
        private GenericArray<HomeActivity>? recent;
        private string seed_title = "";
        private int pending;
        private bool failed;
        private bool loaded;
        private bool narrow;
        private bool stacked;
        private uint update_id;
        private uint layout_id;
        private int64 refreshed;
        private static bool styled;

        public HomeView (ApiClient client, ImageLoader loader, Library library, GLib.Settings? settings) {
            Object (orientation: Gtk.Orientation.VERTICAL);
            this.client = client;
            this.loader = loader;
            this.library = library;
            prefs = settings;
            if (!styled) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string ("""
                    .home-image { opacity: 0; transition: opacity 210ms ease-out; }
                    .home-image.loaded { opacity: 1; }
                    .home-button { padding: 0; border-radius: 12px; }
                    .home-button.card-hover-cell { padding: 6px; background: none; }
                    .home-agenda-preview > .home-button { border-radius: 0; }
                    .home-button.home-detail { padding: 12px; }
                    .agenda-poster { min-width: 90px; min-height: 126px; }
                    .compact-agenda .agenda-poster { min-width: 66px; min-height: 92px; }
                    .compact-agenda .home-detail { padding: 10px 8px; }
                    .compact-agenda .rating-summary-button { padding: 4px 6px; }
                    .home-rail { min-width: 32px; min-height: 8px; margin: -8px -16px 0; }
                    .home-rail .card-ambilight { filter: blur(9px) saturate(1.6) brightness(1.1); transform: translateY(2px) scale(1.015); }
                    .home-caption { min-height: 3.9em; }
                    .home-video-play {
                        min-width: 32px; min-height: 32px; border-radius: 50%;
                        background: rgba(0,0,0,0.65); color: white;
                    }
                    .home-video-caption { min-height: 2.6em; }
                    .home-art { border-radius: 12px; background: alpha(currentColor,0.07); }
                    .home-button:hover .home-art { box-shadow: 0 4px 12px alpha(black,0.16); }
                    .home-button:active .home-art { box-shadow: none; }
                """);
                Gtk.StyleContext.add_provider_for_display (Gdk.Display.get_default (), provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                styled = true;
            }
            retry = new Adw.Banner (_("Some sections could not be loaded.")) { button_label = _("Retry") };
            retry.button_clicked.connect (refresh);
            append (retry);
            content = new Gtk.Box (Gtk.Orientation.VERTICAL, 24) { margin_top = 16, margin_bottom = 24 };
            carousel = new HomeCarousel (loader, settings);
            carousel.play.connect (play);
            carousel.open_release.connect (open_featured);
            carousel.catalog_requested.connect (on_catalog);
            banner_block = new HomeBlock (carousel, HomeBlockKind.BANNER) { valign = Gtk.Align.START };
            top = new HomeTop (banner_block);
            agenda = new HomeAgenda (loader);
            agenda.activated.connect (on_action);
            agenda.play_episode.connect (play);
            agenda_block = new HomeBlock (agenda, HomeBlockKind.SCHEDULE);
            top.set_side (agenda_block);
            content.append (top);
            latest = shelf (_("New episodes"));
            videos = shelf (_("Videos from the AniLiberty team"), true);
            recommended = shelf (_("You might like"));
            latest_block = new HomeBlock (latest, HomeBlockKind.RELEASES);
            videos_block = new HomeBlock (videos, HomeBlockKind.VIDEOS);
            recommended_block = new HomeBlock (recommended, HomeBlockKind.RECOMMENDATIONS);
            content.append (latest_block);
            content.append (videos_block);
            content.append (recommended_block);
            scroll = new Gtk.ScrolledWindow () {
                vexpand = true, hscrollbar_policy = Gtk.PolicyType.NEVER,
                child = new Adw.Clamp () { maximum_size = 1250, tightening_threshold = 900, child = content }
            };
            scroll.hadjustment.changed.connect (queue_layout);
            var overlay = new Gtk.Overlay () { child = scroll, vexpand = true };
            spinner = new Adw.Spinner () { visible = false, width_request = 32, height_request = 32,
                halign = Gtk.Align.CENTER, valign = Gtk.Align.CENTER, can_target = false };
            overlay.add_overlay (spinner);
            append (overlay);
            library.tags_changed.connect (queue_update);
            library.positions_changed.connect (queue_update);
            library.rating_history.changed.connect (queue_update);
            client.transport.notify["token-generation"].connect (reset_feed);
            if (prefs != null) prefs.changed[AdultContentPolicy.SETTINGS_KEY].connect (reset_feed);
            map.connect (on_map);
            unmap.connect (stop);
            set_narrow (false);
        }

        private HomeShelf shelf (string title, bool video = false) {
            var widget = new HomeShelf (title, video);
            widget.activated.connect (on_action);
            return widget;
        }

        public void set_narrow (bool value) {
            narrow = value;
            if (!get_mapped ()) {
                if (layout_id != 0) Source.remove (layout_id);
                layout ();
            } else queue_layout ();
        }

        private void queue_layout () {
            if (layout_id == 0) layout_id = Idle.add (layout);
        }

        private bool layout () {
            layout_id = 0;
            int width = (int) scroll.hadjustment.page_size;
            bool small = narrow || (width > 0 && width <= 780);
            content.margin_start = content.margin_end = small ? 16 : 30;
            carousel.set_narrow (small);
            banner_block.set_compact (small);
            if (small != stacked) {
                stacked = small;
                if (small) {
                    top.set_side (null);
                    content.insert_child_after (agenda_block, latest_block);
                } else {
                    content.remove (agenda_block);
                    top.set_side (agenda_block);
                }
            }
            return Source.REMOVE;
        }

        private void on_catalog () {
            catalog_requested ();
        }

        private void on_map () {
            if (!loaded || get_monotonic_time () - refreshed > 5 * 60 * TimeSpan.SECOND) refresh ();
            else queue_update ();
        }

        private void stop () {
            if (pending > 0) loaded = false;
            request?.cancel ();
            history?.cancel ();
            recent = null;
            playing?.cancel ();
            if (recommendations != null) {
                recommendations.cancel ();
                recommendations = null;
                seed = -1;
            }
            if (update_id != 0) {
                Source.remove (update_id);
                update_id = 0;
            }
            playing = null;
            spinner.visible = false;
        }

        private void reset_feed () {
            stop ();
            seed = -1;
            loaded = false;
            shown_seed = -1;
            schedule = null;
            releases = {};
            promotions = {};
            latest.reset ();
            recommended.reset ();
            videos.reset ();
            featured.remove_all ();
            agenda.clear ();
            banner_block.reset ();
            agenda_block.reset ();
            latest_block.reset ();
            videos_block.reset ();
            recommended_block.reset ();
            if (get_mapped ()) refresh ();
        }

        private void queue_update () {
            if (update_id == 0 && get_mapped ()) {
                update_id = Timeout.add (100, update_library);
            }
        }

        private bool update_library () {
            update_id = 0;
            read_library ();
            if (schedule != null) agenda.update (schedule, profile);
            return Source.REMOVE;
        }

        private void read_library () {
            profile = new HomeLibrary (library, prefs != null && prefs.get_boolean (AdultContentPolicy.SETTINGS_KEY));
            history?.cancel ();
            history = new Cancellable ();
            recent = null;
            load_history.begin (history);
        }

        public void refresh () {
            stop ();
            request = new Cancellable ();
            retry.revealed = false;
            pending = 4;
            slide_requests = 3;
            promotions_ready = false;
            failed = false;
            seed = -1;
            read_library ();
            load_schedule.begin (request);
            load_latest.begin (request);
            load_promotions.begin (request);
            load_videos.begin (request);
        }

        private void complete (Cancellable cancel, Error? error = null) {
            if (cancel.is_cancelled ()) return;
            if (error != null) {
                debug ("Home feed: %s", error.message);
                failed = true;
            }
            if (--pending == 0) {
                loaded = true;
                refreshed = get_monotonic_time ();
                spinner.visible = playing != null;
                retry.revealed = failed;
            }
        }

        private void slide_response (Cancellable cancel, Error? error = null, bool promo = false) {
            if (cancel.is_cancelled ()) return;
            slide_requests--;
            if (promo) promotions_ready = true;
            // Without history, schedule and latest cannot contribute a slide.
            if (recent != null && (recent.length == 0 ? promo : slide_requests == 0)) {
                history?.cancel ();
                history = new Cancellable ();
                build_slides.begin (recent, history);
            }
            complete (cancel, error);
        }

        private async void load_schedule (Cancellable cancel) {
            try {
                var result = yield client.get_home_schedule (cancel);
                if (cancel.is_cancelled ()) return;
                schedule = result;
                finish_schedule (cancel);
            } catch (ApiError e) { finish_schedule (cancel, e); }
        }

        private void finish_schedule (Cancellable cancel, Error? error = null) {
            if (cancel.is_cancelled ()) return;
            agenda.update (schedule, profile);
            agenda_block.finish ();
            slide_response (cancel, error);
        }

        private async void load_latest (Cancellable cancel) {
            try {
                var result = yield client.get_home_latest (cancel);
                if (cancel.is_cancelled ()) return;
                releases = result;
                display_releases (latest, releases, true);
                latest_block.finish (latest.has_cards);
                slide_response (cancel);
            } catch (ApiError e) {
                if (!cancel.is_cancelled ()) latest_block.finish (latest.has_cards);
                slide_response (cancel, e);
            }
        }

        private async void load_promotions (Cancellable cancel) {
            try {
                var result = yield client.get_home_promotions (cancel);
                if (cancel.is_cancelled ()) return;
                promotions = result;
                slide_response (cancel, null, true);
            } catch (ApiError e) { slide_response (cancel, e, true); }
        }

        private async void load_videos (Cancellable cancel) {
            try {
                var result = yield client.get_home_videos (cancel);
                if (cancel.is_cancelled ()) return;
                videos.reset ();
                foreach (var video in result) {
                    var button = new HomeButton (loader, null, video.image);
                    button.url = video.url;
                    button.art.show_play_icon ();
                    videos.add_card (button, video.title);
                }
                videos_block.finish (videos.has_cards);
                complete (cancel);
            } catch (ApiError e) {
                if (!cancel.is_cancelled ()) videos_block.finish (videos.has_cards);
                complete (cancel, e);
            }
        }

        private async void load_suggestions (int id, Cancellable cancel) {
            try {
                var result = yield client.get_home_recommendations (id, cancel);
                if (cancel.is_cancelled ()) return;
                display_releases (recommended, result, false);
                shown_seed = id;
                recommended_block.finish (recommended.has_cards);
                recommendations = null;
            } catch (ApiError e) {
                if (!cancel.is_cancelled ()) {
                    recommendations = null;
                    recommended_block.finish (recommended.has_cards);
                    failed = retry.revealed = true;
                }
            }
        }

        private void display_releases (HomeShelf shelf, Release[] items, bool fresh) {
            shelf.reset (!fresh && seed_title != "" ? _("Based on “%s”").printf (seed_title) : "");
            foreach (var release in items) {
                if (!profile.allowed (release) || (!fresh && release.id == seed)) continue;
                var card = new HomeButton (loader, release, release.poster_preview);
                string info = release.year > 0 ? release.year.to_string () : "";
                if (fresh && release.episodes.length > 0) {
                    card.ordinal = release.episodes[0].ordinal;
                    info = _("Episode %s").printf (EpisodeFlows.format_ordinal (card.ordinal));
                }
                shelf.add_card (card, release.name.main, info);
            }
        }

        private double published (int id) {
            foreach (var release in releases) {
                if (release.id == id && release.episodes.length > 0) return release.episodes[0].ordinal;
            }
            if (schedule != null) {
                foreach (var entry in schedule.today) if (entry.release.id == id) return entry.published;
                foreach (var entry in schedule.yesterday) if (entry.release.id == id) return entry.published;
            }
            return 0;
        }

        private async void load_history (Cancellable cancel) {
            var job = new HomeHistory (library);
            try {
                yield job.run (cancel);
            } catch (Error e) {
                if (cancel.is_cancelled ()) return;
                debug ("Home history: %s", e.message);
            }
            if (cancel.is_cancelled ()) return;
            recent = job.result;
            Release? source = null;
            for (int i = 0; i < recent.length; i++) {
                var summary = library.search_index.summary (recent[i].id);
                if (summary != null && profile.allowed (summary)) {
                    source = summary;
                    break;
                }
            }
            int id = source == null ? 0 : source.id;
            if (id != seed) {
                recommendations?.cancel ();
                if (shown_seed != id) {
                    recommended.reset ();
                    recommended_block.reset ();
                }
                recommendations = new Cancellable ();
                seed = id;
                seed_title = source == null ? "" : source.name.main;
                load_suggestions.begin (id, recommendations);
            }
            if (promotions_ready || recent.length > 0) {
                yield build_slides (recent, cancel);
            }
        }

        private async void build_slides (GenericArray<HomeActivity> recent, Cancellable cancel) {
            var titles = new HashTable<int,Release> (direct_hash, direct_equal);
            HomeSlide? resume = null;
            HomeSlide? fresh = null;
            HomeSlide? revisit = null;
            for (int i = 0; i < recent.length; i++) {
                var item = recent[i];
                if (resume != null && item.position > 0) continue;
                if (item.position == 0 && fresh != null && revisit != null) break;
                double last = published (item.id);
                if (item.position == 0) {
                    if (last == item.completed + 1) {
                        if (fresh != null) continue;
                    } else {
                        if (revisit != null) continue;
                        var episodes = library.search_index.get_episodes (item.id);
                        bool has_next = false;
                        if (episodes != null) {
                            foreach (var episode in episodes) {
                                if (episode.ordinal > item.completed && episode.ordinal <= item.completed + 1) {
                                    has_next = true;
                                    break;
                                }
                            }
                        }
                        if (!has_next) continue;
                    }
                }
                var summary = library.search_index.summary (item.id);
                if (summary == null || !profile.allowed (summary)) continue;
                var data = yield library.release_cache.get_async (item.id, cancel);
                if (cancel.is_cancelled ()) return;
                if (data == null) continue;
                try {
                    var release = new Release.from_json (data);
                    if (release.id != item.id) continue;
                    var slide = profile.candidate (item, release, last);
                    if (slide == null) continue;
                    titles[release.id] = release;
                    if (slide.progress > 0 || slide.ordinal == item.ordinal) {
                        if (resume == null) resume = slide;
                    } else if (slide.ordinal == last) {
                        if (fresh == null) fresh = slide;
                    } else if (revisit == null) revisit = slide;
                    if (resume != null && fresh != null && revisit != null) break;
                } catch (CoreError e) { continue; }
            }
            if (cancel.is_cancelled ()) return;
            HomeSlide[] slides = {};
            if (resume != null) slides += resume;
            if (fresh != null) slides += fresh;
            if (revisit != null) slides += revisit;
            foreach (var promo in promotions) {
                var release = promo.release;
                if (release == null || !profile.allowed (release) || titles.contains (release.id) || promo.image == "") continue;
                var slide = new HomeSlide ();
                slide.heading = _("AniLiberty picks");
                slide.title = promo.title;
                slide.release_id = release.id;
                slide.image = promo.image;
                slide.action = _("Open title");
                titles[release.id] = release;
                slides += slide;
                break;
            }
            if (slides.length > 0 || slide_requests == 0 || (recent.length == 0 && promotions_ready)) {
                featured = titles;
                carousel.set_slides (slides);
                banner_block.finish ();
            }
        }

        private void open_featured (int id) {
            if (featured.contains (id)) release_activated (featured[id]);
        }

        private void on_action (HomeButton button) {
            if (button.url != null) {
                Browser.open.begin (this, button.url);
            } else if (button.ordinal > 0) play (button.release.id, button.ordinal);
            else release_activated (button.release);
        }

        private void play (int id, double ordinal) {
            playing?.cancel ();
            playing = new Cancellable ();
            spinner.visible = true;
            resolve_episode.begin (id, ordinal, playing);
        }

        private async void resolve_episode (int id, double ordinal, Cancellable cancel) {
            var cache = library.release_cache;
            var generation = cache.generation;
            try {
                var document = yield client.get_release_document (id.to_string (), cancel);
                if (cancel.is_cancelled ()) return;
                var release = new Release.from_json (document.root);
                if (release.id != id || !profile.allowed (release)) {
                    throw new ApiError.DECODE ("Unexpected home release");
                }
                Episode? selected = null;
                foreach (var episode in release.episodes) {
                    if (episode.ordinal == ordinal && episode.hls_url () != null) {
                        selected = episode;
                        break;
                    }
                }
                playing = null;
                spinner.visible = false;
                if (selected == null) {
                    release_activated (release);
                    return;
                }
                // A direct play bypasses ReleaseView. Keep the public document
                // for resume even after the player covers this page.
                if (cache.generation == generation) save_release.begin (cache, id, document);
                episode_activated (release, selected);
            } catch (Error error) {
                if (!cancel.is_cancelled ()) {
                    playing = null;
                    spinner.visible = false;
                    toast_requested (_("Could not load episode"));
                }
            }
        }

        private static async void save_release (ReleaseCache cache, int id, ReleaseDocument document) {
            try {
                yield cache.save_async (id, document);
            } catch (Error error) {
                debug ("Home release cache: %s", error.message);
            }
        }

        public override void dispose () {
            stop ();
            if (layout_id != 0) {
                Source.remove (layout_id);
                layout_id = 0;
            }
            base.dispose ();
        }
    }
}
