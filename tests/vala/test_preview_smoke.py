# SPDX-License-Identifier: GPL-3.0-or-later

import os
import subprocess
import sys
import time


def main():
    env = os.environ.copy()
    env["GDK_BACKEND"] = "x11"
    process = subprocess.Popen(
        [sys.argv[1]],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )

    try:
        time.sleep(2)
        returncode = process.poll()
        if returncode is not None:
            stdout, stderr = process.communicate()
            raise AssertionError(
                f"Preview exited early with status {returncode}\n"
                f"stdout:\n{stdout}\nstderr:\n{stderr}"
            )

        process.terminate()
        stdout, stderr = process.communicate(timeout=10)
    except Exception:
        if process.poll() is None:
            process.kill()
            process.communicate()
        raise

    output = stdout + stderr
    if "CRITICAL" in output:
        raise AssertionError(f"Preview logged critical output:\n{output}")


if __name__ == "__main__":
    main()
