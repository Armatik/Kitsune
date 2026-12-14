# SPDX-License-Identifier: GPL-3.0-or-later

import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time


def unreachable_loopback_url():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    return f"http://127.0.0.1:{port}"


def snapshot(path):
    if not path.exists():
        return None
    return (path.stat().st_mtime_ns, sorted(p.name for p in path.iterdir()))


def main():
    real_cache = Path(os.environ.get("XDG_CACHE_HOME", str(Path.home() / ".cache")))
    profile_cache = real_cache / os.environ.get("KITSUNE_TEST_STORAGE_PROFILE", "kitsune")
    before = snapshot(profile_cache)

    with tempfile.TemporaryDirectory(prefix="kitsune-preview-") as home:
        env = os.environ.copy()
        env.update({
            "GDK_BACKEND": "x11",
            "GSETTINGS_BACKEND": "memory",
            "HOME": home,
            "XDG_DATA_HOME": str(Path(home) / "data"),
            "XDG_CACHE_HOME": str(Path(home) / "cache"),
            "XDG_CONFIG_HOME": str(Path(home) / "config"),
            "KITSUNE_API_BASE_URL": unreachable_loopback_url(),
        })
        env.pop("KITSUNE_MEDIA_BASE_URL", None)
        process = subprocess.Popen(
            [sys.argv[1]],
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        started = time.monotonic()

        try:
            time.sleep(2)
            returncode = process.poll()
            if returncode is not None:
                stdout, stderr = process.communicate()
                raise AssertionError(
                    f"Preview exited early with status {returncode}\n"
                    f"stdout:\n{stdout}\nstderr:\n{stderr}"
                )

            child_env = dict(
                item.split(b"=", 1)
                for item in Path(f"/proc/{process.pid}/environ").read_bytes().split(b"\0")
                if b"=" in item
            )
            for key in ("HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME"):
                value = child_env[key.encode()].decode()
                if not value.startswith(home):
                    raise AssertionError(f"Preview {key}={value} escapes the temp home {home}")
            api_url = child_env[b"KITSUNE_API_BASE_URL"].decode()
            if not api_url.startswith("http://127.0.0.1:"):
                raise AssertionError(f"Preview API base URL is not loopback: {api_url}")
            print(f"preview child env verified: HOME={child_env[b'HOME'].decode()} "
                  f"api={api_url}", flush=True)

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

    after = snapshot(profile_cache)
    if after != before:
        raise AssertionError(
            f"Preview touched the real user cache {profile_cache}: "
            f"before={before} after={after}"
        )

    print(f"preview home: {home}", flush=True)
    print(f"preview api: {env['KITSUNE_API_BASE_URL']} (unreachable loopback)", flush=True)
    print(f"preview lifetime: {time.monotonic() - started:.3f}s", flush=True)


if __name__ == "__main__":
    main()
