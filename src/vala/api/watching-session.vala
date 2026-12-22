// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // One release channel serves the episode list, grid and player. Each
    // notification is a complete snapshot, never a delta or local history.
    public class WatchingSession : Object {
        private const uint[] BACKOFF = { 1, 2, 4, 8, 16, 30 };

        public RealtimeTransport transport { get; construct; }
        public WatchingCounts? counts { get; private set; }
        public int release_id { get; private set; }
        protected uint generation;

        private Cancellable? connection;
        private ulong counts_handler;
        private ulong disconnected_handler;
        private ulong rejected_handler;
        private Source? retry_source;
        private uint attempt;
        private bool closed;

        public WatchingSession (RealtimeTransport transport) {
            Object (transport: transport);
        }

        public void watch_release (int id) {
            // Switching layouts and entering the player must not start
            // another socket or bypass an existing backoff for this release.
            if (closed || release_id == id) {
                return;
            }
            stop ();
            if (id > 0) {
                release_id = id;
                subscribe (this);
            }
        }

        public void stop () {
            if (release_id == 0) {
                return;
            }
            if (retry_source != null) {
                retry_source.destroy ();
                retry_source = null;
            }
            detach ();
            transport.close ();
            release_id = 0;
            attempt = 0;
            counts = null;
        }

        public void close () {
            closed = true;
            stop ();
        }

        public override void dispose () {
            close ();
            base.dispose ();
        }

        private void detach () {
            generation++;
            if (counts_handler != 0) {
                transport.disconnect (counts_handler);
                counts_handler = 0;
            }
            if (disconnected_handler != 0) {
                transport.disconnect (disconnected_handler);
                disconnected_handler = 0;
            }
            if (rejected_handler != 0) {
                transport.disconnect (rejected_handler);
                rejected_handler = 0;
            }
            var cancel = (owned) connection;
            if (cancel != null) {
                cancel.cancel ();
            }
        }

        protected void accept_counts (uint source_generation, WatchingCounts snapshot) {
            if (generation == source_generation && connection != null) {
                attempt = 0;
                counts = snapshot;
            }
        }

        private static void subscribe (WatchingSession session) {
            uint current = session.generation;
            var reference = WeakRef (session);
            var transport = session.transport;
            session.connection = new Cancellable ();
            session.counts_handler = transport.counts_received.connect ((snapshot) => {
                var target = reference.get () as WatchingSession;
                if (target != null) {
                    target.accept_counts (current, snapshot);
                }
            });
            session.disconnected_handler = transport.disconnected.connect (() => {
                var target = reference.get () as WatchingSession;
                if (target != null && target.generation == current) {
                    target.connection_lost (true);
                }
            });
            session.rejected_handler = transport.subscription_rejected.connect (() => {
                var target = reference.get () as WatchingSession;
                if (target != null && target.generation == current) {
                    target.connection_lost (false);
                }
            });
            transport.subscribe_release.begin (session.release_id, session.connection, (source, result) => {
                try {
                    ((RealtimeTransport) source).subscribe_release.end (result);
                } catch (Error error) {
                    var target = reference.get () as WatchingSession;
                    if (target != null && target.generation == current) {
                        target.connection_lost (error is ApiError.TIMEOUT || error is ApiError.TRANSPORT ||
                            error is ApiError.DNS || error is ApiError.HTTP_SERVER || error is ApiError.RATE_LIMIT);
                    }
                }
            });
        }

        private void connection_lost (bool retry) {
            detach ();
            if (retry) {
                var delay = BACKOFF[uint.min (attempt, BACKOFF.length - 1)];
                attempt = uint.min (attempt + 1, BACKOFF.length - 1);
                schedule_retry (uint.max (delay, transport.retry_after_seconds ()),
                    retry_callback (this, generation));
            }
            counts = null;
        }

        private static SourceFunc retry_callback (WatchingSession session, uint current) {
            var reference = WeakRef (session);
            return () => {
                var target = reference.get () as WatchingSession;
                if (target != null && target.generation == current) {
                    target.retry_source = null;
                    subscribe (target);
                }
                return Source.REMOVE;
            };
        }

        protected virtual void schedule_retry (uint seconds, owned SourceFunc retry) {
            retry_source = new TimeoutSource.seconds (seconds);
            retry_source.set_callback ((owned) retry);
            retry_source.attach (MainContext.ref_thread_default ());
        }
    }
}
