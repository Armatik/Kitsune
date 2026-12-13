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
        // surfaces as TIMEOUT after OPERATION_TIMEOUT_MS instead of blocking
        // the caller forever; the abandoned worker thread is reclaimed when
        // its SecItem call eventually returns.
        private async int run_bridge (BridgeOperation operation,
                                      string failure_verb) throws TokenStoreError {
            var cancellable = new Cancellable ();
            var timeout = new TimeoutSource (OPERATION_TIMEOUT_MS);
            var done = false;
            var status = 0;
            var thread_error = (GLib.Error?) null;

            timeout.set_callback (() => {
                cancellable.cancel ();
                return Source.REMOVE;
            });
            timeout.attach (MainContext.get_thread_default ());

            var thread = new Thread<void*> ("keychain-bridge", () => {
                try {
                    status = operation ();
                } catch (GLib.Error error) {
                    thread_error = error;
                }
                Idle.add (() => {
                    done = true;
                    return Source.REMOVE;
                });
                return null;
            });

            while (!done && !cancellable.is_cancelled ()) {
                var source = new TimeoutSource (10);
                source.set_callback (() => {
                    return Source.REMOVE;
                });
                source.attach (MainContext.get_thread_default ());
                var context = MainContext.get_thread_default ();
                while (context.pending ()) {
                    context.iteration (false);
                }
                source.destroy ();
            }
            timeout.destroy ();
            thread.join ();

            if (!done) {
                throw new TokenStoreError.TIMEOUT ("Keychain %s timed out".printf (failure_verb));
            }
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
            var status = yield run_bridge (load_op, "load");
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
            var status = yield run_bridge (save_op, "save");
            if (status != 0) {
                throw new TokenStoreError.BACKEND ("Keychain save failed");
            }
        }

        public async void clear () throws TokenStoreError {
            BridgeOperation clear_op = () => {
                int delete_status = KeychainBridge.delete_token (service, username);
                return delete_status;
            };
            var status = yield run_bridge (clear_op, "clear");
            if (status != 0) {
                throw new TokenStoreError.BACKEND ("Keychain clear failed");
            }
        }
    }
}
