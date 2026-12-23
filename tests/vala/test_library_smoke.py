# SPDX-License-Identifier: GPL-3.0-or-later

import ctypes
import json
import os
import socket
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

from test_slice_smoke import COMMENTS_PATH, EMPTY_COMMENTS, X11, use_catalog_navigation, wait_for
from test_auth_sync_smoke import hold_click

EPISODE_ID = "00000000-0000-0000-0000-000000000001"
STORAGE_PROFILE = os.environ.get("KITSUNE_TEST_STORAGE_PROFILE", "kitsune")

CATALOG_BODY = json.dumps({
    "data": [{"id": 1, "alias": "smoke-release", "name": {"main": "Slice Smoke"},
              "poster": {"src": "/poster.png", "preview": "/poster.png"},
              "type": {"value": "TV"}, "year": 2026}],
    "meta": {"pagination": {"current_page": 1, "total_pages": 1, "total": 1}},
}).encode()


class LibraryFixtureServer:
    def __init__(self, fixture_dir):
        self.fixture_dir = Path(fixture_dir)
        self.requests = []
        self.lock = threading.Lock()
        fixture_dir = self.fixture_dir
        requests = self.requests
        lock = self.lock
        release_body = (fixture_dir / "release.json").read_bytes()
        poster_body = (fixture_dir / "poster.png").read_bytes()

        class Handler(BaseHTTPRequestHandler):
            def record(self):
                with lock:
                    requests.append((self.command, urlsplit(self.path).path))

            def respond(self, body, content_type):
                self.send_response(200)
                self.send_header("Content-Type", content_type)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_GET(self):
                self.record()
                path = urlsplit(self.path).path
                if path == "/anime/catalog/releases":
                    self.respond(CATALOG_BODY, "application/json")
                elif path in ("/anime/releases/smoke-release", "/anime/releases/1"):
                    self.respond(release_body, "application/json")
                elif path == COMMENTS_PATH:
                    self.respond(EMPTY_COMMENTS, "application/json")
                elif path.startswith("/anime/franchises/release/"):
                    self.respond(b"[]", "application/json")
                elif path == "/poster.png":
                    self.respond(poster_body, "image/png")
                else:
                    self.send_error(404)

            def do_POST(self):
                self.record()
                self.send_error(501)

            do_PUT = do_POST
            do_DELETE = do_POST
            do_PATCH = do_POST

            def log_message(self, format, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    @property
    def base_url(self):
        host, port = self.server.server_address
        return f"http://{host}:{port}"

    def snapshot(self):
        with self.lock:
            return list(self.requests)

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)


def dead_loopback_url():
    sock = socket.socket()
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
    sock.close()
    return f"http://127.0.0.1:{port}"


def seed_profile(home, release_body, *, favorites, watching, cached, positions):
    data = Path(home) / "data" / STORAGE_PROFILE
    cache = Path(home) / "cache" / STORAGE_PROFILE / "releases"
    data.mkdir(parents=True, exist_ok=True)
    cache.mkdir(parents=True, exist_ok=True)
    tags = {"tags": [
        {"id": "favorites", "name": "Favorites", "icon_type": "emoji", "icon_value": "⭐",
         "builtin": True, "order": 0, "releases": favorites, "color": "#e5a50a"},
        {"id": "watching", "name": "Watching", "icon_type": "emoji", "icon_value": "🎬",
         "builtin": True, "order": 1, "releases": watching, "color": "#dc8add"},
    ]}
    (data / "tags.json").write_text(json.dumps(tags))
    if cached:
        (cache / "1.json").write_bytes(release_body)
    if positions:
        (data / "watch_positions.json").write_text(json.dumps({
            "version": 2,
            "entries": {"1_1.0": {"pos": -1, "episode_id": EPISODE_ID,
                                   "updated_at": 1700000000.0}},
        }))


def favorites_contains(home, release_id):
    path = Path(home) / "data" / STORAGE_PROFILE / "tags.json"
    if not path.exists():
        return False
    try:
        tags = json.loads(path.read_text())["tags"]
    except (ValueError, KeyError):
        return False
    return any(tag["id"] == "favorites" and release_id in tag.get("releases", [])
               for tag in tags)


def window_mapped(x11):
    try:
        x11.find_window()
    except AssertionError:
        return False
    return True


def click(x11, x, y):
    window, attributes = x11.find_window()
    root_x = ctypes.c_int()
    root_y = ctypes.c_int()
    child = ctypes.c_ulong()
    if not x11.x11.XTranslateCoordinates(x11.display, window, x11.root,
            x, y, ctypes.byref(root_x), ctypes.byref(root_y), ctypes.byref(child)):
        return
    x11.x11.XRaiseWindow(x11.display, window)
    x11.x11.XSetInputFocus(x11.display, window, 1, 0)
    x11.xtst.XTestFakeMotionEvent(x11.display, 0, root_x.value, root_y.value, 0)
    x11.xtst.XTestFakeButtonEvent(x11.display, 1, 1, 0)
    x11.x11.XFlush(x11.display)
    # Sidebar rows and tag cards only react to a press-hold-release, not an
    # instant click.
    time.sleep(0.2)
    x11.xtst.XTestFakeButtonEvent(x11.display, 1, 0, 0)
    x11.x11.XFlush(x11.display)


