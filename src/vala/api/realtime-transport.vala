// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public interface RealtimeTransport : Object {
        public signal void counts_received (Kitsune.WatchingCounts counts);
        public signal void disconnected ();
        public signal void subscription_rejected ();

        public abstract async void subscribe_release (int release_id,
            GLib.Object? cancellable = null) throws GLib.Error;
        public virtual uint retry_after_seconds () { return 0; }
        public abstract void close ();
    }
}
