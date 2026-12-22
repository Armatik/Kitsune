# SPDX-License-Identifier: GPL-3.0-or-later
"""Phase 5 player acceptance: real HLS + direct media playback against a
loopback fixture server, wide and narrow, logged-out and logged-in flush.
No live network; isolated stable profile only."""

import ctypes
import json
import os
import selectors
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from test_slice_smoke import COMMENTS_PATH, EMPTY_COMMENTS, X11, XWindowAttributes, wait_for
from test_auth_sync_smoke import (
    APPLICATION_ID, PrivateBus, make_profile, launch_app, stop_app,
    credentials_login, position_entries, queue_ops, click, press, drive_until,
    wait_window, screenshot, request_path, HISTORY_PATH, EMPTY_HISTORY, RATING_PATH, NO_RATING,
    CONTROL_ALLOWED, LOGIN_ALLOWED, assert_allowlist,
)

MEDIA_DIR = HERE.parent / "fixtures" / "media"
MEDIA_FILES = {"/media/" + file.relative_to(MEDIA_DIR).as_posix(): file
               for file in MEDIA_DIR.rglob("*") if file.is_file()}
WIDE_EPISODE_ROW = (400, 557)
# In the narrow layout the search field occupies a separate row above e1.
NARROW_EPISODE_ROW = (240, 500)
WIDE_LOGIN_ROW = (110, 600 - 37)
WIDE_CATALOG_ROW = (110, 81)
PLAY_TIME = 6
WM_PID_TIMEOUT = 10


class PlayerX11(X11):
    def find_window(self):
        candidates = []

        def visit(window):
            name = ctypes.c_char_p()
            if self.x11.XFetchName(self.display, window, ctypes.byref(name)) and name:
                title = name.value.decode("utf-8", "replace")
                self.x11.XFree(name)
                if title == "Kitsune":
                    attributes = XWindowAttributes()
                    if self.x11.XGetWindowAttributes(self.display, window,
                            ctypes.byref(attributes)) and attributes.map_state == 2:
                        candidates.append((window, attributes))
            for child in self.children(window):
                visit(child)

        visit(self.root)
        if len(candidates) != 1:
            raise AssertionError(f"Expected one mapped Kitsune window, found {len(candidates)}")
        return candidates[0]


