// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public errordomain SessionError {
        CLEANUP
    }

    public class OtpChallenge : Object {
        public string code { get; construct; }
        public double remaining_time { get; construct; }

        public OtpChallenge (string code, double remaining_time) {
            Object (code: code, remaining_time: remaining_time);
        }
    }

    public interface AccountDataWiper : Object {
        public abstract void pause ();
        public abstract void resume ();
        public abstract bool clear_queue_on_logout ();
        // Queue ownership cleanup plus the local synced-data wipe, one result.
        public abstract bool clear_account (int old_user_id);
        public abstract bool wipe_local_synced ();
        public abstract bool invalidate_reindex ();
        public abstract void set_user_id (int user_id);
    }

    public class SessionManager : Object {
        private ApiClient client;
        private TokenStore tokens;
        private GLib.File device_id_path;
        private GLib.Settings settings;
        private AccountDataWiper? wiper;

        private string? _token = null;
        private User? _user = null;
        private string _device_id = "";
        private bool _expired = false;
        private bool _logging_out = false;
        private bool _closed = false;
        private uint64 _generation = 0;
        private ulong _rejected_handler = 0;
        private GLib.GenericArray<GLib.Cancellable> owned_operations =
            new GLib.GenericArray<GLib.Cancellable> ();

        public bool is_logged_in { get { return _token != null; } }
        public bool is_expired { get { return _expired; } }
        public User? user { get { return _user; } }
        public string device_id { get { return _device_id; } }

        public signal void logged_in (User user);
        public signal void pre_logout ();
        public signal void logged_out ();
        public signal void session_expired ();
        public signal void session_restored ();

        public SessionManager (ApiClient client, TokenStore tokens, GLib.File device_id_path,
                               GLib.Settings settings, AccountDataWiper? wiper = null) {
            this.client = client;
            this.tokens = tokens;
            this.device_id_path = device_id_path;
            this.settings = settings;
            this.wiper = wiper;
            _rejected_handler = client.transport.token_rejected.connect (on_token_rejected);
            // Synchronous, like the Python oracle: a stable device ID must exist
            // before the window is shown, so an OTP requested while the async
            // token load is still suspended never carries an empty or duplicate ID.
            _device_id = load_or_create_device_id ();
        }

        public async void initialize () {
            // Synchronous, before any await: restart writes must never carry UID 0
            // while the stored owner is known.
            var stored_uid = settings.get_int ("last-user-id");
            if (wiper != null) {
                wiper.set_user_id (stored_uid);
            }
            var generation = _generation;
            string? token = null;
            try {
                token = yield tokens.load ();
            } catch (TokenStoreError error) {
                warning ("Token backend load failed, starting logged out: %s", error.message);
            }
            if (_closed || generation != _generation) {
                return;
            }
            if (token != null && token.length > 0) {
                _token = token;
                client.transport.token = token;
            }
        }

        public async User login_with_credentials (string login, string password,
                                                  GLib.Cancellable? cancellable = null) throws GLib.Error {
            var generation = begin_operation ();
            var operation = own_operation (cancellable);
            var token = yield client.login (login, password, operation);
            return yield finalize_login (token, generation, operation);
        }

        public async OtpChallenge start_otp (GLib.Cancellable? cancellable = null) throws GLib.Error {
            if (_closed) {
                throw new ApiError.CANCELLED ("Session manager is closed");
            }
            var generation = _generation;
            var operation = own_operation (cancellable);
            var body = yield client.get_otp (_device_id, operation);
            check_generation (generation);
            owned_operations.remove (operation);
            try {
                var object = JsonUtils.require_object (body);
                var otp = JsonUtils.object_member (object, "otp");
                if (otp == null || !JsonUtils.has_type (otp, "code", typeof (string))) {
                    throw new ApiError.DECODE ("Missing OTP code");
                }
                return new OtpChallenge (otp.get_string_member ("code"),
                    JsonUtils.double_member (object, "remaining_time", 120.0));
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async User login_with_otp (string code,
                                          GLib.Cancellable? cancellable = null) throws GLib.Error {
            var generation = begin_operation ();
            var operation = own_operation (cancellable);
            var token = yield client.login_otp (code, _device_id, operation);
            return yield finalize_login (token, generation, operation);
        }

        public async User? validate_session (GLib.Cancellable? cancellable = null) throws GLib.Error {
            if (_closed) {
                throw new ApiError.CANCELLED ("Session manager is closed");
            }
            if (_token == null) {
                return null;
            }
            var generation = _generation;
            var operation = own_operation (cancellable);
            var profile = yield client.get_profile (operation);
            check_generation (generation);
            owned_operations.remove (operation);
            var stored_uid = settings.get_int ("last-user-id");
            if (stored_uid != 0 && stored_uid != profile.id) {
                if (wiper != null) {
                    wiper.pause ();
                    if (!wiper.clear_account (stored_uid)) {
                        throw new SessionError.CLEANUP (
                            "Account mismatch cleanup failed for user %d".printf (stored_uid));
                    }
                }
            }
            _user = profile;
            settings.set_int ("last-user-id", profile.id);
            if (wiper != null) {
                wiper.set_user_id (profile.id);
                if (stored_uid != 0 && stored_uid != profile.id) {
                    wiper.resume ();
                }
            }
            return profile;
        }

        public async void logout (GLib.Cancellable? cancellable = null) {
            if (_closed || _logging_out) {
                return;
            }
            var had_session = _token != null || _user != null || _expired;
            _logging_out = true;
            _generation++;
            cancel_owned_operations ();
            pre_logout ();
            if (wiper != null) {
                wiper.pause ();
                if (!wiper.clear_queue_on_logout ()) {
                    warning ("Logout: pending queue cleanup failed, continuing");
                }
                if (!wiper.wipe_local_synced ()) {
                    warning ("Logout: local synced data wipe failed, continuing");
                }
            }
            var operation = new GLib.Cancellable ();
            if (cancellable != null) {
                cancellable.cancelled.connect (() => { operation.cancel (); });
            }
            try {
                yield client.logout (operation);
            } catch (GLib.Error error) {
                message ("Logout server request failed (ignored): %s", error.message);
            }
            _token = null;
            client.transport.token = null;
            _user = null;
            _expired = false;
            try {
                yield tokens.clear ();
            } catch (TokenStoreError error) {
                warning ("Logout: token backend clear failed: %s", error.message);
            }
            settings.set_int ("last-user-id", 0);
            if (wiper != null) {
                wiper.set_user_id (0);
            }
            _logging_out = false;
            if (had_session) {
                logged_out ();
            }
        }

        public void close () {
            if (_closed) {
                return;
            }
            _closed = true;
            _generation++;
            cancel_owned_operations ();
            if (_rejected_handler != 0) {
                GLib.SignalHandler.disconnect (client.transport, _rejected_handler);
                _rejected_handler = 0;
            }
        }

        private uint64 begin_operation () throws ApiError {
            if (_closed) {
                throw new ApiError.CANCELLED ("Session manager is closed");
            }
            return ++_generation;
        }

        private void check_generation (uint64 generation) throws ApiError {
            if (_closed || _logging_out || generation != _generation) {
                throw new ApiError.CANCELLED ("Session operation superseded");
            }
        }

        private GLib.Cancellable own_operation (GLib.Cancellable? cancellable) {
            var operation = new GLib.Cancellable ();
            if (cancellable != null) {
                if (cancellable.is_cancelled ()) {
                    operation.cancel ();
                } else {
                    cancellable.cancelled.connect (() => { operation.cancel (); });
                }
            }
            owned_operations.add (operation);
            return operation;
        }

        private void cancel_owned_operations () {
            for (var i = 0; i < owned_operations.length; i++) {
                owned_operations[i].cancel ();
            }
            owned_operations.remove_range (0, owned_operations.length);
        }

        private async User finalize_login (string token, uint64 generation,
                                           GLib.Cancellable operation) throws GLib.Error {
            check_generation (generation);
            // Persist before exposing any authenticated state; a backend failure
            // must leave the session logged out, never authenticated in memory.
            yield tokens.save (token);
            if (_closed || _logging_out || generation != _generation) {
                // The save landed after a logout or newer login took over.
                // Reconcile the store with the live session so the late write
                // cannot restore a logged-out token or clobber a newer one.
                yield reconcile_token_store (token);
                check_generation (generation);
            }
            _token = token;
            client.transport.token = token;
            User profile;
            try {
                profile = yield client.get_profile (operation);
            } catch (GLib.Error error) {
                yield rollback_login (generation);
                throw error;
            }
            check_generation (generation);
            owned_operations.remove (operation);
            var old_uid = settings.get_int ("last-user-id");
            var was_expired = _expired;
            if (was_expired && old_uid != 0 && old_uid != profile.id && wiper != null) {
                wiper.pause ();
                if (!wiper.clear_account (old_uid)) {
                    yield rollback_login (generation);
                    throw new SessionError.CLEANUP (
                        "Account switch cleanup failed for user %d".printf (old_uid));
                }
            }
            if (wiper != null && !wiper.invalidate_reindex ()) {
                yield rollback_login (generation);
                throw new SessionError.CLEANUP ("Reindex invalidation failed");
            }
            settings.set_int ("last-user-id", profile.id);
            if (wiper != null) {
                wiper.set_user_id (profile.id);
            }
            _user = profile;
            if (was_expired) {
                _expired = false;
                if (wiper != null) {
                    wiper.resume ();
                }
                session_restored ();
            } else {
                logged_in (profile);
            }
            return profile;
        }

        private async void rollback_login (uint64 generation) {
            if (_closed || _logging_out || generation != _generation) {
                return;
            }
            _token = null;
            client.transport.token = null;
            _user = null;
            try {
                yield tokens.clear ();
            } catch (TokenStoreError error) {
                warning ("Could not clear token after failed login: %s", error.message);
            }
            yield reconcile_token_store ("");
        }

        // A real async backend can suspend a store write across a newer login
        // or a logout. Reconcile the store with the live session state so the
        // late write neither wipes a newer token nor leaves a stale one behind;
        // last_written is the value the caller just persisted ("" after a
        // completed clear). After close the state is frozen, so the loop
        // always terminates.
        private async void reconcile_token_store (string last_written) {
            var last_write = last_written;
            while (true) {
                var target = _token;
                if (target == null) {
                    if (last_write == "" || _logging_out) {
                        return;
                    }
                    try {
                        yield tokens.clear ();
                        last_write = "";
                    } catch (TokenStoreError error) {
                        warning ("Could not clear stale token: %s", error.message);
                        return;
                    }
                    continue;
                }
                if (target == last_write) {
                    return;
                }
                try {
                    yield tokens.save (target);
                    last_write = target;
                } catch (TokenStoreError error) {
                    warning ("Could not restore token: %s", error.message);
                    return;
                }
            }
        }

        private void on_token_rejected (string rejected_token, uint64 rejected_generation) {
            if (_logging_out || _closed) {
                return;
            }
            if (_token == null || rejected_token != _token) {
                return;
            }
            if (rejected_generation != client.transport.token_generation) {
                return;
            }
            if (_expired) {
                return;
            }
            _expired = true;
            session_expired ();
        }

        private string load_or_create_device_id () {
            try {
                uint8[] contents;
                string etag;
                if (device_id_path.load_contents (null, out contents, out etag)) {
                    var existing = ((string) contents).strip ();
                    if (existing.length > 0) {
                        return existing;
                    }
                }
            } catch (GLib.Error error) {
                // Missing or unreadable file: fall through and create a new ID.
            }
            var device_id = GLib.Uuid.string_random ();
            try {
                new AtomicFileWriter ().write_bytes (device_id_path, new GLib.Bytes (device_id.data));
            } catch (GLib.Error error) {
                warning ("Could not persist device_id: %s", error.message);
            }
            return device_id;
        }
    }
}