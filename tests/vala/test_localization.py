#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
import os
import subprocess
import sys

binary, locale_dir = sys.argv[1:3]
for locale, language in (("C", "C"), ("ru_RU.UTF-8", "ru")):
    env = os.environ.copy()
    env.update({"LC_ALL": locale, "LANGUAGE": language, "GSETTINGS_BACKEND": "memory"})
    subprocess.run([binary, locale_dir], check=True, env=env)
