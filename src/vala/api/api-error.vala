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
        SIZE
    }
}
