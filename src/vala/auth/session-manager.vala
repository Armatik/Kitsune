// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public errordomain SessionError {
        CLEANUP,
        OTP_PENDING,
        OTP_EXPIRED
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

    // A caller can cancel its own request. Session teardown only cancels
    // the child, never a shared UI cancellable. The link lives for one call.
    private class SessionOperation : Object {
        public GLib.Cancellable child = new GLib.Cancellable ();
        private GLib.Cancellable? parent;
        private ulong handler;

        public SessionOperation (GLib.Cancellable? parent) {
            this.parent = parent;
            if (parent != null) {
                // g_cancellable_connect also handles an already cancelled parent.
                handler = parent.connect (child.cancel);
            }
        }

        public void detach () {
            if (handler != 0) {
                parent.disconnect (handler);
                handler = 0;
            }
            parent = null;
        }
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
        private bool verifying_login;
        private bool candidate_persisted;
        private bool paused_for_switch;
        private bool _closed = false;
        private uint64 _generation = 0;
        private uint64 load_serial;
        private ulong _rejected_handler = 0;
        private GLib.GenericArray<SessionOperation> owned_operations =
            new GLib.GenericArray<SessionOperation> ();

        internal uint64 generation { get { return _generation; } }
        internal bool can_sign_out_locally {
            get {
                return !_closed && !_logging_out && !is_logged_in && settings.get_int ("last-user-id") > 0;
            }
        }
        public bool credentials_unavailable { get; private set; }
        // This property reports credential presence. Ownership requires a
        // verified profile as well, and account_pending gates mutations.
        public bool is_logged_in { get { return _token != null; } }
        public bool is_expired { get { return _expired; } }
        public User? user { get { return _user; } }
        public string device_id { get { return _device_id; } }

        // A saved secret can outlive the setting which identifies its owner.
        // Claim guest data before a restored-session pull can start.
        internal signal void guest_library_claimed ();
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

        private bool finish_pending_cleanup () {
            int old_uid = settings.get_int ("cleanup-user-id");
            if (old_uid == 0) {
                return true;
            }
            if (wiper == null || !wiper.clear_account (old_uid)) {
                client.transport.account_pending = true;
                return false;
            }
            settings.set_int ("cleanup-user-id", 0);
            settings.set_int ("last-user-id", 0);
            wiper.set_user_id (0);
            client.transport.account_pending = false;
            return true;
        }

        public async void initialize () {
            if (_closed || _logging_out || _token != null) {
                return;
            }
            // Only the most recent secret lookup can publish a credential,
            // including when the newer lookup reports a missing secret.
            uint64 serial = ++load_serial;
            if (client.transport.token != null) {
                client.transport.token = null;
            }
            if (!finish_pending_cleanup ()) {
                return;
            }
            // Synchronous, before any await: restart writes must never carry UID 0
            // while the stored owner is known.
            var stored_uid = settings.get_int ("last-user-id");
            client.transport.account_pending = stored_uid > 0;
            if (wiper != null) {
                wiper.set_user_id (stored_uid);
            }
            if (settings.get_boolean ("session-logged-out")) {
                return;
            }
            var generation = _generation;
            string? token = null;
            bool unavailable = false;
            try {
                token = yield tokens.load ();
            } catch (TokenStoreError error) {
                unavailable = true;
                debug ("Token backend unavailable (%d)", error.code);
            }
            if (_closed || generation != _generation || serial != load_serial || _token != null) {
                return;
            }
            credentials_unavailable = unavailable;
            if (token != null && token.length > 0) {
                client.transport.account_pending = true;
                _token = token;
                client.transport.token = token;
            } else {
                // A missing secret does not transfer a known account's library
                // to the guest. Only validation or an explicit logout can do so.
                client.transport.account_pending = stored_uid > 0;
            }
        }

        public async User login_with_credentials (string login, string password,
                                                  GLib.Cancellable? cancellable = null) throws GLib.Error {
            var generation = begin_operation ();
            var operation = own_operation (cancellable);
            try {
                var token = yield client.login (login, password, operation.child);
                return yield finalize_login (token, generation, operation);
            } finally {
                release_operation (operation);
            }
        }

        public async OtpChallenge start_otp (GLib.Cancellable? cancellable = null) throws GLib.Error {
            if (_closed || _logging_out) {
                throw new ApiError.CANCELLED ("Session manager is closed");
            }
            var generation = _generation;
            var operation = own_operation (cancellable);
            try {
                var body = yield client.get_otp (_device_id, operation.child);
                check_generation (generation);
                var object = JsonUtils.require_object (body);
                var otp = JsonUtils.object_member (object, "otp");
                if (otp == null || !JsonUtils.has_type (otp, "code", typeof (string))) {
                    throw new ApiError.DECODE ("Missing OTP code");
                }
                return new OtpChallenge (otp.get_string_member ("code"),
                    JsonUtils.double_member (object, "remaining_time", 120.0));
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            } finally {
                release_operation (operation);
            }
        }

        public async User login_with_otp (string code,
                                          GLib.Cancellable? cancellable = null) throws GLib.Error {
            var generation = begin_operation ();
            var operation = own_operation (cancellable);
            try {
                string token;
                try {
                    token = yield client.login_otp (code, _device_id, operation.child);
                } catch (ApiError error) {
                    // Only /otp/login uses 401 for a code awaiting approval.
                    // A rejection while verifying the profile is a real error.
                    if (ApiErrors.has_status (error, 401)) {
                        throw new SessionError.OTP_PENDING ("OTP awaiting approval");
                    }
                    if (ApiErrors.has_status (error, 404)) {
                        throw new SessionError.OTP_EXPIRED ("OTP no longer available");
                    }
                    throw error;
                }
                return yield finalize_login (token, generation, operation);
            } finally {
                release_operation (operation);
            }
        }

        public async User? validate_session (GLib.Cancellable? cancellable = null) throws GLib.Error {
            if (_closed || _logging_out) {
                throw new ApiError.CANCELLED ("Session manager is closed");
            }
            if (!is_logged_in || verifying_login) {
                return null;
            }
            var generation = _generation;
            var operation = own_operation (cancellable);
            try {
                var profile = yield client.get_profile (operation.child);
                check_generation (generation);
                if (!prepare_account (profile.id)) {
                    throw new SessionError.CLEANUP ("Account mismatch cleanup failed");
                }
                activate_account (profile, false);
                return profile;
            } finally {
                release_operation (operation);
            }
        }

        private bool prepare_account (int uid) {
            int stored_uid = settings.get_int ("last-user-id");
            if (stored_uid == 0 || stored_uid == uid) {
                return true;
            }
            client.transport.account_pending = true;
            _user = null;
            if (wiper == null) {
                return true;
            }
            if (!paused_for_switch) {
                wiper.pause ();
                paused_for_switch = true;
            }
            return wiper.clear_account (stored_uid);
        }

        private void activate_account (User profile, bool was_expired) {
            bool guest = settings.get_int ("last-user-id") == 0;
            settings.set_int ("last-user-id", profile.id);
            if (wiper != null) {
                wiper.set_user_id (profile.id);
            }
            _user = profile;
            if (verifying_login) {
                verifying_login = false;
                settings.set_boolean ("session-logged-out", !candidate_persisted);
            }
            credentials_unavailable = false;
            client.transport.account_pending = false;
            if (guest) {
                guest_library_claimed ();
            }
            if (wiper != null && (paused_for_switch || was_expired)) {
                paused_for_switch = false;
                wiper.resume ();
            }
        }

        public async void logout (GLib.Cancellable? cancellable = null) {
            if (_closed || _logging_out) {
                return;
            }
            int old_uid = settings.get_int ("last-user-id");
            bool had_session = (is_logged_in && !verifying_login) || _user != null || _expired || old_uid > 0;
            _logging_out = true;
            // Logout is a local decision. An unavailable secret service must
            // never turn that decision into an implicit login on restart.
            settings.set_boolean ("session-logged-out", true);
            if (wiper != null && old_uid > 0) {
                settings.set_int ("cleanup-user-id", old_uid);
            }
            client.transport.account_pending = true;
            _generation++;
            cancel_owned_operations ();
            if (had_session) {
                pre_logout ();
            }
            if (had_session && wiper != null) {
                wiper.pause ();
                bool queue_ok = wiper.clear_queue_on_logout ();
                bool data_ok = wiper.wipe_local_synced ();
                if (!queue_ok) {
                    warning ("Logout: pending queue cleanup failed, continuing");
                }
                if (!data_ok) {
                    warning ("Logout: local synced data wipe failed, continuing");
                }
                if (queue_ok && data_ok) {
                    settings.set_int ("cleanup-user-id", 0);
                }
            }
            settings.set_int ("last-user-id", 0);
            var operation = own_operation (cancellable);
            try {
                if (is_logged_in && !verifying_login && !client.transport.offline && !operation.child.is_cancelled ()) {
                    yield client.logout (operation.child);
                }
            } catch (GLib.Error error) {
                message ("Logout server request failed (ignored): %d", error.code);
            } finally {
                release_operation (operation);
            }
            verifying_login = false;
            paused_for_switch = false;
            _token = null;
            client.transport.token = null;
            _user = null;
            _expired = false;
            credentials_unavailable = false;
            try {
                yield tokens.clear ();
            } catch (TokenStoreError error) {
                warning ("Logout: token backend clear failed (%d)", error.code);
            }
            if (wiper != null) {
                wiper.set_user_id (0);
            }
            _logging_out = false;
            client.transport.account_pending = settings.get_int ("cleanup-user-id") != 0;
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
            discard_candidate ();
            if (_rejected_handler != 0) {
                GLib.SignalHandler.disconnect (client.transport, _rejected_handler);
                _rejected_handler = 0;
            }
        }

        private uint64 begin_operation () throws ApiError, SessionError {
            if (_closed || _logging_out) {
                throw new ApiError.CANCELLED ("Session manager is closed");
            }
            if (!finish_pending_cleanup ()) {
                throw new SessionError.CLEANUP ("Could not finish previous sign-out");
            }
            _generation++;
            cancel_owned_operations ();
            discard_candidate ();
            return _generation;
        }

        private void check_generation (uint64 generation) throws ApiError {
            if (_closed || _logging_out || generation != _generation) {
                throw new ApiError.CANCELLED ("Session operation superseded");
            }
        }

        private SessionOperation own_operation (GLib.Cancellable? cancellable) {
            var operation = new SessionOperation (cancellable);
            owned_operations.add (operation);
            return operation;
        }

        private void release_operation (SessionOperation operation) {
            operation.detach ();
            owned_operations.remove (operation);
        }

        private void cancel_owned_operations () {
            var pending = owned_operations;
            owned_operations = new GLib.GenericArray<SessionOperation> ();
            for (var i = 0; i < pending.length; i++) {
                pending.get (i).child.cancel ();
            }
        }

        private async User finalize_login (string token, uint64 generation,
                                           SessionOperation operation) throws GLib.Error {
            check_generation (generation);
            // A secret is provisional until the profile and local ownership
            // checks succeed. A crash or failed rollback must never turn it
            // into a restored session on restart.
            bool ignore_previous = settings.get_boolean ("session-logged-out");
            settings.set_boolean ("session-logged-out", true);
            try {
                yield tokens.save (token);
            } catch (TokenStoreError error) {
                // A definite backend refusal leaves the old credential in
                // place. After a timeout the actual write outcome is unknown.
                if (error is TokenStoreError.BACKEND && generation == _generation) {
                    settings.set_boolean ("session-logged-out", ignore_previous);
                }
                throw error;
            }
            if (_closed || _logging_out || generation != _generation) {
                yield reconcile_token_store (token);
                check_generation (generation);
            }
            verifying_login = true;
            candidate_persisted = true;
            client.transport.account_pending = true;
            _user = null;
            _token = token;
            client.transport.token = token;
            User profile;
            try {
                profile = yield client.get_profile (operation.child);
                check_generation (generation);
                if (!prepare_account (profile.id)) {
                    throw new SessionError.CLEANUP ("Account switch cleanup failed");
                }
                if (wiper != null && !wiper.invalidate_reindex ()) {
                    throw new SessionError.CLEANUP ("Reindex invalidation failed");
                }
            } catch (GLib.Error error) {
                yield rollback_login (generation, token);
                throw error;
            }
            bool was_expired = _expired;
            _expired = false;
            activate_account (profile, was_expired);
            if (was_expired) {
                session_restored ();
            } else {
                logged_in (profile);
            }
            return profile;
        }

        private void discard_candidate () {
            if (!verifying_login) {
                return;
            }
            verifying_login = false;
            _token = null;
            client.transport.token = null;
            client.transport.account_pending = settings.get_int ("last-user-id") != 0;
            _user = null;
        }

        private async void rollback_login (uint64 generation, string token) {
            if (_closed || _logging_out || generation != _generation) {
                if (!_logging_out) {
                    yield reconcile_token_store (token);
                }
                return;
            }
            discard_candidate ();
            try {
                yield tokens.clear ();
            } catch (TokenStoreError error) {
                warning ("Could not clear token after failed login (%d)", error.code);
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
            while (!_logging_out) {
                var target = _token;
                if ((target ?? "") == last_write) {
                    return;
                }
                var generation = _generation;
                try {
                    if (target == null) {
                        yield tokens.clear ();
                    } else {
                        yield tokens.save (target);
                    }
                    last_write = target ?? "";
                } catch (TokenStoreError error) {
                    // The keyring may now hold a superseded credential. The
                    // live session is still valid, but that value cannot be
                    // restored on a future launch.
                    if (generation == _generation && target == _token) {
                        candidate_persisted = false;
                        settings.set_boolean ("session-logged-out", true);
                    }
                    warning ("Could not reconcile token store (%d)", error.code);
                    return;
                }
            }
        }

        private void on_token_rejected (string rejected_token, uint64 rejected_generation) {
            if (_logging_out || _closed || verifying_login) {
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
                warning ("Could not persist device_id (%d)", error.code);
            }
            return device_id;
        }
    }
}
