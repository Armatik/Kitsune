#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

import os
import subprocess
import sys
import tempfile
import uuid

SERVICE_PREFIX = "net.armatik.Kitsune.Test."


def python_cleanup(service, environment):
    try:
        result = subprocess.run(
            [
                sys.executable,
                environment["KITSUNE_SECRET_TEST_HELPER"],
                "clear",
                service,
                "session",
            ],
            env=environment,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=5,
            check=False,
        )
        return result.returncode == 0
    except (KeyError, OSError, subprocess.TimeoutExpired):
        return False


def native_cleanup(executable, environment):
    try:
        cleanup_environment = environment.copy()
        cleanup_environment["KITSUNE_SECRET_TEST_CLEANUP_ONLY"] = "1"
        result = subprocess.run(
            [executable],
            env=cleanup_environment,
            timeout=15,
            check=False,
        )
        return result.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def file_backend_test(executable, environment):
    # Keep both the temporary keyring and its unlock value out of Meson logs.
    # A missing file backend must fail without falling back to a desktop bus.
    with tempfile.TemporaryDirectory(prefix="kitsune-file-backend-") as directory:
        filename = os.path.join(directory, "test.keyring")
        environment.update(
            SECRET_BACKEND="file",
            SECRET_FILE_TEST_PATH=filename,
            SECRET_FILE_TEST_PASSWORD=uuid.uuid4().hex,
            DBUS_SESSION_BUS_ADDRESS=f"unix:path={directory}/no-session-bus",
        )
        result = subprocess.run(
            [executable, "-p", "/secret-token-service/file-backend"],
            env=environment,
            timeout=40,
            check=False,
        )
        return result.returncode or int(not os.path.isfile(filename))


def main():
    executable = sys.argv[1]
    environment = os.environ.copy()
    if environment.get("KITSUNE_SECRET_SERVICE_TEST") != "1":
        return subprocess.run([executable], env=environment, check=False).returncode

    service = SERVICE_PREFIX + str(uuid.uuid4())
    environment["KITSUNE_SECRET_TEST_SERVICE"] = service
    if environment.get("KITSUNE_TEST_FILE_BACKEND") == "1":
        return file_backend_test(executable, environment)

    status = 1
    try:
        if not python_cleanup(service, environment):
            print("Initial Python cleanup failed or timed out", file=sys.stderr)
            return 1
        try:
            result = subprocess.run(
                [executable],
                env=environment,
                timeout=40,
                check=False,
            )
            status = result.returncode
        except subprocess.TimeoutExpired:
            status = 1
    finally:
        native_cleaned = native_cleanup(executable, environment)
        python_cleaned = python_cleanup(service, environment)
        if not python_cleaned:
            print("Final Python cleanup failed or timed out", file=sys.stderr)
        if not native_cleaned or not python_cleaned:
            status = 1
    return status


if __name__ == "__main__":
    raise SystemExit(main())
