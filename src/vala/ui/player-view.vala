// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    [GtkTemplate (ui = "/net/armatik/Kitsune/player_view.ui")]
    public class PlayerView : Adw.NavigationPage, WatchingPage {
        private const string PLAYER_CSS = """
            .player-bg { background: black; }
            window.background.kitsune-video, .kitsune-video .player-bg { background: transparent; }
            .player-shade {
              background: linear-gradient(to bottom,
                alpha(black, 0.5) 0%, alpha(black, 0.08) 18%,
                transparent 30%, transparent 70%,
                alpha(black, 0.08) 82%, alpha(black, 0.6) 100%);
            }
            .player-text { color: white; text-shadow: 0 1px 3px alpha(black, 0.8); }
            .player-play-btn { -gtk-icon-size: 32px; color: white; min-width: 64px; min-height: 64px; padding: 0; border-radius: 50%; background: alpha(white, 0.1); transition: background 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94); }
            .player-play-btn:hover { background: alpha(white, 0.2); }
            .player-center-btn { -gtk-icon-size: 24px; color: white; min-width: 48px; min-height: 48px; padding: 0; border-radius: 50%; background: alpha(white, 0.1); transition: background 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94); }
            .player-center-btn:hover { background: alpha(white, 0.2); }
            .player-shade scale { padding: 0; }
            .player-shade scale trough { background: alpha(white, 0.3); min-height: 4px; margin: 0; padding: 0; }
            .player-shade scale highlight { background: white; min-height: 4px; }
            .player-shade scale fill { background: alpha(white, 0.5); min-height: 4px; }
            .player-shade scale slider { background: white; border: none; min-width: 14px; min-height: 14px; border-radius: 7px; margin: -5px; }
            .player-shade dropdown button { color: white; background: alpha(white, 0.15); transition: background 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94); }
            .player-shade dropdown button:hover { background: alpha(white, 0.25); }
            .player-shade dropdown button:checked { background: alpha(white, 0.3); }
            .player-rotate-btn { color: white; background: alpha(white, 0.15); border: none; transition: background 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94); }
            .player-rotate-btn:hover { background: alpha(white, 0.25); }
        """;
        private static bool css_registered = false;

        [GtkChild] private unowned Gtk.Overlay main_overlay;
        [GtkChild] private unowned Gtk.Picture picture;
        [GtkChild] private unowned Gtk.Overlay controls_box;
        [GtkChild] private unowned Adw.BreakpointBin controls_layout;
        [GtkChild] private unowned Gtk.Box top_bar;
        [GtkChild] private unowned Gtk.Label title_label;
        [GtkChild] private unowned Gtk.Button fullscreen_btn;
        [GtkChild] private unowned Gtk.Box center_controls;
        [GtkChild] private unowned Gtk.Button play_btn;
        [GtkChild] private unowned Gtk.Button prev_btn;
        [GtkChild] private unowned Gtk.Button next_btn;
        [GtkChild] private unowned Gtk.Box bottom_box;
        [GtkChild] private unowned Gtk.Scale progress;
        [GtkChild] private unowned Gtk.Label position_label;
        [GtkChild] private unowned Gtk.Box viewers_slot;
        [GtkChild] private unowned Gtk.Label duration_label;
        [GtkChild] private unowned Gtk.Button volume_btn;
        [GtkChild] private unowned Gtk.Scale volume_scale;
        [GtkChild] private unowned Gtk.DropDown speed_dropdown;
        [GtkChild] private unowned Gtk.Button rotate_btn;
        [GtkChild] private unowned Gtk.DropDown quality_dropdown;
        [GtkChild] private unowned Gtk.Label seek_label;
        [GtkChild] private unowned Gtk.Button skip_btn;
        [GtkChild] private unowned Gtk.Button close_btn;

        public signal void toast_requested (Adw.Toast toast);

        private Release release;
        private Episode episode;
        private WatchingIndicator viewers;
        private WatchingCounts? watching_counts;
        public int watching_release_id {
            get { return Uuid.string_is_valid (episode.id) ? release.id : 0; }
        }
        private Library? library;
        private SyncEngine? sync;
        private uint64 playback_epoch;
        private int playback_uid;
        private GLib.Settings settings;
        private PlayerBackend player;
        public PlayerBackend? player_backend { get { return player; } }
        private Episode[] episodes;
        private int current_idx = -1;
        private bool seeking = false;
        private uint seek_reset_timer = 0;
        private double? skip_target = null;
        private bool controls_visible = true;
        private uint hide_timer = 0;
        private int64 last_motion = 0;
        private double last_mx = -1.0;
        private double last_my = -1.0;
        private bool fullscreen = false;
        private Adw.TimedAnimation? fade_anim = null;
        private int last_duration = 0;
        private double muted_volume = 0.0;
        private bool ignore_quality_change = false;
        private bool ignore_speed_change = false;
        private int save_counter = 0;
        private double seek_accum = 0;
        private double seek_base = 0;
        private uint seek_debounce = 0;
        private DisplayRotator? rotator = null;
        private bool rotate_setting_on = false;
        private double last_known_position = 0.0;
        private double? restore_position = null;
        // A backward save is valid only for the position from which the
        // user chose to rewind or reopen a completed episode.
        private double? rewind_source = null;
        private double? pending_rewind_from = null;
        private bool buffering = false;
        private uint start_idle = 0;
        private bool playback_started = false;
        private bool player_cleaned_up = false;
        private bool eos_handled = false;
        private Adw.Spinner spinner;
        private double[] speeds = { 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.25, 2.5 };
        private string[] available_qualities = {};
        private ulong[] settings_handlers = {};
        private bool rotation_available = false;
#if DARWIN
        private MacOsMediaKeys? media_keys = null;
#endif

        public PlayerView (Release release, Episode episode, Library? library,
                           SyncEngine? sync, GLib.Settings settings,
                           PlayerBackend? backend = null) {
            Object (title: release.name.main);
            this.release = release;
            this.episode = episode;
            viewers = new WatchingIndicator (episode.id, viewers_slot);
            viewers_slot.append (viewers);
            viewers.bind_property ("visible", viewers_slot, "visible", BindingFlags.SYNC_CREATE);
            this.library = library;
            this.sync = sync;
            if (sync != null) {
                playback_epoch = sync.epoch;
                playback_uid = sync.current_uid ();
            }
            this.settings = settings;
#if ANDROID
            this.player = backend;
#else
            try {
                this.player = backend ?? new GstPlayer ();
            } catch (PlayerError e) {
                GLib.critical ("%s", e.message);
                this.player = backend;
            }
#endif
            this.episodes = release.episodes;
            for (int i = 0; i < episodes.length; i++) {
                if (episodes[i].ordinal == episode.ordinal) {
                    current_idx = i;
                    break;
                }
            }
            spinner = new Adw.Spinner ();
            spinner.set_size_request (32, 32);
            if (!css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (PLAYER_CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                css_registered = true;
            }
            controls_layout.notify["current-breakpoint"].connect (setup_title);
            setup_title ();
            setup_paintable ();
            setup_rotation ();
            setup_speed ();
            setup_quality ();
            setup_volume ();
            setup_nav_buttons ();
            setup_input ();
            connect_player_signals ();
#if DARWIN
            setup_media_keys ();
#endif
            close_btn.visible = settings.get_boolean ("player-show-close-button");
            connect_settings ();
            buffering = true;
            play_btn.set_child (spinner);
#if ANDROID
            shown.connect (() => {
                var window = get_root () as Gtk.Window;
                if (window != null) { window.add_css_class ("kitsune-video"); }
            });
            hiding.connect (() => {
                var window = get_root () as Gtk.Window;
                if (window != null) { window.remove_css_class ("kitsune-video"); }
            });
#endif
            map.connect (on_first_map);
        }

        public void set_watching_counts (WatchingCounts? counts) {
            watching_counts = counts;
            viewers.update (counts);
        }

        private void setup_title () {
            string ordinal = episode.ordinal == (int) episode.ordinal
                ? ((int) episode.ordinal).to_string ()
                : episode.ordinal.to_string ();
            // Keep the episode number next to the viewing stats when
            // there is only enough room for part of the title.
            title_label.label = controls_layout.current_breakpoint != null
                ? _("Episode %s — %s").printf (ordinal, release.name.main)
                : _("%s — Episode %s").printf (release.name.main, ordinal);
        }

        private void setup_paintable () {
            if (player != null && player.paintable != null) {
                picture.set_paintable (player.paintable);
            }
        }

        private void setup_rotation () {
            rotate_setting_on = settings.get_boolean ("player-show-rotate-button");
#if ANDROID
            rotation_available = player is AndroidPlayer;
            update_rotate_visibility ();
#else
            rotate_btn.visible = false;
            var reference = GLib.WeakRef (this);
            DisplayRotator.check_available ((available) => {
                var current = reference.get () as PlayerView;
                if (current == null) {
                    return;
                }
                current.rotation_available = available;
                if (available) {
                    current.rotator = new DisplayRotator ();
                }
                current.update_rotate_visibility ();
            });
#endif
        }

        private void update_rotate_visibility () {
            rotate_btn.visible = rotation_available && rotate_setting_on;
        }

        private void connect_settings () {
            settings_handlers += settings.changed["player-show-close-button"].connect (() => {
                close_btn.visible = settings.get_boolean ("player-show-close-button");
            });
            settings_handlers += settings.changed["player-show-rotate-button"].connect (() => {
                rotate_setting_on = settings.get_boolean ("player-show-rotate-button");
                update_rotate_visibility ();
            });
            settings_handlers += settings.changed["preferred-quality"].connect (() => {
                string preferred = settings.get_string ("preferred-quality");
                for (int index = 0; index < available_qualities.length; index++) {
                    if (available_qualities[index] == preferred && quality_dropdown.selected != index) {
                        quality_dropdown.selected = index;
                        break;
                    }
                }
            });
            settings_handlers += settings.changed["volume"].connect (() => {
                double volume = settings.get_double ("volume");
                if (player != null) {
                    player.set_volume (volume);
                }
                update_volume_icon (volume);
                volume_scale.set_value (volume);
            });
        }

        private void connect_player_signals () {
            if (player == null) {
                return;
            }
            player.position_updated.connect (on_position_updated);
            player.state_changed.connect (on_state_changed);
            player.eos.connect (on_eos);
            player.error.connect (on_error);
            player.buffering.connect (on_buffering_signal);
        }

#if DARWIN
        private void setup_media_keys () {
            media_keys = new MacOsMediaKeys ();
            if (!media_keys.available) {
                media_keys = null;
                return;
            }
            media_keys.init (
                () => { player.play (); },
                () => { player.pause (); },
                () => { player.toggle_play_pause (); },
                () => {
                    if (current_idx >= 0 && current_idx < episodes.length - 1) {
                        switch_episode (episodes[current_idx + 1]);
                    }
                },
                () => {
                    if (current_idx > 0) {
                        switch_episode (episodes[current_idx - 1]);
                    }
                },
                (pos) => { player.seek (pos); });
        }

        private void update_now_playing (double position, double duration, bool is_playing) {
            if (media_keys == null) {
                return;
            }
            string ordinal = episode.ordinal == (int) episode.ordinal
                ? ((int) episode.ordinal).to_string ()
                : episode.ordinal.to_string ();
            media_keys.update (release.name.main,
                _("Episode %s").printf (ordinal),
                release.name.english ?? "",
                duration, position, is_playing, release.poster);
        }
#endif

        private void on_first_map () {
            if (playback_started || start_idle != 0) {
                return;
            }
            start_idle = GLib.Idle.add (() => {
                start_idle = 0;
                start_playback ();
                return GLib.Source.REMOVE;
            });
        }

        // The player can outlive logout or account replacement. Even the
        // same UID after a new login must not inherit late backend events.
        private bool current_playback_account () {
            return sync == null || !sync.late_completion (playback_epoch, playback_uid);
        }

        private void start_playback () {
            if (playback_started || !get_mapped ()) {
                return;
            }
            playback_started = true;
            if (player == null) {
                on_error (null, _("Player backend unavailable"));
                return;
            }
            buffering = true;
            play_btn.set_child (spinner);
            string quality = settings.get_string ("preferred-quality");
            string? url = episode.hls_url (quality);
            if (url == null) {
                on_error (player, _("No playable stream for this episode"));
                return;
            }
            if (library != null && current_playback_account ()) {
                double saved = library.positions.get_position (release.id, episode.ordinal);
                rewind_source = saved == -1 ? (double?) saved : null;
                if (saved > 5) {
                    restore_position = saved;
                    seeking = true;
                }
            }
            open_stream (url, false);
            player.set_volume (volume_scale.get_value ());
            schedule_hide ();
#if DARWIN
            update_now_playing (0, 0, true);
#endif
        }

        private void open_stream (string url, bool paused) {
            var positioned = player as PositionedPlayback;
            if (positioned != null) {
                double start = restore_position ?? 0;
                restore_position = null;
                seeking = false;
                last_known_position = start;
                positioned.open_at (url, start, paused);
            } else {
                player.play_uri (url);
            }
        }

        private void reveal_controls () {
            main_overlay.set_cursor (null);
            if (!controls_visible) {
                controls_visible = true;
                animate_controls (1.0);
                controls_box.set_can_target (true);
            }
            schedule_hide ();
        }

        private void hide_controls () {
            if (!controls_visible || player == null || !player.is_playing) {
                return;
            }
            controls_visible = false;
            animate_controls (0.0);
            controls_box.set_can_target (false);
            main_overlay.set_cursor (new Gdk.Cursor.from_name ("none", null));
        }

        private void animate_controls (double target) {
            if (fade_anim != null) {
                fade_anim.skip ();
            }
            var prop = new Adw.PropertyAnimationTarget (controls_box, "opacity");
            fade_anim = new Adw.TimedAnimation (controls_box,
                controls_box.opacity, target, 250, prop);
            fade_anim.play ();
        }

        private void schedule_hide () {
            last_motion = GLib.get_monotonic_time ();
            if (hide_timer != 0) {
                GLib.Source.remove (hide_timer);
            }
            int64 scheduled_at = last_motion;
            hide_timer = GLib.Timeout.add_seconds (2, () => {
                hide_timer = 0;
                if (scheduled_at != last_motion) {
                    return GLib.Source.REMOVE;
                }
                hide_controls ();
                return GLib.Source.REMOVE;
            });
        }

        private void on_motion (double x, double y) {
            double dx = x - last_mx;
            double dy = y - last_my;
            if (dx * dx + dy * dy < 1) {
                return;
            }
            last_mx = x;
            last_my = y;
            reveal_controls ();
        }

        private void on_click_released (int n_press, double x, double y) {
            if (n_press == 2) {
                toggle_fullscreen ();
            } else {
                reveal_controls ();
            }
        }

        private void toggle_fullscreen () {
            var root = get_root () as Gtk.Window;
            if (root == null) {
                return;
            }
            fullscreen = !fullscreen;
            if (fullscreen) {
                root.fullscreen ();
                fullscreen_btn.icon_name = "view-restore-symbolic";
            } else {
                root.unfullscreen ();
                fullscreen_btn.icon_name = "net.armatik.Kitsune.view-fullscreen-symbolic";
            }
        }

        private void on_position_updated (int position, int duration) {
            eos_handled = false;
            if (buffering && player.is_playing) {
                buffering = false;
                play_btn.set_icon_name ("net.armatik.Kitsune.media-playback-pause-symbolic");
            }
            if (restore_position != null && duration > 0) {
                double pos = restore_position;
                restore_position = null;
                do_seek (pos, false);
                return;
            }
            if (!seeking) {
                if (duration > 0) {
                    if (duration != last_duration) {
                        progress.set_range (0, duration);
                        last_duration = duration;
                    }
                    progress.set_value (position);
                }
            }
            if (seek_debounce == 0) {
                last_known_position = position;
            }
            if (!seeking && seek_debounce == 0) {
                position_label.label = fmt_time (position);
            }
            duration_label.label = fmt_time (duration);
            double buffered = player.get_buffered_end ();
            if (buffered > 0) {
                progress.set_fill_level (buffered);
            }
            update_skip_button (position);
#if DARWIN
            update_now_playing (position, duration, player.is_playing);
#endif
            save_counter += 1;
            if (save_counter >= 60) {
                save_counter = 0;
                save_watch_position ();
            }
        }

        private void on_state_changed (string state) {
            if (state == "playing") {
                if (controls_visible && hide_timer == 0) { schedule_hide (); }
                buffering = false;
                play_btn.set_icon_name ("net.armatik.Kitsune.media-playback-pause-symbolic");
            } else if (!buffering) {
                play_btn.set_icon_name ("net.armatik.Kitsune.media-playback-start-symbolic");
                reveal_controls ();
                if (state == "paused") {
                    save_watch_position ();
                }
            }
#if DARWIN
            if (media_keys != null && player != null) {
                if (state == "playing" || state == "paused") {
                    media_keys.update_state (player.get_position (), state == "playing");
                } else if (state == "stopped") {
                    media_keys.clear ();
                }
            }
#endif
        }

        private void on_eos () {
            if (eos_handled) {
                return;
            }
            eos_handled = true;
#if DARWIN
            if (media_keys != null) {
                media_keys.clear ();
            }
#endif
            if (library != null && current_playback_account ()) {
                library.mark_completed (release.id, episode.ordinal, episode.id, release);
            }
            if (current_idx >= 0 && current_idx < episodes.length - 1) {
                switch_episode (episodes[current_idx + 1]);
            } else {
                do_back ();
            }
        }

        private void on_error (PlayerBackend? source, string message) {
            buffering = false;
            play_btn.set_icon_name ("net.armatik.Kitsune.media-playback-start-symbolic");
            play_btn.sensitive = false;
            toast_requested (new Adw.Toast (_("Playback error: %s").printf (
                GLib.Markup.escape_text (message))));
        }

        private void on_buffering_signal (int percent) {
            if (percent < 100) {
                buffering = true;
                play_btn.set_child (spinner);
            } else {
                buffering = false;
                play_btn.set_icon_name (player.is_playing
                    ? "net.armatik.Kitsune.media-playback-pause-symbolic"
                    : "net.armatik.Kitsune.media-playback-start-symbolic");
            }
        }

        private void save_watch_position () {
            if (eos_handled || library == null || player == null || !current_playback_account ()) {
                return;
            }
            double pos = player.get_position ();
            // A flushing seek is asynchronous. A pause can still return the
            // pre-seek position and consume the user's rewind prematurely.
            if (pending_rewind_from != null && pos >= pending_rewind_from) {
                return;
            }
            double dur = player.get_duration ();
            if (dur > 0 && pos > 5 && !WatchPositions.is_completed (pos, dur)) {
                double stored = library.positions.get_position (release.id, episode.ordinal);
                // A background pull can advance or finish this episode
                // without seeking the open player. Do not undo it on pause,
                // the next timer tick or close.
                if ((stored == -1 || stored > pos) && (rewind_source == null || rewind_source != stored)) {
                    return;
                }
                if (library.save_position (release.id, episode.ordinal, pos, episode.id, release)) {
                    rewind_source = null;
                }
            } else if (dur > 0 && WatchPositions.is_completed (pos, dur)) {
                rewind_source = null;
                library.mark_completed (release.id, episode.ordinal, episode.id, release);
            }
        }

        public void save_position_now () {
            save_watch_position ();
        }

        private void cleanup_player () {
            if (!player_cleaned_up && player != null) {
                player_cleaned_up = true;
                player.cleanup ();
            }
        }

        public override void dispose () {
            foreach (var handler in settings_handlers) {
                GLib.SignalHandler.disconnect (settings, handler);
            }
            settings_handlers = {};
            if (start_idle != 0) { GLib.Source.remove (start_idle); start_idle = 0; }
            if (hide_timer != 0) { GLib.Source.remove (hide_timer); hide_timer = 0; }
            if (seek_reset_timer != 0) { GLib.Source.remove (seek_reset_timer); seek_reset_timer = 0; }
            if (seek_debounce != 0) { GLib.Source.remove (seek_debounce); seek_debounce = 0; }
            if (fade_anim != null) { fade_anim.skip (); fade_anim = null; }
            cleanup_player ();
#if DARWIN
            if (media_keys != null) {
                media_keys.clear ();
                media_keys = null;
            }
#endif
            base.dispose ();
        }

        private void do_back () {
            save_watch_position ();
            if (fullscreen) {
                toggle_fullscreen ();
            }
            if (rotator != null && rotator.is_rotated) {
                rotator.restore (null);
            }
            cleanup_player ();
            var nav = get_ancestor (typeof (Adw.NavigationView)) as Adw.NavigationView;
            if (nav != null) {
                nav.pop ();
            }
        }

        [GtkCallback] private void on_back (Gtk.Button button) { do_back (); }
        [GtkCallback] private void on_fullscreen (Gtk.Button button) { toggle_fullscreen (); }
        [GtkCallback] private void on_close (Gtk.Button button) {
            save_watch_position ();
            cleanup_player ();
            var root = get_root () as Gtk.Window;
            if (root != null) {
                root.close ();
            }
        }
        [GtkCallback] private void on_play_pause (Gtk.Button button) {
            if (player != null) {
                player.toggle_play_pause ();
            }
        }
        [GtkCallback] private void on_rotate_clicked (Gtk.Button button) {
#if ANDROID
            var android = player as AndroidPlayer;
            if (android != null) { android.rotate (); }
#else
            if (rotator != null) {
                rotator.toggle (null);
            }
#endif
        }

        public override void unmap () {
            if (fullscreen) {
                var root = get_root () as Gtk.Window;
                if (root != null) {
                    root.unfullscreen ();
                }
            }
            if (hide_timer != 0) { GLib.Source.remove (hide_timer); hide_timer = 0; }
            if (seek_reset_timer != 0) { GLib.Source.remove (seek_reset_timer); seek_reset_timer = 0; }
            if (seek_debounce != 0) { GLib.Source.remove (seek_debounce); seek_debounce = 0; }
            if (fade_anim != null) { fade_anim.skip (); fade_anim = null; }
            save_watch_position ();
            if (sync != null && current_playback_account ()) {
                sync.flush_timecodes (release.id);
            }
#if DARWIN
            if (media_keys != null) {
                media_keys.clear ();
            }
#endif
            base.unmap ();
        }

        private static string fmt_time (int seconds) {
            int s = int.max (0, seconds);
            int m = s / 60;
            s = s % 60;
            int h = m / 60;
            m = m % 60;
            if (h > 0) {
                return "%d:%02d:%02d".printf (h, m, s);
            }
            return "%d:%02d".printf (m, s);
        }

        private void setup_speed () {
            ignore_speed_change = true;
            string[] labels = { "0.5x", "0.75x", "1.0x", "1.25x", "1.5x",
                                "1.75x", "2.0x", "2.25x", "2.5x" };
            speed_dropdown.model = new Gtk.StringList (labels);
            speed_dropdown.selected = 2;
            ignore_speed_change = false;
        }

        private void setup_quality () {
            ignore_quality_change = true;
            var model = new Gtk.StringList (null);
            available_qualities = {};
            if (episode.hls_1080 != null && episode.hls_1080.length > 0) {
                model.append ("1080p");
                available_qualities += "1080";
            }
            if (episode.hls_720 != null && episode.hls_720.length > 0) {
                model.append ("720p");
                available_qualities += "720";
            }
            if (episode.hls_480 != null && episode.hls_480.length > 0) {
                model.append ("480p");
                available_qualities += "480";
            }
            if (available_qualities.length > 1) {
                quality_dropdown.model = model;
                quality_dropdown.visible = true;
                string preferred = settings.get_string ("preferred-quality");
                for (int i = 0; i < available_qualities.length; i++) {
                    if (available_qualities[i] == preferred) {
                        quality_dropdown.selected = i;
                        break;
                    }
                }
            } else {
                quality_dropdown.visible = false;
            }
            ignore_quality_change = false;
        }

        private void setup_volume () {
            double saved = settings.get_double ("volume");
            update_volume_icon (saved);
            volume_scale.set_value (saved);
            var scroll = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL);
            scroll.scroll.connect ((dx, dy) => {
                if (player == null) { return false; }
                double vol = double.max (0.0, double.min (1.0, player.get_volume () - dy * 0.05));
                player.set_volume (vol);
                update_volume_icon (vol);
                volume_scale.set_value (vol);
                if (vol > 0) { settings.set_double ("volume", vol); }
                return true;
            });
            volume_btn.add_controller (scroll);
        }

        private void update_volume_icon (double volume) {
            string name;
            if (volume <= 0) { name = "audio-volume-muted-symbolic"; }
            else if (volume < 0.33) { name = "audio-volume-low-symbolic"; }
            else if (volume < 0.66) { name = "audio-volume-medium-symbolic"; }
            else { name = "net.armatik.Kitsune.audio-volume-high-symbolic"; }
            volume_btn.icon_name = name;
        }

        private void toggle_mute () {
            if (player == null) { return; }
            double vol = player.get_volume ();
            if (vol > 0) {
                muted_volume = vol;
                player.set_volume (0);
                update_volume_icon (0);
                volume_scale.set_value (0);
            } else {
                double restored = muted_volume > 0 ? muted_volume : settings.get_double ("volume");
                if (restored <= 0) { restored = 0.5; }
                player.set_volume (restored);
                update_volume_icon (restored);
                volume_scale.set_value (restored);
            }
        }

        private void setup_nav_buttons () {
            prev_btn.sensitive = current_idx > 0;
            next_btn.sensitive = current_idx >= 0 && current_idx < episodes.length - 1;
        }

        private void switch_episode (Episode next_episode) {
            save_watch_position ();
            restore_position = null;
            pending_rewind_from = null;
            seeking = false;
            if (seek_debounce != 0) {
                GLib.Source.remove (seek_debounce);
                seek_debounce = 0;
            }
            if (seek_reset_timer != 0) {
                GLib.Source.remove (seek_reset_timer);
                seek_reset_timer = 0;
            }
            seek_accum = 0;
            seek_base = 0;
            seek_label.visible = false;
            last_known_position = 0;
            int previous_channel = watching_release_id;
            episode = next_episode;
            viewers.set_episode (episode.id, watching_counts);
            if (previous_channel != watching_release_id) {
                notify_property ("watching-release-id");
            }
            current_idx = -1;
            for (int i = 0; i < episodes.length; i++) {
                if (episodes[i].ordinal == next_episode.ordinal) {
                    current_idx = i;
                    break;
                }
            }
            if (player == null) {
                return;
            }
            play_btn.sensitive = true;
            player.stop ();
            player.reset_pipeline ();
            player.set_rate (speeds[speed_dropdown.selected]);
            setup_paintable ();
            last_duration = 0;
            skip_target = null;
            skip_btn.visible = false;
            progress.set_value (0);
            progress.set_fill_level (0);
            position_label.label = "0:00";
            duration_label.label = "0:00";
            setup_title ();
            setup_quality ();
            playback_started = false;
            start_playback ();
            setup_nav_buttons ();
        }

        private void setup_input () {
            var motion = new Gtk.EventControllerMotion ();
            motion.motion.connect ((x, y) => on_motion (x, y));
            main_overlay.add_controller (motion);
            var ctrl_motion = new Gtk.EventControllerMotion ();
            ctrl_motion.motion.connect ((x, y) => on_motion (x, y));
            controls_box.add_controller (ctrl_motion);

            var click = new Gtk.GestureClick ();
            click.released.connect ((n_press, x, y) => on_click_released (n_press, x, y));
            picture.add_controller (click);

            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            key_ctrl.key_pressed.connect (on_key_pressed);
            main_overlay.add_controller (key_ctrl);
            main_overlay.set_focusable (true);
            realize.connect (() => main_overlay.grab_focus ());

            var seek_scroll = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL);
            seek_scroll.scroll.connect ((dx, dy) => { accumulate_seek (-dy * 5); return true; });
            bottom_box.add_controller (seek_scroll);
            var progress_scroll = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL);
            progress_scroll.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            progress_scroll.scroll.connect ((dx, dy) => { accumulate_seek (-dy * 5); return true; });
            progress.add_controller (progress_scroll);
        }

        private bool on_key_pressed (Gtk.EventControllerKey ctrl, uint keyval, uint keycode,
                                     Gdk.ModifierType state) {
            if (keyval == Gdk.Key.space || keyval == Gdk.Key.k || keyval == Gdk.Key.K) {
                if (player != null) { player.toggle_play_pause (); }
                reveal_controls ();
                return true;
            }
            if (keyval == Gdk.Key.Left) { accumulate_seek (-10); reveal_controls (); return true; }
            if (keyval == Gdk.Key.Right) { accumulate_seek (10); reveal_controls (); return true; }
            if (keyval == Gdk.Key.f || keyval == Gdk.Key.F || keyval == Gdk.Key.F11) {
                toggle_fullscreen ();
                return true;
            }
            if (keyval == Gdk.Key.Escape) {
                if (fullscreen) { toggle_fullscreen (); } else { do_back (); }
                return true;
            }
            if (keyval == Gdk.Key.Up || keyval == Gdk.Key.Down) {
                if (player == null) { return true; }
                double delta = keyval == Gdk.Key.Up ? 0.05 : -0.05;
                double vol = double.max (0.0, double.min (1.0, player.get_volume () + delta));
                player.set_volume (vol);
                update_volume_icon (vol);
                volume_scale.set_value (vol);
                if (keyval == Gdk.Key.Up || vol > 0) { settings.set_double ("volume", vol); }
                reveal_controls ();
                return true;
            }
            if (keyval == Gdk.Key.m || keyval == Gdk.Key.M) {
                toggle_mute ();
                reveal_controls ();
                return true;
            }
            if (keyval == Gdk.Key.greater || keyval == Gdk.Key.bracketright) {
                speed_dropdown.selected = uint.min (speeds.length - 1, speed_dropdown.selected + 1);
                reveal_controls ();
                return true;
            }
            if (keyval == Gdk.Key.less || keyval == Gdk.Key.bracketleft) {
                speed_dropdown.selected = speed_dropdown.selected > 0 ? speed_dropdown.selected - 1 : 0;
                reveal_controls ();
                return true;
            }
            return false;
        }

        private void do_seek (double position, bool user_action = true) {
            pending_rewind_from = null;
            if (user_action && position < last_known_position && library != null && current_playback_account ()) {
                pending_rewind_from = last_known_position;
                rewind_source = library.positions.get_position (release.id, episode.ordinal);
            }
            seeking = true;
            last_known_position = position;
            progress.set_value (position);
            position_label.label = fmt_time ((int) position);
            if (player != null) { player.seek (position); }
            if (seek_reset_timer != 0) { GLib.Source.remove (seek_reset_timer); }
            seek_reset_timer = GLib.Timeout.add (1000, () => {
                seeking = false;
                pending_rewind_from = null;
                seek_reset_timer = 0;
                return GLib.Source.REMOVE;
            });
        }

        private void accumulate_seek (double offset) {
            if (seek_debounce == 0) {
                seek_base = last_known_position;
                seek_accum = 0;
            }
            seek_accum += offset;
            seeking = true;
            double target = double.max (0, seek_base + seek_accum);
            progress.set_value (target);
            position_label.label = fmt_time ((int) target);
            if (seek_accum > 0) {
                seek_label.label = "▶ +%s".printf (fmt_time ((int) seek_accum));
            } else if (seek_accum < 0) {
                seek_label.label = "◀ -%s".printf (fmt_time ((int) (-seek_accum)));
            }
            seek_label.visible = true;
            if (seek_debounce != 0) { GLib.Source.remove (seek_debounce); }
            seek_debounce = GLib.Timeout.add (500, () => {
                seek_debounce = 0;
                seek_label.visible = false;
                double target2 = double.max (0, seek_base + seek_accum);
                seek_accum = 0;
                do_seek (target2);
                return GLib.Source.REMOVE;
            });
        }

        private void update_skip_button (int position) {
            var op = episode.opening;
            var ed = episode.ending;
            if (op != null && op.start <= position && position < op.stop) {
                skip_btn.label = _("Skip Intro");
                skip_btn.visible = true;
                skip_target = op.stop;
            } else if (ed != null && ed.start <= position && position < ed.stop) {
                skip_btn.label = _("Skip Outro");
                skip_btn.visible = true;
                skip_target = ed.stop;
            } else {
                skip_btn.visible = false;
                skip_target = null;
            }
        }

        [GtkCallback] private void on_rewind (Gtk.Button button) { accumulate_seek (-10); }
        [GtkCallback] private void on_forward (Gtk.Button button) { accumulate_seek (10); }
        [GtkCallback] private void on_prev_episode (Gtk.Button button) {
            if (current_idx > 0) {
                switch_episode (episodes[current_idx - 1]);
            }
        }
        [GtkCallback] private void on_next_episode (Gtk.Button button) {
            if (current_idx >= 0 && current_idx < episodes.length - 1) {
                switch_episode (episodes[current_idx + 1]);
            }
        }
        [GtkCallback] private bool on_seek (Gtk.Range range, Gtk.ScrollType scroll, double value) {
            do_seek (value);
            return false;
        }
        [GtkCallback] private void on_volume_toggle (Gtk.Button button) { toggle_mute (); }
        [GtkCallback] private bool on_volume_change (Gtk.Range range, Gtk.ScrollType scroll, double value) {
            double vol = double.max (0.0, double.min (1.0, value));
            if (player != null) { player.set_volume (vol); }
            update_volume_icon (vol);
            if (vol > 0) { settings.set_double ("volume", vol); }
            return false;
        }
        [GtkCallback] private void on_speed_changed (GLib.Object object, GLib.ParamSpec pspec) {
            if (ignore_speed_change) { return; }
            uint idx = speed_dropdown.selected;
            if (idx < speeds.length && player != null) {
                player.set_rate (speeds[idx]);
            }
        }
        [GtkCallback] private void on_quality_changed (GLib.Object object, GLib.ParamSpec pspec) {
            if (ignore_quality_change) { return; }
            uint idx = quality_dropdown.selected;
            if (idx >= available_qualities.length) { return; }
            string quality = available_qualities[idx];
            settings.set_string ("preferred-quality", quality);
            if (player == null) { return; }
            string? url = episode.hls_url (quality);
            if (url == null) { return; }
            bool paused = !buffering && !player.is_playing;
            restore_position = player.get_position ();
            buffering = true;
            play_btn.sensitive = true;
            play_btn.set_child (spinner);
            seeking = true;
            open_stream (url, paused);
        }
        [GtkCallback] private void on_skip (Gtk.Button button) {
            if (skip_target != null) {
                double target = skip_target;
                skip_target = null;
                skip_btn.visible = false;
                do_seek (target);
            }
        }
    }
}
