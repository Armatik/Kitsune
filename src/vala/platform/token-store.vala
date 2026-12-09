// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public errordomain TokenStoreError {
        BACKEND,
        TIMEOUT
    }

    public interface TokenStore : Object {
        public abstract async string? load () throws TokenStoreError;
        public abstract async void save (string token) throws TokenStoreError;
        public abstract async void clear () throws TokenStoreError;
    }
}
