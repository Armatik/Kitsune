// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public delegate bool IdleScanCallback (bool initial);

    public interface IdleScanScheduler : Object {
        public abstract void start (uint initial_delay_seconds, uint hourly_interval_seconds,
                                    owned IdleScanCallback callback);
        public abstract void stop ();
    }

    public class TimeoutIdleScanScheduler : Object, IdleScanScheduler {
        private uint initial_source_id = 0;
        private uint hourly_source_id = 0;
        private IdleScanCallback? callback = null;

        public void start (uint initial_delay_seconds, uint hourly_interval_seconds,
                           owned IdleScanCallback callback) {
            stop ();
            this.callback = (owned) callback;
            initial_source_id = GLib.Timeout.add_seconds (initial_delay_seconds, () => {
                initial_source_id = 0;
                return this.callback != null && this.callback (true);
            });
            hourly_source_id = GLib.Timeout.add_seconds (hourly_interval_seconds, () => {
                return this.callback != null && this.callback (false);
            });
        }

        public void stop () {
            if (initial_source_id != 0) {
                GLib.Source.remove (initial_source_id);
                initial_source_id = 0;
            }
            if (hourly_source_id != 0) {
                GLib.Source.remove (hourly_source_id);
                hourly_source_id = 0;
            }
            callback = null;
        }
    }
}