class PlayerFixture:
    """Loopback API + media server; release URLs use the bound port."""

    def __init__(self, fixture_dir):
        self.fixture_dir = Path(fixture_dir)
        self.requests = []
        self.lock = threading.Lock()
        self.timecode_bodies = []
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def record(self):
                path = request_path(self.path)
                with outer.lock:
                    outer.requests.append((self.command, path, self.headers.get("Host", "")))
                return path

            def send_bytes(self, body, content_type, code=200, headers=None):
                self.send_response(code)
                self.send_header("Content-Type", content_type)
                self.send_header("Content-Length", str(len(body)))
                for name, value in (headers or {}).items():
                    self.send_header(name, value)
                self.end_headers()
                if body:
                    self.wfile.write(body)

            def do_GET(self):
                path = self.record()
                if path == "/anime/catalog/releases":
                    self.send_bytes(outer.catalog_body(), "application/json")
                elif path in ("/anime/releases/smoke-release", "/anime/releases/1"):
                    self.send_bytes(outer.release_body(), "application/json")
                elif path == COMMENTS_PATH:
                    self.send_bytes(EMPTY_COMMENTS, "application/json")
                elif path == RATING_PATH:
                    self.send_bytes(NO_RATING, "application/json")
                elif path == HISTORY_PATH:
                    self.send_bytes(EMPTY_HISTORY, "application/json")
                elif path.startswith("/anime/franchises/release/"):
                    self.send_bytes(b"[]", "application/json")
                elif path == "/poster.png":
                    self.send_bytes((outer.fixture_dir / "poster.png").read_bytes(), "image/png")
                elif path in MEDIA_FILES:
                    file = MEDIA_FILES[path]
                    name = file.name
                    if file.is_file():
                        ctype = "application/vnd.apple.mpegurl" if name.endswith(".m3u8") \
                            else "video/MP2T" if name.endswith(".ts") else "application/octet-stream"
                        body = file.read_bytes()
                        headers = {"Accept-Ranges": "bytes"}
                        code = 200
                        byte_range = self.headers.get("Range", "")
                        if byte_range.startswith("bytes="):
                            first, _, last = byte_range[6:].partition("-")
                            start = int(first)
                            end = int(last) if last else len(body) - 1
                            end = min(end, len(body) - 1)
                            if start > end or start >= len(body):
                                self.send_error(416)
                                return
                            headers["Content-Range"] = f"bytes {start}-{end}/{len(body)}"
                            body = body[start:end + 1]
                            code = 206
                        self.send_bytes(body, ctype, code, headers)
                    else:
                        self.send_error(404)
                elif path == "/accounts/users/me/profile":
                    self.send_bytes(b'{"id":7,"login":"u","nickname":"Fox"}', "application/json")
                elif path in ("/accounts/users/me/favorites/ids",
                              "/accounts/users/me/collections/ids",
                              "/accounts/users/me/views/timecodes"):
                    self.send_bytes(b"[]", "application/json")
                else:
                    self.send_error(404)

            def do_POST(self):
                path = self.record()
                length = int(self.headers.get("Content-Length", 0) or 0)
                body = self.rfile.read(length) if length else b""
                if path == "/accounts/users/auth/login":
                    self.send_bytes(b'{"token":"fixture-token"}', "application/json")
                elif path == "/accounts/users/me/views/timecodes":
                    with outer.lock:
                        outer.timecode_bodies.append(json.loads(body))
                    self.send_bytes(b"", "application/json", 204)
                elif path == "/accounts/users/me/collections":
                    self.send_bytes(b"", "application/json", 204)
                elif path == "/accounts/users/auth/logout":
                    self.send_bytes(b"", "application/json", 204)
                else:
                    self.send_error(501)

            do_DELETE = do_POST

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    @property
    def base_url(self):
        return "http://127.0.0.1:%d" % self.server.server_address[1]

    @property
    def host(self):
        return "127.0.0.1:%d" % self.server.server_address[1]

    def catalog_body(self):
        return json.dumps({
            "data": [{"id": 1, "alias": "smoke-release", "name": {"main": "Player Smoke"},
                      "poster": {"src": "/poster.png", "preview": "/poster.png"},
                      "type": {"value": "TV"}, "year": 2026}],
            "meta": {"pagination": {"current_page": 1, "total_pages": 1, "total": 1}},
        }).encode()

    def release_body(self):
        base = self.base_url
        return json.dumps({
            "id": 1, "alias": "smoke-release", "name": {"main": "Player Smoke"},
            "poster": {"src": "/poster.png"}, "type": {"value": "TV"}, "year": 2026,
            "episodes_total": 2, "is_ongoing": False,
            "episodes": [
                {"id": "e1", "name": "One", "ordinal": 1, "sort_order": 1,
                 "duration": 12, "hls_720": base + "/media/hls/master.m3u8"},
                {"id": "e2", "name": "Two", "ordinal": 2, "sort_order": 2,
                 "duration": 12, "hls_720": base + "/media/clip.ogg"},
            ],
        }).encode()

    def snapshot(self):
        with self.lock:
            return list(self.requests)

    def count(self, method, path):
        return sum(1 for m, p, _ in self.snapshot() if m == method and p == path)

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)


