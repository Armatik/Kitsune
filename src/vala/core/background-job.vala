// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // A one-shot CPU job. The worker accesses only its owned inputs and
    // publishes its result when GTask returns on the caller's main context.
    internal abstract class BackgroundJob : Object {
        protected abstract void compute (Cancellable? cancel) throws Error;

        private static void worker (Task task, Object source, void* data, Cancellable? cancel) {
            if (task.return_error_if_cancelled ()) {
                return;
            }
            try {
                ((BackgroundJob) source).compute (cancel);
                task.return_boolean (true);
            } catch (Error error) {
                task.return_error ((owned) error);
            }
        }

        internal async void run (Cancellable? cancel = null) throws Error {
            var task = new Task (this, cancel, () => { run.callback (); });
            task.run_in_thread (worker);
            yield;
            task.propagate_boolean ();
        }
    }

    internal class JsonReadJob : BackgroundJob {
        private Bytes bytes;
        private Json.Node? result;
        private bool immutable;
        internal JsonReadJob (Bytes bytes, bool immutable = true) {
            this.bytes = bytes;
            this.immutable = immutable;
        }

        protected override void compute (Cancellable? cancel) throws Error {
            result = JsonUtils.parse_document (bytes.get_data (), immutable);
        }

        internal async Json.Node parse (Cancellable? cancel = null) throws Error {
            if (bytes.get_size () >= 64 * 1024) {
                yield run (cancel);
            } else {
                compute (cancel);
            }
            return (owned) result;
        }
    }
}
