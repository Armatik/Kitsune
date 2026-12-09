# SPDX-License-Identifier: GPL-3.0-or-later

import subprocess
import sys


result = subprocess.run(
    [sys.argv[1], "--version"],
    capture_output=True,
    text=True,
    check=False,
)

assert result.returncode == 0, result.stderr
assert result.stdout == "1.0.0\n", repr(result.stdout)
