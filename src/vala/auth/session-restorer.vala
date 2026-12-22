// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // One profile validation for a saved credential. Interactive login owns
    // its own validation and supersedes this attempt even before a new token
    // is available. The only operation retried here is the profile GET.
    internal class SessionRestorer : Object {
        private SessionManager session;
        private ApiTransport transport;
        private bool started;
        private bool closed;
        private uint64 generation;
        private uint64 token_generation;
        private Cancellable? request;
        private uint retry_source;
        private uint backoff_ms = 1000;

        internal signal void restored ();

        internal SessionRestorer (SessionManager session, ApiTransport transport) {
            this.session = session;
            this.transport = transport;
            session.logged_in.connect (close);
            session.session_restored.connect (close);
            session.pre_logout.connect (close);
            session.session_expired.connect (close);
        }

        internal void start () {
            if (started || closed || !session.is_logged_in || session.is_expired) {
                return;
            }
            started = true;
            generation = session.generation;
            token_generation = transport.token_generation;
            transport.notify["token-generation"].connect (close);
            transport.network_ok.connect (resume);
            transport.rate_limit_ended.connect (resume);
            resume ();
        }

        private bool current () {
            return !closed && session.is_logged_in && !session.is_expired &&
                generation == session.generation && token_generation == transport.token_generation;
        }

        private void resume () {
            if (!current ()) {
                close ();
                return;
            }
            if (request != null || retry_source != 0 || transport.offline || transport.retry_after_seconds > 0) {
                return;
            }
            request = new Cancellable ();
            validate.begin (request);
        }

        private async void validate (Cancellable cancel) {
            User? profile;
            try {
                profile = yield session.validate_session (cancel);
            } catch (GLib.Error error) {
                request = null;
                if (!current () || !(error is ApiError.HTTP_SERVER || error is ApiError.RATE_LIMIT ||
                    error is ApiError.TIMEOUT || error is ApiError.TRANSPORT || error is ApiError.DNS ||
                    error is ApiError.TLS)) {
                    close ();
                    return;
                }
                // Connection and rate-limit recovery have their own signals.
                // Back off on transient server errors, including the case
                // where a recovery signal arrived before this completion.
                if (!transport.offline && transport.retry_after_seconds == 0) {
                    retry_source = Timeout.add (backoff_ms, retry);
                    backoff_ms = uint.min (backoff_ms * 2, 60000);
                }
                return;
            }
            request = null;
            bool accepted = current () && profile != null;
            close ();
            if (accepted) {
                restored ();
            }
        }

        private bool retry () {
            retry_source = 0;
            resume ();
            return Source.REMOVE;
        }

        internal void close () {
            if (closed) {
                return;
            }
            closed = true;
            if (retry_source != 0) {
                Source.remove (retry_source);
                retry_source = 0;
            }
            if (started) {
                transport.notify["token-generation"].disconnect (close);
                transport.network_ok.disconnect (resume);
                transport.rate_limit_ended.disconnect (resume);
            }
            session.logged_in.disconnect (close);
            session.session_restored.disconnect (close);
            session.pre_logout.disconnect (close);
            session.session_expired.disconnect (close);
            if (request != null) {
                request.cancel ();
                request = null;
            }
        }
    }
}
