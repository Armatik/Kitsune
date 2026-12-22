// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class AndroidTokenStore : Object, TokenStore {
        [CCode (cname = "kitsune_vault_async", finish_name = "kitsune_vault_finish",
                cheader_filename = "session-vault.h")]
        private static extern async string? request (string action, string? token) throws GLib.Error;

        private static async string? run (string action, string? token = null) throws TokenStoreError {
            try {
                return yield request (action, token);
            } catch (GLib.IOError.TIMED_OUT e) {
                throw new TokenStoreError.TIMEOUT ("Android token operation timed out");
            } catch (GLib.Error e) {
                throw new TokenStoreError.BACKEND ("Android token operation failed");
            }
        }

        public async string? load () throws TokenStoreError {
            return yield run ("load");
        }

        public async void save (string token) throws TokenStoreError {
            yield run ("save", token);
        }

        public async void clear () throws TokenStoreError {
            yield run ("clear");
        }
    }
}
