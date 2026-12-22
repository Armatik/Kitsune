// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public enum RequestPriority {
        INTERACTIVE,
        BACKGROUND
    }

    internal enum RequestIdentity {
        SESSION,
        ANONYMOUS
    }

    // One HTTP exchange, possibly shared by several consumers. A caller's
    // Cancellable is never passed directly to Soup.
    internal class RequestState : Object {
        internal string method;
        internal string path;
        internal Json.Node? body;
        internal RequestPriority priority;
        internal bool mutation;
        internal RequestIdentity identity;
        internal uint64 generation;
        internal uint64 revision;
        internal uint subscribers;
        internal bool started;
        internal Cancellable child = new Cancellable ();
        internal ApiResponse? response;
        internal ApiError? error;
        internal signal void finished ();

        internal RequestState (string method, string path, Json.Node? body,
                               RequestPriority priority, bool mutation, RequestIdentity identity,
                               uint64 generation, uint64 revision) {
            this.method = method;
            this.path = path;
            this.body = body;
            this.priority = priority;
            this.mutation = mutation;
            this.identity = identity;
            this.generation = generation;
            this.revision = revision;
        }
    }
}
