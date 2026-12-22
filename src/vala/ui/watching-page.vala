// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public interface WatchingPage : Object {
        // Zero until the page can display episode counts.
        public abstract int watching_release_id { get; }
        public abstract void set_watching_counts (WatchingCounts? counts);
    }

    // The visible page owns the presentation. Keep the release channel
    // alive across a push/pop between its episode list and its player.
    internal class WatchingNavigation : Object {
        private Adw.NavigationView navigation;
        private ApiTransport api;
        private WatchingSession session;
        private WatchingPage? page;
        private ulong page_handler;
        private uint pending;
        private bool closed;

        internal WatchingNavigation (Adw.NavigationView navigation, ApiTransport api, RealtimeTransport transport) {
            this.navigation = navigation;
            this.api = api;
            session = new WatchingSession (transport);
            session.notify["counts"].connect (present_snapshot);
            navigation.notify["visible-page"].connect (sync_page);
            navigation.map.connect (sync_page);
            navigation.unmap.connect (detach_page);
            api.notify["offline"].connect (sync_page);
            sync_page ();
        }

        private void detach_page () {
            set_page (null);
            session.stop ();
        }

        private void set_page (WatchingPage? next) {
            if (page == next) {
                return;
            }
            if (page != null) {
                page.disconnect (page_handler);
                page.set_watching_counts (null);
            }
            page = next;
            if (page != null) {
                page_handler = page.notify["watching-release-id"].connect (sync_page);
            }
        }

        private void sync_page () {
            if (closed) {
                return;
            }
            if (!navigation.get_mapped () || api.offline) {
                detach_page ();
                return;
            }
            set_page (navigation.visible_page as WatchingPage);
            int id = page == null ? 0 : page.watching_release_id;
            if (id == session.release_id) {
                present_snapshot ();
                return;
            }
            session.stop ();
            if (id > 0 && pending == 0) {
                // Let layout, navigation and player startup run first.
                pending = Idle.add (subscribe_visible, Priority.LOW);
            }
        }

        private bool subscribe_visible () {
            pending = 0;
            if (!closed && page != null && !api.offline && navigation.get_mapped ()) {
                session.watch_release (page.watching_release_id);
            }
            return Source.REMOVE;
        }

        private void present_snapshot () {
            if (page != null) {
                page.set_watching_counts (page.watching_release_id == session.release_id ? session.counts : null);
            }
        }

        internal void close () {
            if (closed) {
                return;
            }
            closed = true;
            if (pending != 0) {
                Source.remove (pending);
                pending = 0;
            }
            set_page (null);
            session.close ();
        }
    }
}
