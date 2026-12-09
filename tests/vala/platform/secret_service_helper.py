#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

import sys

from keyring.backends.SecretService import Keyring
from keyring.errors import PasswordDeleteError


def main():
    mode, service, username = sys.argv[1:4]
    store = Keyring()
    value = sys.stdin.read()

    if mode == "save":
        store.set_password(service, username, value)
    elif mode == "expect-value":
        if store.get_password(service, username) != value:
            return 2
    elif mode == "expect-absent":
        if store.get_password(service, username) is not None:
            return 2
    elif mode == "clear":
        try:
            store.delete_password(service, username)
        except PasswordDeleteError:
            pass
    else:
        return 64
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