def drive_until(x11, steps, predicate, requests, timeout=25, settle=0.25):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        for x, y in steps:
            click(x11, x, y)
            time.sleep(settle)
        if predicate():
            return
        time.sleep(settle)
    raise AssertionError(f"Timed out driving UI; requests={requests()}")


def run_mode(binary, fixture_dir, mode, narrow, offline):
    fixture = LibraryFixtureServer(fixture_dir)
    release_body = (Path(fixture_dir) / "release.json").read_bytes()
    try:
        with tempfile.TemporaryDirectory(prefix=f"kitsune-library-{mode}-") as home:
            seed_profile(home, release_body,
                         favorites=[1] if offline else [],
                         watching=[] if offline else [1],
                         cached=offline, positions=offline)
            env = os.environ.copy()
            env.update({
                "GDK_BACKEND": "x11",
                "GSETTINGS_BACKEND": "memory",
                "HOME": home,
                "XDG_DATA_HOME": str(Path(home) / "data"),
                "XDG_CACHE_HOME": str(Path(home) / "cache"),
                "XDG_CONFIG_HOME": str(Path(home) / "config"),
                "KITSUNE_API_BASE_URL": dead_loopback_url() if offline else fixture.base_url,
                "KITSUNE_MEDIA_BASE_URL": fixture.base_url,
            })
            if narrow:
                env["KITSUNE_WINDOW_WIDTH"] = "480"
            else:
                env.pop("KITSUNE_WINDOW_WIDTH", None)
            use_catalog_navigation(env)
            process = subprocess.Popen([binary], env=env, stdout=subprocess.PIPE,
                                       stderr=subprocess.PIPE, text=True)
            started = time.monotonic()
            try:
                wait_for(process, f"{mode} window", lambda: window_mapped(x11), fixture.snapshot)
                time.sleep(1.0)
                _, attributes = x11.find_window()
                width = attributes.width
                height = attributes.height
                if offline:
                    if narrow:
                        # The drag pill opens the upstream grid sheet; its
                        # fourth-grid Favorites button opens the tags view.
                        nav_steps = [(width // 2, 454), (410, 285)]
                    else:
                        # Sidebar rows are ~56px tall starting below the
                        # header: the Tags row sits at ~(200, 220) at the
                        # default 900x600 window; the first tag card
                        # (Favorites) is at ~(340, 220) inside the tags view.
                        nav_steps = [(200, 220), (340, 220)]
                    if narrow:
                        for step in nav_steps:
                            hold_click(x11, *step)
                            time.sleep(1.0)
                        card_nav_steps = [(30, 100)]
                    else:
                        card_nav_steps = nav_steps
                    drive_until(x11, card_nav_steps,
                                lambda: any(path == "/poster.png" for _, path in fixture.snapshot()),
                                fixture.snapshot, settle=1.0 if narrow else 0.25)
                    # The release card lives at ~(340, 290) in the wide tag
                    # releases view and ~(85, 100) in the narrow one; the
                    # favorite star is at ~(width - 160, 22) wide and
                    # ~(300, 28) narrow.
                    if narrow:
                        card_steps = [(85, 100)]
                        fav_x = 300
                    else:
                        card_steps = [(340, 290)]
                        fav_x = width - 160
                    drive_until(x11, card_steps + [(fav_x, 28 if narrow else 22)],
                                lambda: not favorites_contains(home, 1), fixture.snapshot,
                                settle=1.0 if narrow else 0.25)
                    assert not any(path.startswith("/anime/") for _, path in fixture.snapshot()), \
                        fixture.snapshot()
                else:
                    release_deadline = time.monotonic() + 20
                    while True:
                        x11.click_first_card(narrow)
                        try:
                            wait_for(process, f"{mode} release",
                                     lambda: any(path.startswith("/anime/releases/")
                                                 for _, path in fixture.snapshot()),
                                     fixture.snapshot, timeout=2)
                            break
                        except AssertionError:
                            if process.poll() is not None or time.monotonic() >= release_deadline:
                                raise
                    fav_x = width - 166
                    drive_until(x11, [(fav_x, 28)],
                                lambda: favorites_contains(home, 1), fixture.snapshot)
                remaining = 2 - (time.monotonic() - started)
                if remaining > 0:
                    time.sleep(remaining)
                if process.poll() is not None:
                    raise AssertionError(f"{mode} process did not remain alive for at least two seconds")
            finally:
                if process.poll() is None:
                    process.terminate()
                try:
                    stdout, stderr = process.communicate(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    stdout, stderr = process.communicate()
            output = stdout + stderr
            if "CRITICAL" in output:
                raise AssertionError(f"{mode} logged critical output:\n{output}")
            requests = fixture.snapshot()
            non_get = [entry for entry in requests if entry[0] != "GET"]
            assert not non_get, f"{mode} issued non-GET requests: {non_get}"
            print(f"{mode} requests: {json.dumps(requests)}", flush=True)
    finally:
        fixture.close()


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: test_library_smoke.py BINARY FIXTURE_DIR")
    global x11
    try:
        x11 = X11()
    except OSError as error:
        print(f"SKIP: X11/XTest libraries unavailable: {error}")
        return 77
    try:
        for mode, narrow, offline in (
            ("wide-offline", False, True),
            ("wide-online", False, False),
            ("narrow-offline", True, True),
        ):
            run_mode(sys.argv[1], sys.argv[2], mode, narrow, offline)
    finally:
        x11.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
