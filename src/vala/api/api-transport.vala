// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class ApiResponse : Object {
        public uint status { get; construct; }
        public Json.Node? body { get; construct; }

        public ApiResponse (uint status, Json.Node? body) {
            Object (status: status, body: body);
        }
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
                token_generation++;
            }
        }
        public uint64 token_generation { get; private set; }
        public bool offline { get; private set; }
        public uint request_timeout_ms { get; construct; }
        public uint offline_timeout_ms { get; construct; }

        public signal void token_rejected (string rejected_token, uint64 rejected_generation);
        public signal void network_error ();
        public signal void network_ok ();

        private Soup.Session session;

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
            session = new Soup.Session ();
            session.user_agent = "Kitsune/%s".printf (version);
        }

        public async ApiResponse request_json (string method, string path, Json.Node? body = null,
                                               GLib.Object? cancellable = null) throws ApiError {
            ApiResponse? response = null;
            ApiError? request_error = null;
            var timeout_ms = offline ? offline_timeout_ms : request_timeout_ms;
            var state = new RequestState (cancellable as GLib.Cancellable, timeout_ms, (completed_response, error) => {
                response = completed_response;
                request_error = error;
                if (error != null && error.code == ApiError.TIMEOUT) {
                    mark_network_error ();
                }
                request_json.callback ();
            });
            perform_request.begin (method, path, body, state);
            yield;
            if (request_error != null) {
                throw request_error;
            }
            return response;
        }

        private async void perform_request (string method, string path, Json.Node? body, RequestState state) {
            try {
                var message = new Soup.Message (method, base_url + path);
                string? captured_token = token;
                uint64 captured_generation = token_generation;
                bool authenticated = captured_token != null && captured_token.length > 0;
                if (authenticated) {
                    message.get_request_headers ().append ("Authorization", "Bearer %s".printf (captured_token));
                }
                if (body != null) {
                    var generator = new Json.Generator ();
                    generator.set_root (body);
                    string? serialized = generator.to_data (null);
                    if (serialized == null) {
                        state.fail (new ApiError.DECODE ("Could not encode request JSON"));
                        return;
                    }
                    message.set_request_body_from_bytes ("application/json", new GLib.Bytes (serialized.data));
                }

                var stream = yield session.send_async (message, GLib.Priority.DEFAULT, state.child);
                uint status = message.get_status ();
                if (status < 200 || status >= 300) {
                    if (status == 401 || status == 403) {
                        if (state.fail (new ApiError.AUTHORIZATION ("HTTP %u".printf (status)))
                            && authenticated && path.has_prefix ("/accounts/")) {
                            token_rejected (captured_token, captured_generation);
                        }
                    } else if (status >= 500) {
                        state.fail (new ApiError.HTTP_SERVER ("HTTP %u".printf (status)));
                    } else {
                        state.fail (new ApiError.HTTP_CLIENT ("HTTP %u".printf (status)));
                    }
                    return;
                }

                int64 content_length = message.get_response_headers ().get_content_length ();
                if (content_length > MAX_RESPONSE_BYTES) {
                    state.child.cancel ();
                    state.fail (new ApiError.SIZE ("Response exceeds 10 MiB"));
                    return;
                }

                var raw = new GLib.ByteArray ();
                var buffer = new uint8[READ_BUFFER_BYTES];
                while (true) {
                    ssize_t count = yield stream.read_async (buffer, GLib.Priority.DEFAULT, state.child);
                    if (count == 0) {
                        break;
                    }
                    if (raw.len + count > MAX_RESPONSE_BYTES) {
                        state.child.cancel ();
                        state.fail (new ApiError.SIZE ("Response exceeds 10 MiB"));
                        return;
                    }
                    raw.append (buffer[0:(int) count]);
                }

                Json.Node? root = null;
                if (raw.len > 0) {
                    raw.append ({ 0 });
                    var parser = new Json.Parser ();
                    try {
                        parser.load_from_data ((string) raw.data, raw.len - 1);
                    } catch (GLib.Error error) {
                        state.fail (new ApiError.DECODE (error.message));
                        return;
                    }
                    root = parser.get_root ().copy ();
                }
                if (state.succeed (new ApiResponse (status, root))) {
                    mark_network_ok ();
                }
            } catch (GLib.Error error) {
                if (error.matches (GLib.IOError.quark (), GLib.IOError.CANCELLED)) {
                    state.fail (new ApiError.CANCELLED ("Request cancelled"));
                } else if (error.matches (GLib.IOError.quark (), GLib.IOError.TIMED_OUT)) {
                    if (state.fail (new ApiError.TIMEOUT (error.message))) {
                        mark_network_error ();
                    }
                } else {
                    if (state.fail (new ApiError.TRANSPORT (error.message))) {
                        mark_network_error ();
                    }
                }
            }
        }

        public async void download_to_file (string path, GLib.File destination,
                                             GLib.Cancellable? cancellable = null) throws GLib.Error {
            const int64 limit = 10 * 1024 * 1024;
            GLib.InputStream? input = null;
            GLib.OutputStream? output = null;
            GLib.File? temp = null;
            bool renamed = false;
            try {
                var message = new Soup.Message ("GET", base_url + path);
                input = yield session.send_async (message, GLib.Priority.DEFAULT, cancellable);
                uint status = message.get_status ();
                if (status < 200 || status >= 300) {
                    throw new GLib.IOError.FAILED ("HTTP %u", status);
                }
                if (message.get_response_headers ().get_content_length () > limit) {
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
                while (true) {
                    var buffer = new uint8[64 * 1024];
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
                yield output.close_async (GLib.Priority.DEFAULT, cancellable);
                output = null;
                yield input.close_async (GLib.Priority.DEFAULT, cancellable);
                input = null;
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
            if (offline) {
                offline = false;
                network_ok ();
            }
        }
    }
}
