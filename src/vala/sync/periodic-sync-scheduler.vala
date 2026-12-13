// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public delegate bool PeriodicSyncCallback ();

    public interface PeriodicSyncScheduler : Object {
        public abstract void start (owned PeriodicSyncCallback callback);
        public abstract void stop ();
    }

    public class TimeoutPeriodicSyncScheduler : Object, PeriodicSyncScheduler {
        public const uint INTERVAL_SECONDS = 5 * 60;
        private uint source_id = 0;
        private PeriodicSyncCallback? callback = null;

        public void start (owned PeriodicSyncCallback callback) {
            stop ();
            this.callback = (owned) callback;
            source_id = GLib.Timeout.add_seconds (INTERVAL_SECONDS, () => {
                return this.callback != null && this.callback ();
            });
        }

        public void stop () {
            if (source_id != 0) {
                GLib.Source.remove (source_id);
                source_id = 0;
            }
            callback = null;
        }
    }
}
