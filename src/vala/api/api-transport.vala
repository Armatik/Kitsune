// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class ApiResponse : Object {
        internal Bytes? public_bytes;
        public uint status { get; construct; }
        public Json.Node? body { get; construct; }

        public ApiResponse (uint status, Json.Node? body) {
            Object (status: status, body: body);
        }
    }

    public enum ApiAvailability {
        UNKNOWN,
        AVAILABLE,
        UNAVAILABLE,
        RATE_LIMITED
    }

    public class ApiTransport : Object {
        private const int64 MAX_RESPONSE_BYTES = 10 * 1024 * 1024;
        private const size_t READ_BUFFER_BYTES = 64 * 1024;

        public string base_url { get; construct; }
        public string version { get; construct; }
        private string? _token;
        public string? token {
            get { return _token; }
            set {
                _token = value;
                var old_lifetime = session_lifetime;
                session_lifetime = new Cancellable ();
                old_lifetime.cancel ();
                token_generation++;
            }
        }
        public uint64 token_generation { get; private set; }
        public bool offline { get; private set; }
        public bool account_pending { get; internal set; }
        public signal void rate_limit_ended ();
        public uint request_timeout_ms { get; construct; }
        public uint offline_timeout_ms { get; construct; }

        public signal void token_rejected (string rejected_token, uint64 rejected_generation);
        public signal void network_error ();
        public signal void network_ok ();

        private Soup.Session session;
        private Cancellable session_lifetime = new Cancellable ();

        public ApiTransport (string base_url, string version = "0.0.0",
                             uint request_timeout_ms = 10000, uint offline_timeout_ms = 2000) {
            string normalized_url = base_url;
            while (normalized_url.has_suffix ("/")) {
                normalized_url = normalized_url.substring (0, normalized_url.length - 1);
            }
            Object (base_url: normalized_url, version: version,
                    request_timeout_ms: request_timeout_ms, offline_timeout_ms: offline_timeout_ms);
        }

        construct {
            scheduler = new RequestScheduler (this);
            session = (Soup.Session) Object.new (typeof (Soup.Session),
                "max-conns-per-host", RequestScheduler.LIMIT);
            session.user_agent = "Kitsune/%s".printf (version);
        }

        public RequestScheduler scheduler { get; private set; }
        public ApiAvailability availability { get; private set; default = ApiAvailability.UNKNOWN; }
        public uint last_http_status { get; private set; }
        public int64 last_parse_us { get; private set; }
        private int64 retry_until;
        private uint limit_timer;
        private ulong monitor_handler;
        private uint probe_timer;
        public bool probing { get; private set; }
        private bool closed;
        private uint64 request_number;
        private uint64 network_observation;
        private uint64 http_observation;

        public uint retry_after_seconds {
            get {
                int64 remaining = retry_until - get_monotonic_time ();
                return remaining <= 0 ? 0 : (uint) ((remaining + 999999) / 1000000);
            }
        }

        // A sleeping GET holds no scheduler slot. Closing the transport or
        // replacing its credentials wakes the same wait as caller cancellation.
        internal async void wait_for_rate_limit (uint64 generation, GLib.Object? caller) throws ApiError {
            var cancel = caller as Cancellable;
            while (true) {
                if (closed || generation != token_generation || (cancel != null && cancel.is_cancelled ())) {
                    throw new ApiError.CANCELLED ("Sync request cancelled");
                }
                if (retry_after_seconds == 0) {
                    return;
                }
                var context = MainContext.ref_thread_default ();
                var lifetime = new CancellableSource (session_lifetime);
                lifetime.set_callback (() => { wait_for_rate_limit.callback (); return Source.REMOVE; });
                lifetime.attach (context);
                CancellableSource? cancelled = null;
                if (cancel != null) {
                    cancelled = new CancellableSource (cancel);
                    cancelled.set_callback (() => { wait_for_rate_limit.callback (); return Source.REMOVE; });
                    cancelled.attach (context);
                }
                ulong handler = rate_limit_ended.connect (() => { wait_for_rate_limit.callback (); });
                yield;
                disconnect (handler);
                lifetime.destroy ();
                if (cancelled != null) {
                    cancelled.destroy ();
                }
            }
        }

        public async ApiResponse request_json (string method, string path, Json.Node? body = null,
                                               GLib.Object? cancellable = null) throws ApiError {
            return yield scheduler.request (method, path, body, cancellable, RequestPriority.INTERACTIVE, false);
        }

        public async ApiResponse request_background (string path, GLib.Object? cancellable = null) throws ApiError {
            return yield scheduler.request ("GET", path, null, cancellable, RequestPriority.BACKGROUND, false);
        }

        // Shared disk entries must never depend on account-specific fields.
        internal async ApiResponse read_public (string path, GLib.Object? cancellable,
                                                 RequestPriority priority) throws ApiError {
            return yield scheduler.request ("GET", path, null, cancellable, priority, false, RequestIdentity.ANONYMOUS);
        }

        // A password or one-time-code challenge belongs to a new login. A
        // pending challenge's 401 must never expire a previous session.
        internal async ApiResponse authenticate (string path, Json.Node body,
                                                  GLib.Object? cancellable) throws ApiError {
            return yield scheduler.request ("POST", path, body, cancellable, RequestPriority.INTERACTIVE,
                false, RequestIdentity.ANONYMOUS);
        }

        // HTTP verbs alone do not tell us whether the operation changes an
        // account. E.g. obtaining an OTP is also a POST.
        internal async ApiResponse mutate (string method, string path, Json.Node? body = null,
                                             GLib.Object? cancellable = null) throws ApiError {
            return yield scheduler.request (method, path, body, cancellable, RequestPriority.INTERACTIVE, true);
        }

        public void start_monitoring () {
            if (!closed && monitor_handler == 0) {
                monitor_handler = NetworkMonitor.get_default ().network_changed.connect (network_changed);
            }
        }

        private void network_changed (bool available) {
            if (available && offline) {
                probe.begin ();
            }
        }

        private void schedule_probe () {
            if (closed || monitor_handler == 0 || probe_timer != 0 || !offline) {
                return;
            }
            probe_timer = Timeout.add_seconds (uint.max (15, retry_after_seconds), probe_callback (this));
        }

        private static SourceFunc probe_callback (ApiTransport owner) {
            var reference = WeakRef (owner);
            return () => {
                var transport = reference.get () as ApiTransport;
                if (transport != null) {
                    transport.probe_timer = 0;
                    transport.probe.begin ();
                }
                return Source.REMOVE;
            };
        }

        public async void probe () {
            if (!offline || probing || closed) {
                return;
            }
            probing = true;
            try {
                yield read_public ("/anime/catalog/references/sorting", null, RequestPriority.BACKGROUND);
            } catch (ApiError error) {
                // Reachability is established by a successful API response,
                // never by the OS network hint alone.
            }
            probing = false;
            schedule_probe ();
        }

        public void close () {
            if (closed) {
                return;
            }
            closed = true;
            if (monitor_handler != 0) {
                SignalHandler.disconnect (NetworkMonitor.get_default (), monitor_handler);
                monitor_handler = 0;
            }
            if (probe_timer != 0) {
                Source.remove (probe_timer);
                probe_timer = 0;
            }
            if (limit_timer != 0) {
                Source.remove (limit_timer);
                limit_timer = 0;
            }
            scheduler.close ();
            session_lifetime.cancel ();
            session.abort ();
        }

        public override void dispose () {
            close ();
            base.dispose ();
        }

        internal static int64 retry_delay (string? header) {
            int64 delay = 30;
            if (header != null) {
                int64 seconds = 0;
                if (header.length > 0 && header[0].isdigit () && int64.try_parse (header, out seconds, null, 10)) {
                    delay = seconds;
                } else {
                    var date = Soup.date_time_new_from_http_string (header);
                    if (date != null) {
                        delay = int64.max (0, date.to_unix () - new DateTime.now_utc ().to_unix ());
                    }
                }
            }
            return int64.min (delay, uint.MAX);
        }

        private void rate_limit (string? header) {
            int64 deadline = get_monotonic_time () + retry_delay (header) * 1000000;
            retry_until = int64.max (retry_until, deadline);
            availability = ApiAvailability.RATE_LIMITED;
            schedule_limit_expiry ();
        }

        private void schedule_limit_expiry () {
            if (closed) {
                return;
            }
            if (limit_timer != 0) {
                Source.remove (limit_timer);
            }
            uint ms = uint.max (1, uint.min (retry_after_seconds, 3600) * 1000);
            limit_timer = Timeout.add (ms, limit_callback (this));
        }

        private static SourceFunc limit_callback (ApiTransport owner) {
            var reference = WeakRef (owner);
            return () => {
                var transport = reference.get () as ApiTransport;
                if (transport == null) {
                    return Source.REMOVE;
                }
                transport.limit_timer = 0;
                if (transport.retry_after_seconds > 0) {
                    transport.schedule_limit_expiry ();
                } else {
                    if (transport.availability == ApiAvailability.RATE_LIMITED) {
                        transport.availability = ApiAvailability.UNKNOWN;
                    }
                    transport.rate_limit_ended ();
                }
                return Source.REMOVE;
            };
        }

        // An early EOF can look like success even when the bytes form valid
        // JSON (notably an empty array). Content-Length describes encoded
        // bytes, so it cannot be compared to a transparently decoded body.
        private static bool complete_body (Soup.MessageHeaders headers, int64 size) {
            var encoding = headers.get_one ("Content-Encoding");
            return headers.get_encoding () != Soup.Encoding.CONTENT_LENGTH ||
                (encoding != null && encoding.ascii_casecmp ("identity") != 0) ||
                headers.get_content_length () == size;
        }

        internal async ApiResponse perform_request (RequestState job) throws ApiError {
            uint64 sequence = ++request_number;
            uint timeout_ms = offline ? offline_timeout_ms : request_timeout_ms;
            bool timed_out = false;
            uint timeout = 0;
            timeout = Timeout.add (timeout_ms, () => {
                timeout = 0;
                timed_out = true;
                job.child.cancel ();
                return Source.REMOVE;
            });
            string? captured_token = job.identity == RequestIdentity.SESSION ? token : null;
            try {
                var message = new Soup.Message (job.method, base_url + job.path);
                if (message == null) {
                    throw new ApiError.HTTP_CLIENT ("Invalid API URL");
                }
                message.add_flags (Soup.MessageFlags.NO_REDIRECT);
                bool authenticated = captured_token != null && captured_token.length > 0;
                if (authenticated) {
                    message.get_request_headers ().append ("Authorization", "Bearer %s".printf (captured_token));
                }
                if (job.body != null) {
                    var generator = new Json.Generator ();
                    generator.set_root (job.body);
                    string? serialized = generator.to_data (null);
                    if (serialized == null) {
                        throw new ApiError.DECODE ("Could not encode request JSON");
                    }
                    message.set_request_body_from_bytes ("application/json", new Bytes (serialized.data));
                }
                int priority = job.priority == RequestPriority.BACKGROUND ? Priority.LOW : Priority.DEFAULT;
                var stream = yield session.send_async (message, priority, job.child);
                job.child.set_error_if_cancelled ();
                uint status = message.get_status ();
                // Diagnostics and availability follow request order. Each
                // subscriber still receives the result of its own exchange.
                if (job.generation == token_generation && sequence >= http_observation) {
                    http_observation = sequence;
                    // Even a 4xx proves that a newer connection reached the
                    // server. Only a verified success may end offline mode.
                    network_observation = uint64.max (network_observation, sequence);
                    last_http_status = status;
                }
                if (status == 401 || status == 403) {
                    if (authenticated && job.path.has_prefix ("/accounts/")) {
                        token_rejected (captured_token, job.generation);
                    }
                    throw new ApiError.AUTHORIZATION ("HTTP %u".printf (status));
                }
                if (closed || job.generation != token_generation) {
                    throw new ApiError.CANCELLED ("Session changed");
                }
                if (status == 429) {
                    rate_limit (message.get_response_headers ().get_one ("Retry-After"));
                    throw new ApiError.RATE_LIMIT ("HTTP 429");
                }
                if (status >= 500) {
                    if (sequence >= network_observation) {
                        network_observation = sequence;
                        if (retry_after_seconds == 0) {
                            availability = ApiAvailability.UNAVAILABLE;
                        }
                    }
                    throw new ApiError.HTTP_SERVER ("HTTP %u".printf (status));
                }
                if (status < 200 || status >= 300) {
                    throw new ApiError.HTTP_CLIENT ("HTTP %u".printf (status));
                }
                // Only final acknowledgements let the caller retire pending
                // writes. In particular, 202 Accepted leaves the result open.
                if (job.method != "GET" && status != 200 && status != 201 && status != 204) {
                    throw new ApiError.DECODE ("Incomplete API response");
                }
                if (message.get_response_headers ().get_content_length () > MAX_RESPONSE_BYTES) {
                    throw new ApiError.SIZE ("Response exceeds 10 MiB");
                }

                var raw = new ByteArray ();
                var buffer = new uint8[READ_BUFFER_BYTES];
                while (true) {
                    ssize_t count = yield stream.read_async (buffer, priority, job.child);
                    if (count == 0) {
                        break;
                    }
                    if (raw.len + count > MAX_RESPONSE_BYTES) {
                        throw new ApiError.SIZE ("Response exceeds 10 MiB");
                    }
                    raw.append (buffer[0:(int) count]);
                }

                if (job.method != "HEAD" && !complete_body (message.get_response_headers (), raw.len)) {
                    throw new ApiError.DECODE ("Incomplete API response");
                }
                Json.Node? root = null;
                Bytes? contents = null;
                if (raw.len > 0) {
                    int64 started = get_monotonic_time ();
                    try {
                        contents = ByteArray.free_to_bytes ((owned) raw);
                        var parser = new JsonReadJob (contents);
                        root = yield parser.parse (job.child);
                    } catch (Error error) {
                        job.child.set_error_if_cancelled ();
                        throw new ApiError.DECODE ("Invalid JSON response");
                    } finally {
                        if (job.generation == token_generation && sequence == http_observation) {
                            last_parse_us = get_monotonic_time () - started;
                        }
                    }
                }
                job.child.set_error_if_cancelled ();
                if (job.generation != token_generation) {
                    throw new ApiError.CANCELLED ("Session changed");
                }
                if (job.path == "/anime/catalog/references/sorting" &&
                    (status != 200 || root == null || root.get_node_type () != Json.NodeType.ARRAY)) {
                    throw new ApiError.DECODE ("Invalid API probe");
                }
                // Keep raw 2xx responses available to callers. An empty
                // or partial GET cannot resume suspended account writes.
                bool complete = job.method != "GET" || (status == 200 && root != null);
                if (complete && sequence >= network_observation) {
                    network_observation = sequence;
                    if (retry_after_seconds == 0) {
                        availability = ApiAvailability.AVAILABLE;
                    }
                    mark_network_ok ();
                }
                var response = new ApiResponse (status, root);
                if (job.identity == RequestIdentity.ANONYMOUS && job.method == "GET") {
                    response.public_bytes = contents;
                }
                return response;
            } catch (ApiError error) {
                throw error;
            } catch (Error error) {
                if (closed || job.generation != token_generation || (!timed_out &&
                    (job.child.is_cancelled () || error is IOError.CANCELLED))) {
                    throw new ApiError.CANCELLED ("Request cancelled");
                }
#if ANDROID
                if (!offline) {
                    warning ("API connection failed (%s:%d, timeout=%s)", error.domain.to_string (),
                             error.code, timed_out.to_string ());
                }
#endif
                if (sequence >= network_observation) {
                    network_observation = sequence;
                    if (retry_after_seconds == 0) {
                        availability = ApiAvailability.UNKNOWN;
                    }
                    mark_network_error ();
                    schedule_probe ();
                }
                // Omit URIs, user input and raw parser/transport messages.
                if (timed_out || error is IOError.TIMED_OUT) {
                    throw new ApiError.TIMEOUT ("Request timed out");
                }
                if (error is ResolverError || error is IOError.HOST_NOT_FOUND) {
                    throw new ApiError.DNS ("Name resolution failed");
                }
                if (error is TlsError) {
                    throw new ApiError.TLS ("Secure connection failed");
                }
                throw new ApiError.TRANSPORT ("Connection failed");
            } finally {
                if (timeout != 0) {
                    Source.remove (timeout);
                }
            }
        }

        public async void download_to_file (string path, GLib.File destination,
                                             GLib.Cancellable? cancellable = null) throws GLib.Error {
            if (closed) {
                throw new IOError.CANCELLED ("Transport closed");
            }
            if (retry_after_seconds > 0) {
                throw new ApiError.RATE_LIMIT ("API rate limit");
            }
            // File streams outlive the Soup exchange. A child token covers
            // both network and file I/O without cancelling the UI caller.
            var lifetime = session_lifetime;
            var child = new Cancellable ();
            ulong shutdown = lifetime.connect (child.cancel);
            ulong parent = cancellable == null ? 0 : cancellable.connect (child.cancel);
            bool timed_out = false;
            uint timeout = 0;
            timeout = Timeout.add (offline ? offline_timeout_ms : request_timeout_ms, () => {
                timeout = 0;
                timed_out = true;
                child.cancel ();
                return Source.REMOVE;
            });
            try {
                yield receive_download (path, destination, child);
            } catch (Error error) {
                if (lifetime.is_cancelled () || (cancellable != null && cancellable.is_cancelled ())) {
                    throw new IOError.CANCELLED ("Download cancelled");
                }
                if (timed_out) {
                    throw new IOError.TIMED_OUT ("Download timed out");
                }
                throw error;
            } finally {
                if (timeout != 0) {
                    Source.remove (timeout);
                }
                lifetime.disconnect (shutdown);
                if (parent != 0) {
                    cancellable.disconnect (parent);
                }
            }
        }

        private async void receive_download (string path, File destination, Cancellable cancellable) throws Error {
            const int64 limit = 10 * 1024 * 1024;
            GLib.InputStream? input = null;
            GLib.OutputStream? output = null;
            GLib.File? temp = null;
            bool renamed = false;
            try {
                var message = new Soup.Message ("GET", base_url + path);
                if (message == null) {
                    throw new IOError.INVALID_ARGUMENT ("Invalid download URL");
                }
                input = yield session.send_async (message, GLib.Priority.DEFAULT, cancellable);
                cancellable.set_error_if_cancelled ();
                uint status = message.get_status ();
                unowned var headers = message.get_response_headers ();
                if (status == 429) {
                    rate_limit (headers.get_one ("Retry-After"));
                    throw new ApiError.RATE_LIMIT ("HTTP 429");
                }
                // A download must be a complete representation. In particular,
                // never replace an existing destination with a partial range.
                if (status != 200) {
                    throw new GLib.IOError.FAILED ("HTTP %u", status);
                }
                if (headers.get_content_length () > limit) {
                    throw new GLib.IOError.NO_SPACE ("Torrent response exceeds 10 MiB");
                }
                var parent = destination.get_parent ();
                if (parent == null) {
                    throw new GLib.IOError.FAILED ("Destination has no parent");
                }
                temp = parent.get_child (".%s.%s.tmp".printf (
                    destination.get_basename (), GLib.Uuid.string_random ()));
                output = yield temp.replace_async (null, false, GLib.FileCreateFlags.NONE,
                    GLib.Priority.DEFAULT, cancellable);
                int64 total = 0;
                var buffer = new uint8[READ_BUFFER_BYTES];
                while (true) {
                    ssize_t count = yield input.read_async (buffer, GLib.Priority.DEFAULT, cancellable);
                    if (count == 0) {
                        break;
                    }
                    total += count;
                    if (total > limit) {
                        throw new GLib.IOError.NO_SPACE ("Torrent response exceeds 10 MiB");
                    }
                    size_t written = 0;
                    yield output.write_all_async (buffer[0:(int) count], GLib.Priority.DEFAULT,
                        cancellable, out written);
                    if (written != count) {
                        throw new GLib.IOError.FAILED ("Short torrent write");
                    }
                }
                if (total == 0 || !complete_body (headers, total)) {
                    throw new IOError.PARTIAL_INPUT ("Incomplete torrent response");
                }
                yield output.close_async (GLib.Priority.DEFAULT, cancellable);
                output = null;
                yield input.close_async (GLib.Priority.DEFAULT, cancellable);
                input = null;
                cancellable.set_error_if_cancelled ();
                if (!temp.move (destination, GLib.FileCopyFlags.OVERWRITE, cancellable, null)) {
                    throw new GLib.IOError.FAILED ("Could not rename completed torrent");
                }
                renamed = true;
            } finally {
                if (output != null) {
                    try {
                        output.close (null);
                    } catch (GLib.Error error) {
                    }
                }
                if (input != null) {
                    try {
                        input.close (null);
                    } catch (GLib.Error error) {
                    }
                }
                if (!renamed && temp != null) {
                    try {
                        temp.delete (null);
                    } catch (GLib.Error error) {
                    }
                }
            }
        }

        private void mark_network_error () {
            if (!offline) {
                offline = true;
                network_error ();
            }
        }

        private void mark_network_ok () {
            if (probe_timer != 0) {
                Source.remove (probe_timer);
                probe_timer = 0;
            }
            if (offline) {
                offline = false;
                network_ok ();
            }
        }
    }
}
