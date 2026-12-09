// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal delegate void RequestCompletion (ApiResponse? response, ApiError? error);

    internal class RequestState : Object {
        internal GLib.Cancellable child = new GLib.Cancellable ();

        private GLib.Cancellable? caller;
        private ulong caller_cancelled_id = 0;
        private uint timeout_id = 0;
        private bool completed = false;
        private RequestCompletion? completion;

        internal RequestState (GLib.Cancellable? caller, uint timeout_ms, owned RequestCompletion completion) {
            this.caller = caller;
            this.completion = (owned) completion;
            if (caller != null) {
                caller_cancelled_id = caller.cancelled.connect (on_caller_cancelled);
            }
            timeout_id = GLib.Timeout.add (timeout_ms, on_timeout);
            if (caller != null && caller.is_cancelled ()) {
                on_caller_cancelled ();
            }
        }

        ~RequestState () {
            remove_sources ();
        }

        internal bool succeed (ApiResponse response) {
            return finish (response, null);
        }

        internal bool fail (ApiError error) {
            return finish (null, error);
        }

        private void on_caller_cancelled () {
            caller_cancelled_id = 0;
            child.cancel ();
            finish (null, new ApiError.CANCELLED ("Request cancelled by caller"));
        }

        private bool on_timeout () {
            timeout_id = 0;
            child.cancel ();
            finish (null, new ApiError.TIMEOUT ("Request timed out"));
            return GLib.Source.REMOVE;
        }

        private bool finish (ApiResponse? response, ApiError? error) {
            if (completed) {
                return false;
            }
            completed = true;
            remove_sources ();
            if (completion != null) {
                completion (response, error);
                completion = null;
            }
            return true;
        }

        private void remove_sources () {
            if (timeout_id != 0) {
                GLib.Source.remove (timeout_id);
                timeout_id = 0;
            }
            if (caller != null && caller_cancelled_id != 0) {
                caller.disconnect (caller_cancelled_id);
                caller_cancelled_id = 0;
            }
        }
    }
}
