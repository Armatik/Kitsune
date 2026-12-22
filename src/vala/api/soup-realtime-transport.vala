// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // The website exposes one read-only count stream for a whole release.
    // Joining individual episode channels would report playback presence.
    public class SoupRealtimeTransport : Object, RealtimeTransport {
        private const string SITE = "https://aniliberty.top";
        // Public Reverb application identifier used in the WebSocket path.
        private const string APP_ID = "251b16f7c51055dda7847a345c497abf";
        private Soup.Session session;
        private string origin;
        private string socket_url;
        private uint timeout_ms;
        private uint freshness_ms;
        private int64 retry_until;
        private WatchingChannel? current;

        public static RealtimeTransport? for_api (ApiTransport api) {
            if (api.base_url != ApiClient.BASE_URL) {
                return null;
            }
            return new SoupRealtimeTransport (SITE, APP_ID, api.version, 10000, 30000);
        }

        public SoupRealtimeTransport.for_server (uint16 port, uint timeout_ms = 10000, uint freshness_ms = 30000) {
            this ("http://127.0.0.1:%u".printf (port), "test", "test", timeout_ms, freshness_ms);
            session.proxy_resolver = new SimpleProxyResolver (null, null);
        }

        private SoupRealtimeTransport (string origin, string app_id, string version, uint timeout_ms, uint freshness_ms) {
            // Neither the socket nor the channel signature uses account
            // credentials, cookies, or the account API's availability state.
            session = new Soup.Session () { user_agent = "Kitsune/" + version };
            this.origin = origin;
            this.timeout_ms = timeout_ms;
            this.freshness_ms = freshness_ms;
            socket_url = "ws" + origin.substring (4) + "/ws/app/" + app_id +
                "?protocol=7&client=kitsune&version=" + Uri.escape_string (version);
        }

        public uint retry_after_seconds () {
            int64 remaining = retry_until - get_monotonic_time ();
            // Preserve the full deadline. A very long delay can span more
            // than one GLib timer; subscribe_release checks it again.
            if (remaining <= 0) {
                return 0;
            }
            return (uint) int64.min ((remaining + TimeSpan.SECOND - 1) / TimeSpan.SECOND, uint.MAX / 1000);
        }

        public async void subscribe_release (int release_id, Object? cancellable = null) throws Error {
            close ();
            var caller = cancellable as Cancellable;
            if (caller != null && caller.is_cancelled ()) {
                throw new ApiError.CANCELLED ("Subscription cancelled");
            }
            if (release_id <= 0) {
                throw new ApiError.DECODE ("Invalid release ID");
            }
            if (retry_after_seconds () > 0) {
                throw new ApiError.RATE_LIMIT ("HTTP 429");
            }
            var channel = new WatchingChannel (session, origin, release_id, freshness_ms, caller);
            current = channel;
            channel.snapshot.connect (on_snapshot);
            channel.ended.connect (on_ended);
            try {
                yield channel.open (socket_url, timeout_ms);
            } catch (ApiError error) {
                if (current == channel) {
                    retry_until = channel.retry_until;
                    close ();
                }
                throw error;
            }
        }

        private void on_snapshot (WatchingChannel channel, WatchingCounts counts) {
            if (channel == current) {
                counts_received (counts);
            }
        }

        private void on_ended (WatchingChannel channel, WatchingChannel.Outcome outcome) {
            if (channel != current) {
                return;
            }
            current = null;
            if (outcome == WatchingChannel.Outcome.REJECTED) {
                subscription_rejected ();
            } else if (outcome == WatchingChannel.Outcome.INTERRUPTED) {
                disconnected ();
            }
        }

        public void close () {
            var channel = current;
            current = null;
            if (channel != null) {
                channel.close ();
            }
        }

        public override void dispose () {
            close ();
            base.dispose ();
        }
    }

    // One instance per subscribe attempt. Late socket, timer or HTTP
    // callbacks can only finish their own attempt, never its replacement.
    private class WatchingChannel : Object {
        private const int MAX_FRAME = 256 * 1024;
        private const int MAX_AUTH = 4096;
        private enum State { CONNECTING, HELLO, AUTH, ACK, ACTIVE, CLOSED }
        internal enum Outcome { CANCELLED, REJECTED, INTERRUPTED }

        private State state = State.CONNECTING;
        private Soup.Session session;
        private Soup.WebsocketConnection? socket;
        private string origin;
        private string channel;
        private uint freshness_ms;
        private MainContext context = MainContext.ref_thread_default ();
        private TimeoutSource? deadline;
        private Cancellable io = new Cancellable ();
        private Cancellable? caller;
        private CancellableSource? cancellation;
        private ApiError? failure;
        internal int64 retry_until;

        private signal void settled ();
        internal signal void snapshot (WatchingCounts counts);
        internal signal void ended (Outcome outcome);

        internal WatchingChannel (Soup.Session session, string origin, int id, uint freshness_ms, Cancellable? caller) {
            this.session = session;
            this.origin = origin;
            this.channel = "private-release.watching.%d".printf (id);
            this.freshness_ms = freshness_ms;
            this.caller = caller;
        }

        internal async void open (string url, uint timeout_ms) throws ApiError {
            if (caller != null) {
                cancellation = new CancellableSource (caller);
                cancellation.set_priority (Priority.HIGH);
                cancellation.set_callback (on_cancelled);
                cancellation.attach (context);
            }
            arm (timeout_ms);
            var request = new Soup.Message ("GET", url);
            request.add_flags (Soup.MessageFlags.NO_REDIRECT);
            Soup.WebsocketConnection connection;
            try {
                connection = yield session.websocket_connect_async (request, origin, null, Priority.DEFAULT, io);
            } catch (Error error) {
                if (failure != null) {
                    throw failure;
                }
                if (request.get_status () >= 300) {
                    throw http_error (request);
                }
                throw connection_error (error);
            }
            if (state == State.CLOSED || cancelled ()) {
                if (connection.state == Soup.WebsocketState.OPEN) {
                    connection.close (Soup.WebsocketCloseCode.NORMAL, null);
                }
                if (failure != null) {
                    throw failure;
                }
                throw new ApiError.CANCELLED ("Subscription cancelled");
            }

            socket = connection;
            socket.max_incoming_payload_size = MAX_FRAME;
            // Soup 3.8 also limits a message split into multiple frames.
            if (socket.get_class ().find_property ("max-total-message-size") != null) {
                socket.set ("max-total-message-size", (uint64) MAX_FRAME);
            }
            state = State.HELLO;
            socket.message.connect (on_message);
            // Soup reports fatal socket errors before closed. Only closed
            // exposes the peer's final status code.
            socket.closed.connect (on_closed);
            ulong handler = settled.connect (() => { open.callback (); });
            yield;
            SignalHandler.disconnect (this, handler);
            if (failure != null) {
                throw failure;
            }
        }

        private ApiError http_error (Soup.Message request) {
            uint status = request.get_status ();
            var retry = request.get_response_headers ().get_one ("Retry-After");
            if (status == 429 || (status == 503 && retry != null)) {
                retry_until = get_monotonic_time () + ApiTransport.retry_delay (retry) * TimeSpan.SECOND;
            }
            if (status == 429) {
                return new ApiError.RATE_LIMIT ("HTTP 429");
            }
            if (status == 401 || status == 403) {
                return new ApiError.AUTHORIZATION ("HTTP %u", status);
            }
            if (status >= 500) {
                return new ApiError.HTTP_SERVER ("HTTP %u", status);
            }
            return new ApiError.HTTP_CLIENT ("HTTP %u", status);
        }

        private ApiError connection_error (Error error) {
            if (cancelled () || error is IOError.CANCELLED) {
                return new ApiError.CANCELLED ("Subscription cancelled");
            }
            if (error is IOError.TIMED_OUT) {
                return new ApiError.TIMEOUT ("Subscription timed out");
            }
            if (error is TlsError) {
                return new ApiError.TLS ("Secure connection failed");
            }
            if (error is ResolverError || error is IOError.HOST_NOT_FOUND) {
                return new ApiError.DNS ("Name resolution failed");
            }
            return new ApiError.TRANSPORT ("Watching connection failed");
        }

        private async string signature (string socket_id) throws ApiError {
            var body = new Json.Object ();
            body.set_string_member ("socket_id", socket_id);
            body.set_string_member ("channel_name", channel);
            var json = Json.to_string (JsonUtils.node_from_object (body), false);
            var request = new Soup.Message ("POST", origin + "/api/v1/anime/releases/watching/auth");
            request.add_flags (Soup.MessageFlags.NO_REDIRECT);
            request.get_request_headers ().append ("Accept", "application/json");
            request.get_request_headers ().append ("Origin", origin);
            request.set_request_body_from_bytes ("application/json", new Bytes (json.data));
            InputStream? stream = null;
            try {
                stream = yield session.send_async (request, Priority.DEFAULT, io);
                if (request.get_status () != 200) {
                    throw http_error (request);
                }
                if (request.get_response_headers ().get_content_length () > MAX_AUTH) {
                    throw new ApiError.SIZE ("Channel response too large");
                }
                var buffer = new uint8[MAX_AUTH + 1];
                size_t size;
                yield stream.read_all_async (buffer, Priority.DEFAULT, io, out size);
                if (size > MAX_AUTH) {
                    throw new ApiError.SIZE ("Channel response too large");
                }
                var root = JsonUtils.parse_document (buffer[0:(int) size]);
                var auth = JsonUtils.string_member (JsonUtils.require_object (root), "auth");
                if (auth.length == 0) {
                    throw new ApiError.DECODE ("Missing channel signature");
                }
                return auth;
            } catch (ApiError error) {
                throw error;
            } catch (Error error) {
                if (error is CoreError || error is Json.ParserError) {
                    throw new ApiError.DECODE ("Invalid channel response");
                }
                throw connection_error (error);
            } finally {
                if (stream != null) {
                    try {
                        yield stream.close_async (Priority.DEFAULT, io);
                    } catch (Error error) {
                    }
                }
            }
        }

        private async void authorize (string socket_id) {
            try {
                var auth = yield signature (socket_id);
                if (state != State.AUTH || cancelled ()) {
                    return;
                }
                var data = new Json.Object ();
                data.set_string_member ("auth", auth);
                data.set_string_member ("channel", channel);
                var frame = new Json.Object ();
                frame.set_string_member ("event", "pusher:subscribe");
                frame.set_object_member ("data", data);
                state = State.ACK;
                send (Json.to_string (JsonUtils.node_from_object (frame), false));
            } catch (ApiError error) {
                finish ((owned) error);
            }
        }

        private void send (string text) {
            if (socket.state == Soup.WebsocketState.OPEN) {
                socket.send_text (text);
            }
        }

        // Reverb encodes event data as a JSON string inside the envelope.
        private static Json.Node payload (Json.Object frame) throws Error {
            if (JsonUtils.object_member (frame, "data") != null) {
                return frame.get_member ("data").copy ();
            }
            return JsonUtils.parse_document (JsonUtils.string_member (frame, "data").data);
        }

        private void on_message (int kind, Bytes message) {
            if (state == State.CLOSED || cancelled ()) {
                return;
            }
            if (message.get_size () > MAX_FRAME) {
                finish (new ApiError.SIZE ("Watching message too large"));
                return;
            }
            if (kind != Soup.WebsocketDataType.TEXT) {
                return;
            }
            try {
                var root = JsonUtils.parse_document (message.get_data ());
                var frame = JsonUtils.require_object (root);
                var event = JsonUtils.string_member (frame, "event");
                var target = JsonUtils.string_member (frame, "channel");
                if (target != "" && target != channel) {
                    return;
                }
                if (event == "pusher:ping") {
                    send ("""{"event":"pusher:pong","data":{}}""");
                } else if (event == "pusher:error" || event == "pusher:subscription_error") {
                    var data = payload (frame);
                    var details = JsonUtils.require_object (data);
                    int code = event == "pusher:error" ? JsonUtils.int_member (details, "code")
                        : JsonUtils.int_member (details, "status", 403);
                    finish (protocol_error (code));
                } else if (event == "pusher:connection_established" && state == State.HELLO) {
                    var hello = payload (frame);
                    var id = JsonUtils.string_member (JsonUtils.require_object (hello), "socket_id");
                    if (id.length == 0 || id.length > 128) {
                        throw new CoreError.DECODE ("Invalid socket identifier");
                    }
                    state = State.AUTH;
                    authorize.begin (id);
                } else if (target == channel) {
                    if (state == State.ACK && event == "pusher_internal:subscription_succeeded") {
                        state = State.ACTIVE;
                        arm (freshness_ms);
                        settled ();
                    } else if (state == State.ACTIVE && event == "counts") {
                        var data = payload (frame);
                        var object = JsonUtils.require_object (data);
                        var episodes = JsonUtils.array_member (object, "episodes");
                        if (episodes != null && episodes.get_length () == 0) {
                            object.set_object_member ("episodes", new Json.Object ());
                        }
                        var counts = new WatchingCounts.from_json (data);
                        arm (freshness_ms);
                        snapshot (counts);
                    }
                }
            } catch (Error error) {
                // Invalid snapshots never refresh the deadline or replace
                // the last complete set of counters.
                if (state != State.ACTIVE) {
                    finish (new ApiError.DECODE ("Invalid watching handshake"));
                }
            }
        }

        private bool cancelled () {
            return caller != null && caller.is_cancelled ();
        }

        private bool on_cancelled (Cancellable? ignored) {
            close ();
            return Source.REMOVE;
        }

        private void arm (uint milliseconds) {
            if (deadline != null) {
                deadline.destroy ();
            }
            deadline = new TimeoutSource (milliseconds);
            deadline.set_callback (on_deadline);
            deadline.attach (context);
        }

        private bool on_deadline () {
            deadline = null;
            finish (new ApiError.TIMEOUT ("Watching deadline exceeded"));
            return Source.REMOVE;
        }

        private static ApiError protocol_error (int code) {
            // Reverb uses Pusher codes both in error events and when
            // closing. Only 4100–4299 allow reconnecting unchanged.
            if ((code >= 4000 && code < 4100) || (code >= 4300 && code < 5000) ||
                (code >= 400 && code < 500 && code != 408 && code != 429)) {
                return new ApiError.AUTHORIZATION ("Watching channel rejected");
            }
            switch (code) {
                case Soup.WebsocketCloseCode.PROTOCOL_ERROR:
                case Soup.WebsocketCloseCode.UNSUPPORTED_DATA:
                case Soup.WebsocketCloseCode.BAD_DATA:
                case Soup.WebsocketCloseCode.POLICY_VIOLATION:
                case Soup.WebsocketCloseCode.TOO_BIG:
                case Soup.WebsocketCloseCode.NO_EXTENSION:
                    return new ApiError.AUTHORIZATION ("Incompatible watching channel");
                default:
                    return new ApiError.TRANSPORT ("Watching channel interrupted");
            }
        }

        private void on_closed (Soup.WebsocketConnection connection) {
            finish (protocol_error (connection.get_close_code ()));
        }

        internal void close () {
            finish (new ApiError.CANCELLED ("Subscription cancelled"));
        }

        private void finish (owned ApiError error) {
            var previous = state;
            if (previous == State.CLOSED) {
                return;
            }
            state = State.CLOSED;
            if (deadline != null) {
                deadline.destroy ();
                deadline = null;
            }
            if (cancellation != null) {
                cancellation.destroy ();
                cancellation = null;
            }
            if (socket != null) {
                if (socket.state == Soup.WebsocketState.OPEN) {
                    socket.close (Soup.WebsocketCloseCode.NORMAL, null);
                }
                socket = null;
            }
            if (previous == State.ACTIVE) {
                if (error is ApiError.CANCELLED || cancelled ()) {
                    ended (Outcome.CANCELLED);
                } else if (error is ApiError.AUTHORIZATION || error is ApiError.SIZE) {
                    ended (Outcome.REJECTED);
                } else {
                    ended (Outcome.INTERRUPTED);
                }
                return;
            }
            failure = (owned) error;
            io.cancel ();
            if (previous != State.CONNECTING) {
                settled ();
            }
        }
    }
}
