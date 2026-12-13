// SPDX-License-Identifier: GPL-3.0-or-later

[CCode (cheader_filename = "keychain-bridge.h")]
namespace Kitsune.KeychainBridge {
    [CCode (cname = "keychain_load_token")]
    public static extern int load_token (string service, string account,
                                         out owned char? token, out size_t length);
    [CCode (cname = "keychain_save_token")]
    public static extern int save_token (string service, string account, string token);
    [CCode (cname = "keychain_delete_token")]
    public static extern int delete_token (string service, string account);
    [CCode (cname = "keychain_free")]
    public static extern void free (owned char? pointer);
}

namespace Kitsune {
    public class KeychainTokenStore : Object, TokenStore {
        public const string DEFAULT_SERVICE = "net.armatik.Kitsune";
        public const string DEFAULT_USERNAME = "session";
        private const uint OPERATION_TIMEOUT_MS = 5000;

        private delegate int BridgeOperation ();

        private string service;
        private string username;

        public KeychainTokenStore (string service = DEFAULT_SERVICE,
                                   string username = DEFAULT_USERNAME) {
            this.service = service;
            this.username = username;
        }

        public string service_name () { return service; }
        public string account_name () { return username; }

        // The SecItem bridge is synchronous and cannot be interrupted, so
        // each call runs on a worker thread while the async facade waits
        // cooperatively on the cancellable. A hung securityd call therefore
        // surfaces as TIMEOUT after OPERATION_TIMEOUT_MS without blocking the
        // caller: the worker is released (not joined) and finishes on its own,
        // freeing any buffer it allocated. The completion source is attached
        // to the caller's context captured before the thread starts, so the
        // wait works under Adw.Application and custom main contexts too.
        // Calls are not serialized; concurrent operations on one store are
        // last-writer-wins, which is harmless for a single session token.
        private async int run_bridge (BridgeOperation operation,
                                      string failure_verb,
                                      owned char?[]? raw_out) throws TokenStoreError {
            var cancellable = new Cancellable ();
            var timeout = new TimeoutSource (OPERATION_TIMEOUT_MS);
            var done = false;
            var status = 0;
            var thread_error = (GLib.Error?) null;
            var caller_context = MainContext.get_thread_default ();

            timeout.set_callback (() => {
                cancellable.cancel ();
                return Source.REMOVE;
            });
            timeout.attach (caller_context);

            var thread = new Thread<void*> ("keychain-bridge", () => {
                try {
                    status = operation ();
                } catch (GLib.Error error) {
                    thread_error = error;
                }
                var complete = new IdleSource ();
                complete.set_callback (() => {
                    done = true;
                    return Source.REMOVE;
                });
                complete.attach (caller_context);
                return null;
            });

            while (!done && !cancellable.is_cancelled ()) {
                var source = new TimeoutSource (10);
                source.set_callback (() => {
                    return Source.REMOVE;
                });
                source.attach (caller_context);
                while (caller_context.pending ()) {
                    caller_context.iteration (false);
                }
                source.destroy ();
            }
            timeout.destroy ();

            if (!done) {
                // The worker may still write through the captured raw
                // pointer; hand ownership to a late Idle that frees it once
                // the SecItem call finally returns, so nothing leaks.
                if (raw_out != null) {
                    var late = new IdleSource ();
                    late.set_callback (() => {
                        if (raw_out[0] != null) {
                            KeychainBridge.free (raw_out[0]);
                            raw_out[0] = null;
                        }
                        return Source.REMOVE;
                    });
                    late.attach (caller_context);
                }
                throw new TokenStoreError.TIMEOUT ("Keychain %s timed out".printf (failure_verb));
            }
            thread.join ();
            if (thread_error != null) {
                throw new TokenStoreError.BACKEND ("Keychain %s failed: %s",
                                                   failure_verb, thread_error.message);
            }
            return status;
        }

        public async string? load () throws TokenStoreError {
            char? raw = null;
            size_t length = 0;
            BridgeOperation load_op = () => {
                int load_status = KeychainBridge.load_token (service, username,
                                                             out raw, out length);
                return load_status;
            };
            char?[] raw_box = new char?[1];
            raw_box[0] = raw;
            var status = yield run_bridge (load_op, "load", raw_box);
            raw = raw_box[0];
            if (status == -2) {
                return null;
            }
            if (status != 0) {
                throw new TokenStoreError.BACKEND ("Keychain load failed");
            }
            if (raw == null) {
                return null;
            }
            var token = (string) raw;
            KeychainBridge.free (raw);
            return token;
        }

        public async void save (string token) throws TokenStoreError {
            BridgeOperation save_op = () => {
                int save_status = KeychainBridge.save_token (service, username, token);
                return save_status;
            };
            var status = yield run_bridge (save_op, "save", null);
            if (status != 0) {
                throw new TokenStoreError.BACKEND ("Keychain save failed");
            }
        }

        public async void clear () throws TokenStoreError {
            BridgeOperation clear_op = () => {
                int delete_status = KeychainBridge.delete_token (service, username);
                return delete_status;
            };
            var status = yield run_bridge (clear_op, "clear", null);
            if (status != 0) {
                throw new TokenStoreError.BACKEND ("Keychain clear failed");
            }
        }
    }
}