def open_release_and_play(x11, fixture, narrow, from_profile=False):
    drive_until(x11, [], lambda: fixture.count("GET", "/poster.png") > 0,
                fixture.snapshot, timeout=25)
    _, attrs = wait_window(x11)
    card = (attrs.width // 2 if narrow else int(attrs.width * 0.39),
            min(180, attrs.height // 3))
    row = NARROW_EPISODE_ROW if narrow else WIDE_EPISODE_ROW
    steps = ([WIDE_CATALOG_ROW] if from_profile else []) + [card, row]
    media = "/media/clip-eos.ogg" if narrow else "/media/hls/master.m3u8"
    previous = fixture.count("GET", media)
    drive_until(x11, steps, lambda: fixture.count("GET", media) > previous,
                fixture.snapshot, timeout=25)


def credentials_login_until(proc, x11, fixture, geometry):
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise AssertionError("kitsune exited before login")
        click(x11, *WIDE_LOGIN_ROW)
        credentials_login(x11, geometry, False)
        if fixture.count("POST", "/accounts/users/auth/login") == 1:
            return
        time.sleep(0.05)
    raise AssertionError(f"Timed out driving login; requests={fixture.snapshot()}")


def assert_clean_run(fixture, bus, output, scenario):
    assert "CRITICAL" not in output, f"{scenario} logged CRITICAL:\n{output}"
    if scenario == "wide-logged-in-flush":
        allowed = LOGIN_ALLOWED | {
            ("POST", "/accounts/users/me/collections"),
            ("POST", "/accounts/users/me/views/timecodes"),
        }
    else:
        allowed = CONTROL_ALLOWED
    allowed = allowed | {("GET", path) for path in MEDIA_FILES}
    assert_allowlist(fixture, allowed, scenario)
    services = bus.audit_services()
    assert all(service in (None, APPLICATION_ID) for service in services), services


def scenario_wide_hls(binary, fixture_dir, x11, root):
    scenario = "wide-hls-play-save"
    home = make_profile(root, "wide-hls")
    fixture = PlayerFixture(fixture_dir)
    bus = PrivateBus(root)
    proc = None
    try:
        bus.start()
        proc = launch_app(binary, home, fixture.base_url, bus.address, narrow=False)
        try:
            wait_window(x11)
            open_release_and_play(x11, fixture, False)
            assert wait_for(proc, "hls segments",
                            lambda: fixture.count("GET", "/media/hls/seg00000.ts") > 0,
                            fixture.snapshot, timeout=25) is None
            time.sleep(PLAY_TIME)
            press(x11, "Escape")
            wait_for(proc, "position saved", lambda: bool(position_entries(home)),
                     fixture.snapshot)
            entry = position_entries(home)["1_1.0"]
            assert entry["episode_id"] == "e1"
            assert entry["pos"] > 5
            assert round(entry["pos"], 1) == entry["pos"]
            open_release_and_play(x11, fixture, False)
            time.sleep(3)
            press(x11, "Escape")
            assert proc.poll() is None
        except Exception:
            screenshot(x11, root, scenario)
            raise
    finally:
        output = stop_app(proc) if proc else ""
        fixture.close()
        bus.cleanup()
    assert_clean_run(fixture, bus, output, scenario)
    print(f"{scenario} requests: {json.dumps(fixture.snapshot())}", flush=True)
    print(f"{scenario} saved position: {json.dumps(entry)}", flush=True)


def scenario_narrow_eos(binary, fixture_dir, x11, root):
    scenario = "narrow-eos-autonext"
    home = make_profile(root, "narrow-eos")
    fixture = PlayerFixture(fixture_dir)
    original_release_body = fixture.release_body
    fixture.release_body = lambda: json.dumps({
        **json.loads(original_release_body()),
        "episodes": [
            {"id": "e1", "ordinal": 1, "sort_order": 1, "duration": 2,
             "hls_720": fixture.base_url + "/media/clip-eos.ogg"},
            {"id": "e2", "ordinal": 2, "sort_order": 2, "duration": 12,
             "hls_720": fixture.base_url + "/media/clip.ogg"},
        ]}).encode()
    bus = PrivateBus(root)
    proc = None
    try:
        bus.start()
        proc = launch_app(binary, home, fixture.base_url, bus.address, narrow=True)
        try:
            wait_window(x11)
            open_release_and_play(x11, fixture, True)
            wait_for(proc, "auto-next", lambda: fixture.count("GET", "/media/clip.ogg") > 0,
                     fixture.snapshot, timeout=25)
            press(x11, "Escape")
            wait_for(proc, "e1 completed",
                     lambda: position_entries(home).get("1_1.0", {}).get("pos") == -1,
                     fixture.snapshot)
            assert position_entries(home)["1_1.0"]["pos"] == -1
        except Exception:
            screenshot(x11, root, scenario)
            raise
    finally:
        output = stop_app(proc) if proc else ""
        if sys.exc_info()[0] is not None:
            print(f"{scenario} output:\n{output}", flush=True)
        fixture.close()
        bus.cleanup()
    assert_clean_run(fixture, bus, output, scenario)
    print(f"{scenario} requests: {json.dumps(fixture.snapshot())}", flush=True)
    print(f"{scenario} positions: {json.dumps(position_entries(home))}", flush=True)


def openbox_command(action):
    if shutil.which("openbox"):
        return ["openbox", action]
    command = ["podman", "exec", "-u", "1000:1000"]
    for name in ("DISPLAY", "XAUTHORITY"):
        if os.environ.get(name):
            command += ["-e", f"{name}={os.environ[name]}"]
    return command + ["vala-dev", "openbox", action]


def container_openbox_alive(wm):
    if wm.container_pid is None:
        return False
    result = subprocess.run(
        ["podman", "exec", "-u", "1000:1000", "vala-dev", "sh", "-c",
         'test "$(cat /proc/$1/comm 2>/dev/null)" = openbox', "sh",
         str(wm.container_pid)], capture_output=True, timeout=5, check=False)
    return result.returncode == 0


def start_wm():
    command = openbox_command("--sm-disable")
    container = command[0] == "podman"
    if container:
        command = command[:-2] + [
            "sh", "-c", 'printf "%s\\n" "$$"; exec openbox --sm-disable']
    wm = subprocess.Popen(command, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, text=True)
    if container:
        wm.container_pid = None
        selector = selectors.DefaultSelector()
        selector.register(wm.stdout, selectors.EVENT_READ)
        ready = bool(selector.select(WM_PID_TIMEOUT))
        selector.close()
        if not ready:
            stop_wm(wm)
            raise AssertionError("openbox did not print its container PID")
        try:
            wm.container_pid = int(wm.stdout.readline().strip())
        except ValueError as error:
            stop_wm(wm)
            raise AssertionError("openbox printed an invalid container PID") from error
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        if wm.poll() is not None:
            stdout, stderr = wm.communicate()
            raise AssertionError(f"openbox exited: {stdout}\n{stderr}")
        probe = subprocess.run(["xprop", "-root", "_NET_SUPPORTING_WM_CHECK"],
                               capture_output=True, text=True, check=False)
        if probe.returncode == 0 and "window id" in probe.stdout:
            return wm
        time.sleep(0.1)
    stop_wm(wm)
    raise AssertionError("openbox did not become the X11 window manager")


def stop_wm(wm):
    if wm.args[0] != "podman":
        if wm.poll() is None:
            wm.terminate()
        try:
            wm.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            wm.kill()
            wm.communicate()
        return

    if wm.container_pid is None:
        if wm.poll() is None:
            wm.terminate()
        try:
            wm.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            wm.kill()
            wm.communicate()
        return

    for _ in range(2):
        if wm.poll() is None:
            try:
                subprocess.run(openbox_command("--exit"), capture_output=True,
                               timeout=5, check=False)
            except subprocess.TimeoutExpired:
                pass
        try:
            wm.communicate(timeout=5)
            break
        except subprocess.TimeoutExpired:
            pass
    if container_openbox_alive(wm):
        subprocess.run(["podman", "exec", "-u", "1000:1000", "vala-dev",
                        "kill", "-TERM", str(wm.container_pid)],
                       capture_output=True, timeout=5, check=False)
    deadline = time.monotonic() + 5
    while container_openbox_alive(wm) and time.monotonic() < deadline:
        time.sleep(0.05)
    if wm.poll() is None:
        wm.kill()
        wm.communicate()
    assert not container_openbox_alive(wm), \
        f"container openbox PID {wm.container_pid} survived cleanup"


def press_alt_f4(x11):
    alt = x11.x11.XKeysymToKeycode(x11.display, x11.x11.XStringToKeysym(b"Alt_L"))
    f4 = x11.x11.XKeysymToKeycode(x11.display, x11.x11.XStringToKeysym(b"F4"))
    x11.xtst.XTestFakeKeyEvent(x11.display, alt, 1, 0)
    x11.xtst.XTestFakeKeyEvent(x11.display, f4, 1, 0)
    x11.xtst.XTestFakeKeyEvent(x11.display, f4, 0, 0)
    x11.xtst.XTestFakeKeyEvent(x11.display, alt, 0, 0)
    x11.x11.XFlush(x11.display)


def scenario_wide_logged_in_flush(binary, fixture_dir, x11, root):
    scenario = "wide-logged-in-flush"
    home = make_profile(root, "wide-flush")
    fixture = PlayerFixture(fixture_dir)
    bus = PrivateBus(root)
    proc = wm = None
    try:
        bus.start()
        wm = start_wm()
        proc = launch_app(binary, home, fixture.base_url, bus.address, narrow=False)
        try:
            _, attrs = wait_window(x11)
            geometry = (attrs.width, attrs.height)
            wait_for(proc, "flush catalog",
                     lambda: fixture.count("GET", "/anime/catalog/releases") > 0,
                     fixture.snapshot)
            credentials_login_until(proc, x11, fixture, geometry)
            wait_for(proc, "login", lambda: fixture.count("POST", "/accounts/users/auth/login") == 1,
                     fixture.snapshot)
            open_release_and_play(x11, fixture, False, from_profile=True)
            time.sleep(PLAY_TIME)
            assert fixture.timecode_bodies == [], \
                "pre-close timecode POST would invalidate this close test"
            press_alt_f4(x11)
            proc.wait(timeout=15)
            assert fixture.timecode_bodies, "close itself must flush the final live position"
            batch = fixture.timecode_bodies[-1]
            assert any(op["release_episode_id"] == "e1" and op["is_watched"] is False
                       for op in batch), batch
            assert queue_ops(home) == 0
        except Exception:
            screenshot(x11, root, scenario)
            raise
    finally:
        output = stop_app(proc) if proc else ""
        if sys.exc_info()[0] is not None:
            print(f"{scenario} output:\n{output}", flush=True)
        if wm is not None:
            stop_wm(wm)
        fixture.close()
        bus.cleanup()
    assert_clean_run(fixture, bus, output, scenario)
    print(f"{scenario} pre-close timecode POSTs: 0", flush=True)
    print(f"{scenario} close batches: {json.dumps(fixture.timecode_bodies)}", flush=True)
    print(f"{scenario} requests: {json.dumps(fixture.snapshot())}", flush=True)


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: test_player_smoke.py BINARY FIXTURE_DIR")
    binary, fixture_dir = sys.argv[1], sys.argv[2]
    try:
        x11 = PlayerX11()
    except OSError as error:
        print(f"SKIP: X11/XTest libraries unavailable: {error}")
        return 77
    root = tempfile.mkdtemp(prefix="kitsune-player-smoke-")
    failed = False
    try:
        scenario_wide_hls(binary, fixture_dir, x11, root)
        scenario_narrow_eos(binary, fixture_dir, x11, root)
        scenario_wide_logged_in_flush(binary, fixture_dir, x11, root)
    except Exception:
        failed = True
        screenshot(x11, root, "player-smoke-failure")
        print(f"failure artifacts retained under {root}", flush=True)
        raise
    finally:
        x11.close()
        if not failed:
            shutil.rmtree(root, ignore_errors=True)
    print("ALL SCENARIOS PASSED", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
