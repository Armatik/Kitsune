// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // Android test builds require a fresh sign-in after process death.
    internal class AndroidTokenStore : Object, TokenStore {
        private string? token;

        public async string? load () throws TokenStoreError {
            return token;
        }

        public async void save (string token) throws TokenStoreError {
            this.token = token;
        }

        public async void clear () throws TokenStoreError {
            token = null;
        }
    }
}
