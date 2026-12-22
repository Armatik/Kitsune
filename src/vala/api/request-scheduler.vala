// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // All list mutations happen on the main context. Soup remains responsible
    // for asynchronous I/O. Reserve two connections for foreground work.
    public class RequestScheduler : Object {
        public const int LIMIT = 6;
        public const int BACKGROUND_LIMIT = 4;
        private unowned ApiTransport transport;
        private GenericArray<RequestState> jobs = new GenericArray<RequestState> ();
        private uint pump_source;
        // Monotonic microseconds. Allow the initial pool to fill, then
        // replenish one GET at a time even when responses are very fast.
        private const int BASE_INTERVAL = 75000;
        private int background_interval = BASE_INTERVAL;
        private int64 background_due;
        private uint background_timer;
        private bool closed;
        private uint64 revision;
        public uint active { get; private set; }
        public uint queued { get { return jobs.length - active; } }
        public uint64 dispatched { get; private set; }
        public uint64 shared { get; private set; }
        public int64 last_duration_ms { get; private set; }

        internal RequestScheduler (ApiTransport transport) {
            this.transport = transport;
        }

        private RequestState subscribe (string method, string path, Json.Node? body,
                                        RequestPriority priority, bool mutation, RequestIdentity identity) {
            if (mutation) {
                revision++;
            }
            if (method == "GET" && body == null && !mutation) {
                for (uint i = 0; i < jobs.length; i++) {
                    var existing = jobs.get (i);
                    if (existing.identity == identity && existing.method == method &&
                        existing.body == null && existing.path == path &&
                        existing.revision == revision && existing.generation == transport.token_generation &&
                        !existing.child.is_cancelled ()) {
                        if (priority == RequestPriority.INTERACTIVE) {
                            existing.priority = priority;
                        }
                        // Publish the subscription before notifying observers:
                        // one of them can synchronously cancel the first owner.
                        existing.subscribers++;
                        shared++;
                        return existing;
                    }
                }
            }
            var job = new RequestState (method, path, body, priority, mutation, identity,
                transport.token_generation, revision);
            job.subscribers = 1;
            jobs.add (job);
            return job;
        }

        internal async ApiResponse request (string method, string path, Json.Node? body,
                                            GLib.Object? caller, RequestPriority priority,
                                            bool mutation, RequestIdentity identity = RequestIdentity.SESSION) throws ApiError {
            var cancel = caller as Cancellable;
            if (closed || (cancel != null && cancel.is_cancelled ())) {
                throw new ApiError.CANCELLED ("Request cancelled");
            }
            var job = subscribe (method, path, body, priority, mutation, identity);
            // A synchronous metrics observer can close the transport while
            // subscribe() is notifying that it shared an existing job.
            if (closed) {
                job.subscribers--;
                throw new ApiError.CANCELLED ("Transport closed");
            }
            bool detached = false;
            CancellableSource? source = null;
            ulong cancel_handler = 0;
            if (cancel != null) {
                // A retry can start synchronously from the same UI callback.
                // Detach every cancelled subscriber immediately, including
                // when several callers cancel before the next main-loop turn.
                // Cross-thread cancellations are handled by the source.
                var thread = Thread.self<void*> ();
                cancel_handler = cancel.cancelled.connect (() => {
                    if (Thread.self<void*> () == thread && !detached) {
                        detached = true;
                        if (--job.subscribers == 0) {
                            job.child.cancel ();
                        }
                    }
                });
                source = new CancellableSource (cancel);
                source.set_priority (Priority.HIGH);
                source.set_callback (() => {
                    request.callback ();
                    return Source.REMOVE;
                });
                source.attach (MainContext.ref_thread_default ());
            }
            ulong handler = job.finished.connect (() => { request.callback (); });
            schedule ();
            yield;
            if (source != null) {
                source.destroy ();
                SignalHandler.disconnect (cancel, cancel_handler);
            }
            SignalHandler.disconnect (job, handler);
            if (!detached) {
                job.subscribers--;
            }
            if (job.subscribers == 0 && job.response == null && job.error == null) {
                job.child.cancel ();
                if (!job.started) {
                    jobs.remove (job);
                }
            }
            if (closed || (cancel != null && cancel.is_cancelled ())) {
                throw new ApiError.CANCELLED ("Request cancelled");
            }
            // The token-rejection contract reports 401/403 against the
            // captured generation. Drop every other stale result or error.
            if (job.generation != transport.token_generation && !(job.error is ApiError.AUTHORIZATION)) {
                throw new ApiError.CANCELLED ("Session changed");
            }
            if (job.error != null) {
                throw job.error;
            }
            return job.response;
        }

        private bool wait_for_background (RequestState job) {
            if (job.priority != RequestPriority.BACKGROUND || job.method != "GET" ||
                job.child.is_cancelled () || job.generation != transport.token_generation ||
                transport.retry_after_seconds > 0) {
                // Ineligible jobs must still reach check_dispatch promptly.
                return false;
            }
            int64 now = get_monotonic_time ();
            int burst = background_interval == BASE_INTERVAL ? BACKGROUND_LIMIT - 1 : 0;
            int64 wait = background_due - now - burst * background_interval;
            if (wait <= 0) {
                background_due = int64.max (now, background_due) + background_interval;
                return false;
            }
            // Keep the idle pump available for foreground arrivals and
            // interactive subscribers promoting an already queued GET.
            if (background_timer == 0) {
                background_timer = Timeout.add ((uint) ((wait + 999) / 1000), () => {
                    background_timer = 0;
                    schedule ();
                    return Source.REMOVE;
                });
            }
            return true;
        }

        private void schedule () {
            if (pump_source != 0 || closed || queued == 0) {
                return;
            }
            pump_source = Idle.add (() => {
                pump_source = 0;
                while (active < LIMIT && !closed) {
                    RequestState? next = null;
                    for (uint i = 0; i < jobs.length; i++) {
                        var job = jobs.get (i);
                        if (job.started) {
                            continue;
                        }
                        if (job.priority == RequestPriority.INTERACTIVE) {
                            next = job;
                            break;
                        }
                        if (next == null && active < BACKGROUND_LIMIT) {
                            next = job;
                        }
                    }
                    if (next == null || wait_for_background (next)) {
                        break;
                    }
                    next.started = true;
                    active++;
                    execute.begin (next);
                }
                return Source.REMOVE;
            }, Priority.DEFAULT);
        }

        private void check_dispatch (ApiTransport owner, RequestState job) throws ApiError {
            if (closed || job.child.is_cancelled () || job.generation != owner.token_generation) {
                throw new ApiError.CANCELLED ("Session changed");
            }
            if (owner.retry_after_seconds > 0) {
                throw new ApiError.RATE_LIMIT ("API rate limit");
            }
            if (job.mutation && owner.account_pending) {
                throw new ApiError.CANCELLED ("Account ownership has not been verified");
            }
            if (job.mutation && owner.offline) {
                throw new ApiError.TRANSPORT ("Account changes unavailable offline");
            }
        }

        private async void execute (RequestState job) {
            var owner = transport;
            int64 start = get_monotonic_time ();
            try {
                check_dispatch (owner, job);
                dispatched++;
                // A synchronous notify::dispatched observer can change the
                // session or close the transport before credentials are read.
                check_dispatch (owner, job);
                job.response = yield owner.perform_request (job);
                if (job.priority == RequestPriority.BACKGROUND && job.method == "GET" &&
                    owner.retry_after_seconds == 0 && background_interval > BASE_INTERVAL) {
                    background_interval = int.max (BASE_INTERVAL, background_interval * 95 / 100);
                }
            } catch (ApiError error) {
                // Only an actual server response increases the interval.
                // Queued jobs rejected by the same cooldown do not count.
                if (ApiErrors.has_status (error, 429)) {
                    background_interval = (background_interval * 2).clamp (500000, 2000000);
                }
                job.error = (owned) error;
            }
            if (job.mutation) {
                revision++;
            }
            jobs.remove (job);
            active--;
            last_duration_ms = (get_monotonic_time () - start) / 1000;
            job.finished ();
            schedule ();
        }

        internal void close () {
            if (closed) {
                return;
            }
            closed = true;
            if (background_timer != 0) {
                Source.remove (background_timer);
                background_timer = 0;
            }
            if (pump_source != 0) {
                Source.remove (pump_source);
                pump_source = 0;
            }
            for (int i = (int) jobs.length - 1; i >= 0; i--) {
                var job = jobs.get (i);
                job.child.cancel ();
                if (!job.started) {
                    jobs.remove_index (i);
                    job.error = new ApiError.CANCELLED ("Transport closed");
                    job.finished ();
                }
            }
        }
    }
}
