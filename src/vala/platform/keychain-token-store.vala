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

        private string service;
        private string username;

        public KeychainTokenStore (string service = DEFAULT_SERVICE,
                                   string username = DEFAULT_USERNAME) {
            this.service = service;
            this.username = username;
        }

        public string service_name () { return service; }
        public string account_name () { return username; }

        private TimeoutSource arm_operation_timeout (Cancellable cancellable) {
            var timeout = new TimeoutSource (5000);
            timeout.set_callback (() => {
                cancellable.cancel ();
                return Source.REMOVE;
            });
            timeout.attach (MainContext.get_thread_default ());
            return timeout;
        }

        public async string? load () throws TokenStoreError {
            var cancellable = new Cancellable ();
            var timeout = arm_operation_timeout (cancellable);
            char? raw = null;
            size_t length = 0;
            try {
                var status = KeychainBridge.load_token (service, username,
                                                        out raw, out length);
                if (cancellable.is_cancelled ()) {
                    throw new TokenStoreError.TIMEOUT ("Keychain load timed out");
                }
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
                raw = null;
                return token;
            } finally {
                if (raw != null) KeychainBridge.free (raw);
                timeout.destroy ();
            }
        }

        public async void save (string token) throws TokenStoreError {
            var cancellable = new Cancellable ();
            var timeout = arm_operation_timeout (cancellable);
            try {
                var status = KeychainBridge.save_token (service, username, token);
                if (cancellable.is_cancelled ()) {
                    throw new TokenStoreError.TIMEOUT ("Keychain save timed out");
                }
                if (status != 0) {
                    throw new TokenStoreError.BACKEND ("Keychain save failed");
                }
            } finally {
                timeout.destroy ();
            }
        }

        public async void clear () throws TokenStoreError {
            var cancellable = new Cancellable ();
            var timeout = arm_operation_timeout (cancellable);
            try {
                var status = KeychainBridge.delete_token (service, username);
                if (cancellable.is_cancelled ()) {
                    throw new TokenStoreError.TIMEOUT ("Keychain clear timed out");
                }
                if (status != 0) {
                    throw new TokenStoreError.BACKEND ("Keychain clear failed");
                }
            } finally {
                timeout.destroy ();
            }
        }
    }
}
