// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class WatchingIndicator : Gtk.Box {
        private const uint[] RECONNECT_DELAYS = {1, 2, 4, 8, 16, 30};

        public RealtimeTransport transport { get; construct; }
        public WatchingCounts? counts { get; private set; }
        protected uint generation = 0;

        private int release_id = -1;
        private uint reconnect_attempt = 0;
        private bool subscribed = false;
        private bool subscribing = false;
        private bool has_subscription = false;
        private bool closed = false;
        private GLib.Cancellable? subscribe_cancellable = null;
        private GLib.Cancellable? reconnect_cancellable = null;
        private ulong counts_handler = 0;
        private ulong disconnected_handler = 0;

        public WatchingIndicator (RealtimeTransport transport) {
            Object (transport: transport, visible: false);
        }

        public async void watch_release (int new_release_id,
            GLib.Object? cancellable = null) throws GLib.Error {
            if (closed || (release_id == new_release_id && (subscribed || subscribing))) {
                return;
            }
            stop_subscription ();
            release_id = new_release_id;
            counts = null;
            reconnect_attempt = 0;
            uint current_generation = generation;
            yield subscribe (current_generation);
        }

        public void close () {
            if (closed) {
                return;
            }
            closed = true;
            stop_subscription ();
        }

        public override void dispose () {
            close ();
            base.dispose ();
        }

        protected void accept_counts (uint source_generation, WatchingCounts new_counts) {
            if (closed || source_generation != generation || !(subscribing || subscribed)) {
                return;
            }
            counts = new_counts;
            reconnect_attempt = 0;
        }

        protected virtual async void wait_for_reconnect (uint seconds,
            GLib.Cancellable cancellable) {
            bool finished = false;
            uint timeout_id = GLib.Timeout.add_seconds (seconds, () => {
                if (!finished) {
                    finished = true;
                    wait_for_reconnect.callback ();
                }
                return GLib.Source.REMOVE;
            });
            ulong cancel_handler = cancellable.cancelled.connect (() => {
                if (!finished) {
                    finished = true;
                    GLib.Source.remove (timeout_id);
                    wait_for_reconnect.callback ();
                }
            });
            yield;
            GLib.SignalHandler.disconnect (cancellable, cancel_handler);
        }

        private async void subscribe (uint source_generation) {
            if (closed || source_generation != generation || release_id < 0) {
                return;
            }
            subscribing = true;
            has_subscription = true;
            attach_handlers (source_generation);
            subscribe_cancellable = new GLib.Cancellable ();
            try {
                yield transport.subscribe_release (release_id, subscribe_cancellable);
                if (closed || source_generation != generation) {
                    return;
                }
                subscribed = true;
                subscribing = false;
            } catch (GLib.Error error) {
                if (source_generation == generation) {
                    detach_handlers ();
                    subscribed = false;
                    subscribing = false;
                    counts = null;
                }
            }
        }

        private async void reconnect (uint source_generation, uint delay) {
            reconnect_cancellable = new GLib.Cancellable ();
            yield wait_for_reconnect (delay, reconnect_cancellable);
            if (closed || source_generation != generation) {
                return;
            }
            yield subscribe (source_generation);
        }

        private void on_disconnected (uint source_generation) {
            if (closed || source_generation != generation || !(subscribing || subscribed)) {
                return;
            }
            if (subscribe_cancellable != null) {
                subscribe_cancellable.cancel ();
                subscribe_cancellable = null;
            }
            detach_handlers ();
            subscribed = false;
            subscribing = false;
            generation++;
            uint current_generation = generation;
            uint delay_index = uint.min (reconnect_attempt, RECONNECT_DELAYS.length - 1);
            reconnect_attempt++;
            reconnect.begin (current_generation, RECONNECT_DELAYS[delay_index]);
        }

        private void attach_handlers (uint source_generation) {
            detach_handlers ();
            var self_reference = GLib.WeakRef (this);
            counts_handler = transport.counts_received.connect ((new_counts) => {
                var self = self_reference.get () as WatchingIndicator;
                if (self != null) {
                    self.accept_counts (source_generation, new_counts);
                }
            });
            disconnected_handler = transport.disconnected.connect (() => {
                var self = self_reference.get () as WatchingIndicator;
                if (self != null) {
                    self.on_disconnected (source_generation);
                }
            });
        }

        private void detach_handlers () {
            if (counts_handler != 0) {
                GLib.SignalHandler.disconnect (transport, counts_handler);
                counts_handler = 0;
            }
            if (disconnected_handler != 0) {
                GLib.SignalHandler.disconnect (transport, disconnected_handler);
                disconnected_handler = 0;
            }
        }

        private void stop_subscription () {
            generation++;
            if (subscribe_cancellable != null) {
                subscribe_cancellable.cancel ();
                subscribe_cancellable = null;
            }
            if (reconnect_cancellable != null) {
                reconnect_cancellable.cancel ();
                reconnect_cancellable = null;
            }
            detach_handlers ();
            subscribed = false;
            subscribing = false;
            counts = null;
            if (has_subscription) {
                has_subscription = false;
                transport.close ();
            }
        }
    }
}
