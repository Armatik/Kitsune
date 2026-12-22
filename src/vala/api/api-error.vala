// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public errordomain ApiError {
        TRANSPORT,
        TIMEOUT,
        CANCELLED,
        HTTP_CLIENT,
        HTTP_SERVER,
        AUTHORIZATION,
        DECODE,
        SIZE,
        DNS,
        TLS,
        RATE_LIMIT
    }

    // The transport puts the HTTP status, and never the body or a URL, into
    // these errors. The last status on the transport may belong to another
    // concurrent request, so interpret only the error of this operation.
    public class ApiErrors : Object {
        public static bool has_status (GLib.Error error, uint status) {
            return (error is ApiError.AUTHORIZATION || error is ApiError.HTTP_CLIENT ||
                    error is ApiError.HTTP_SERVER || error is ApiError.RATE_LIMIT) &&
                error.message == "HTTP %u".printf (status);
        }
    }
}
