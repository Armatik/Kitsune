# SPDX-License-Identifier: GPL-3.0-or-later

"""Task 10: wide/narrow end-to-end auth/profile/sync fixture smoke.

Drives the real ``kitsune`` binary under Xwayland/XTest against a
loopback ``ThreadingHTTPServer`` fixture, with credentials isolated on a
private ``dbus-daemon`` + mock ``org.freedesktop.secrets`` (see
``secret_service_fixture.py``). No real session bus, host keyring,
credentials or external network are touched.

Scenarios:
  * wide-login-sync-logout   — credentials login, favorite toggle, failed
                               POST -> Retry now drain, confirmed logout.
  * narrow-expired-relogin   — real sheet-row credentials login, favorite
                               change, 401 -> expired banner, real AuthDialog
                               OTP relogin, durable queue resume, and
                               profile/logout reached via the sheet row.
  * logged-out-control       — favorite toggle stays local, zero non-GET.

Every scenario asserts an exact (method, path) request allowlist, no CDN
traffic, no CRITICAL output, and profile-specific Secret Service audit entries.
Screenshots are captured only on failure, under the test temporary directory,
which is retained on failure so the PNGs survive for inspection.

Narrow sheet-row dialog count: T8 336cf34 made the row click-activatable and
1694ee8 guards against stacked AuthDialogs (active_auth_dialog, cleared on
closed), so a real sheet-row click opens exactly one dialog. The narrow login
asserts this with exactly one login POST plus the post-login catalog
navigation: a stacked duplicate would leave a stray modal over the profile tab
and block that navigation (the release GET would never arrive).
"""

import base64
import ctypes
import hashlib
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
from urllib.parse import parse_qs, urlsplit

from test_slice_smoke import COMMENTS_PATH, EMPTY_COMMENTS, X11, use_catalog_navigation, wait_for

HERE = Path(__file__).resolve().parent
HELPER = HERE / "platform" / "secret_service_helper.py"
MOCK = HERE / "secret_service_fixture.py"
APPLICATION_ID = os.environ.get("KITSUNE_TEST_APPLICATION_ID", "net.armatik.Kitsune")
STORAGE_PROFILE = os.environ.get("KITSUNE_TEST_STORAGE_PROFILE", "kitsune")
USERNAME = "session"
TOKEN = "fixture-token"
OTP_TOKEN = "otp-token"

RATING_PATH = "/anime/releases/1/rating"
NO_RATING = b'{"release_id": 1, "score": null}'
HISTORY_PATH = "/accounts/users/me/views/history"
EMPTY_HISTORY = json.dumps({
    "data": [],
    "meta": {"pagination": {"current_page": 1, "total_pages": 1, "total": 0}},
}).encode()


def request_path(url):
    parsed = urlsplit(url)
    if parsed.path == HISTORY_PATH:
        # Keep malformed requests distinct so the allowlist catches them.
        query = parse_qs(parsed.query, keep_blank_values=True)
        limit = query.get("limit", [])
        if (set(query) != {"page", "limit"} or query["page"] != ["1"]
                or len(limit) != 1 or not limit[0].isdecimal() or int(limit[0]) <= 0):
            return f"{parsed.path}?{parsed.query}"
    return parsed.path


# --- fixture HTTP server -------------------------------------------------

class AuthSyncFixture:
    def __init__(self, fixture_dir):
        self.fixture_dir = Path(fixture_dir)
        self.requests = []          # (method, path, host)
        self.lock = threading.Lock()
        self.fail_favorites = False
        # OTP relogin pulls fresh IDs before resuming the rejected DELETE.
        # Only successful writes may change that remote snapshot.
        self.favorite_ids = []
        self.expired = False
        self.otp_approved = True
        release_body = (self.fixture_dir / "release.json").read_bytes()
        poster_body = (self.fixture_dir / "poster.png").read_bytes()
        catalog_body = json.dumps({
            "data": [{"id": 1, "alias": "smoke-release", "name": {"main": "Slice Smoke"},
                      "poster": {"src": "/poster.png", "preview": "/poster.png"},
                      "type": {"value": "TV"}, "year": 2026}],
            "meta": {"pagination": {"current_page": 1, "total_pages": 1, "total": 1}},
        }).encode()
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def record(self):
                path = request_path(self.path)
                with outer.lock:
                    outer.requests.append((self.command, path, self.headers.get("Host", "")))
                return path

            def read_body(self):
                length = int(self.headers.get("Content-Length", 0) or 0)
                return self.rfile.read(length) if length else b""

            def send_json(self, obj, code=200):
                self.send_response(code)
                if code == 204:
                    self.end_headers()
                    return
                body = json.dumps(obj).encode()
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def send_bytes(self, body, content_type):
                self.send_response(200)
                self.send_header("Content-Type", content_type)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def unauthorized(self):
                self.send_json({"error": "unauthorized"}, 401)

            def do_GET(self):
                path = self.record()
                if path == "/anime/catalog/releases":
                    self.send_json(json.loads(catalog_body))
                elif path in ("/anime/releases/smoke-release", "/anime/releases/1"):
                    self.send_json(json.loads(release_body))
                elif path == COMMENTS_PATH:
                    self.send_bytes(EMPTY_COMMENTS, "application/json")
                elif path in (RATING_PATH, HISTORY_PATH):
                    if outer.expired:
                        self.unauthorized()
                    else:
                        self.send_bytes(NO_RATING if path == RATING_PATH else EMPTY_HISTORY,
                                        "application/json")
                elif path.startswith("/anime/franchises/release/"):
                    self.send_json([])
                elif path == "/poster.png":
                    self.send_bytes(poster_body, "image/png")
                elif path == "/accounts/users/me/profile":
                    if outer.expired:
                        self.unauthorized()
                    else:
                        self.send_json({"id": 7, "login": "u", "nickname": "Fox",
                                        "email": "fox@example.test",
                                        "created_at": "2020-01-01T00:00:00Z"})
                elif path in ("/accounts/users/me/favorites/ids",
                              "/accounts/users/me/collections/ids",
                              "/accounts/users/me/views/timecodes"):
                    if outer.expired:
                        self.unauthorized()
                    else:
                        self.send_json(outer.favorite_ids if path.endswith("/favorites/ids") else [])
                else:
                    self.send_error(404)

            def do_POST(self):
                path = self.record()
                body = self.read_body()
                if path == "/accounts/users/auth/login":
                    self.send_json({"token": TOKEN})
                elif path == "/accounts/users/auth/logout":
                    self.send_json({}, 204)
                elif path == "/accounts/otp/get":
                    self.send_json({"otp": {"code": "123456"}, "remaining_time": 120})
                elif path == "/accounts/otp/login":
                    if outer.otp_approved:
                        outer.expired = False
                        self.send_json({"token": OTP_TOKEN})
                    else:
                        self.unauthorized()
                elif path == "/accounts/users/me/favorites":
                    if outer.expired:
                        self.unauthorized()
                    elif outer.fail_favorites:
                        self.send_json({"error": "boom"}, 500)
                    elif json.loads(body) != [{"release_id": 1}]:
                        self.send_error(400)
                    else:
                        outer.favorite_ids = [1]
                        self.send_json({}, 204)
                elif path in ("/accounts/users/me/collections",
                              "/accounts/users/me/views/timecodes"):
                    if outer.expired:
                        self.unauthorized()
                    else:
                        self.send_json({}, 204)
                else:
                    self.send_error(404)

            def do_DELETE(self):
                path = self.record()
                body = self.read_body()
                if outer.expired:
                    self.unauthorized()
                elif path == "/accounts/users/me/favorites" and \
                        json.loads(body) == [{"release_id": 1}]:
                    outer.favorite_ids = []
                    self.send_json({}, 204)
                else:
                    self.send_error(400)

            do_PUT = do_POST
            do_PATCH = do_POST

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    @property
    def base_url(self):
        host, port = self.server.server_address
        return f"http://{host}:{port}"

    @property
    def host(self):
        host, port = self.server.server_address
        return f"{host}:{port}"

    def snapshot(self):
        with self.lock:
            return list(self.requests)

    def count(self, method, path):
        return sum(1 for m, p, _ in self.snapshot() if m == method and p == path)

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)


# --- private bus + mock secret service -----------------------------------

class PrivateBus:
    def __init__(self, root):
        self.root = Path(root)
        self.audit_path = self.root / "secret-audit.jsonl"
        self.dbus = None
        self.mock = None
        self.address = None
        self.dbus_pid = None
        self.errors = []

    def start(self):
        if shutil.which("dbus-daemon") is None:
            raise AssertionError("dbus-daemon is not installed (hard failure, no fallback)")
        self.dbus = subprocess.Popen(
            ["dbus-daemon", "--config-file", str(HERE.parent / "gui-session.conf"),
             "--nofork", "--print-address=1", "--print-pid=1"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.address = self.dbus.stdout.readline().strip()
        self.dbus_pid = int(self.dbus.stdout.readline().strip())
        if not self.address:
            raise AssertionError("dbus-daemon printed no address")
        env = os.environ.copy()
        env["DBUS_SESSION_BUS_ADDRESS"] = self.address
        env.pop("DBUS_SYSTEM_BUS_ADDRESS", None)
        self.mock = subprocess.Popen(
            [sys.executable, "-u", str(MOCK), "--address", self.address,
             "--audit", str(self.audit_path)],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
        selector = selectors.DefaultSelector()
        selector.register(self.mock.stdout, selectors.EVENT_READ)
        ready = False
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            if selector.select(0.2):
                line = self.mock.stdout.readline().strip()
                if line == "READY":
                    ready = True
                    break
            if self.mock.poll() is not None:
                break
        selector.close()
        if not ready:
            err = self.mock.stderr.read() if self.mock.poll() is not None else "startup timeout"
            raise AssertionError(f"mock secret service never signalled READY: {err[:2000]}")

    def env(self):
        env = os.environ.copy()
        env["DBUS_SESSION_BUS_ADDRESS"] = self.address
        return env

    def helper(self, mode, service, value=""):
        result = subprocess.run(
            [sys.executable, str(HELPER), mode, service, USERNAME],
            input=value, capture_output=True, text=True, env=self.env(), timeout=30)
        return result.returncode

    def audit_services(self):
        if not self.audit_path.exists():
            return []
        services = []
        for line in self.audit_path.read_text().splitlines():
            if line.strip():
                services.append(json.loads(line).get("service"))
        return services

    def cleanup(self):
        for proc, name in ((self.mock, "mock"), (self.dbus, "dbus-daemon")):
            if proc is None:
                continue
            if proc.poll() is None:
                proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    self.errors.append(f"{name} survived kill")
            for pipe in (proc.stdout, proc.stderr):
                if pipe is not None:
                    try:
                        pipe.close()
                    except OSError as error:
                        self.errors.append(f"{name} pipe close: {error}")
            if proc.poll() is None:
                self.errors.append(f"{name} still running after cleanup")


# --- local profile helpers -----------------------------------------------

def make_profile(root, name):
    home = Path(root) / f"home-{name}"
    (home / "data" / STORAGE_PROFILE).mkdir(parents=True, exist_ok=True)
    (home / "cache" / STORAGE_PROFILE / "releases").mkdir(parents=True, exist_ok=True)
    return home


def queue_ops(home):
    path = Path(home) / "data" / STORAGE_PROFILE / "pending_ops.json"
    if not path.exists():
        return 0
    try:
        return len(json.loads(path.read_text()).get("ops", []))
    except (ValueError, OSError):
        return 0


def favorites(home):
    path = Path(home) / "data" / STORAGE_PROFILE / "tags.json"
    if not path.exists():
        return []
    try:
        tags = json.loads(path.read_text())["tags"]
    except (ValueError, KeyError, OSError):
        return []
    for tag in tags:
        if tag["id"] == "favorites":
            return tag.get("releases", [])
    return []


def position_entries(home):
    path = Path(home) / "data" / STORAGE_PROFILE / "watch_positions.json"
    if not path.exists():
        return {}
    try:
        return json.loads(path.read_text()).get("entries", {})
    except (ValueError, OSError):
        return {}


def schema_dir_for(binary):
    build_dir = Path(binary).resolve().parents[2]
    for candidate in (build_dir / "tests" / "vala", build_dir / "data", build_dir / "src"):
        if (candidate / "gschemas.compiled").exists():
            return str(candidate)
    raise AssertionError(f"No compiled GSettings schema found near {binary}")


def launch_app(binary, home, base_url, bus_address, narrow):
    env = os.environ.copy()
    env["DBUS_SESSION_BUS_ADDRESS"] = bus_address
    env.update({
        "GDK_BACKEND": "x11",
        "GSETTINGS_BACKEND": "memory",
        "GSETTINGS_SCHEMA_DIR": schema_dir_for(binary),
        "HOME": str(home),
        "XDG_DATA_HOME": str(Path(home) / "data"),
        "XDG_CACHE_HOME": str(Path(home) / "cache"),
        "XDG_CONFIG_HOME": str(Path(home) / "config"),
        "KITSUNE_API_BASE_URL": base_url,
        "KITSUNE_MEDIA_BASE_URL": base_url,
    })
    hero_url = "https://cdn.anilibria.top/static/login.BNUp9-nA.webp"
    hero_name = hashlib.sha256(hero_url.encode()).hexdigest()[:16] + ".webp"
    hero_cache = Path(home) / "cache" / STORAGE_PROFILE / "posters"
    hero_cache.mkdir(parents=True, exist_ok=True)
    (hero_cache / hero_name).write_bytes(base64.b64decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="
    ))
    if narrow:
        env["KITSUNE_WINDOW_WIDTH"] = "480"
    else:
        env.pop("KITSUNE_WINDOW_WIDTH", None)
    use_catalog_navigation(env)
    return subprocess.Popen([binary], env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True)


def stop_app(proc):
    if proc.poll() is None:
        proc.terminate()
    try:
        stdout, stderr = proc.communicate(timeout=10)
    except subprocess.TimeoutExpired:
        proc.kill()
        stdout, stderr = proc.communicate()
    if proc.poll() is None:
        proc.kill()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass
    for pipe in (proc.stdout, proc.stderr):
        if pipe is not None:
            try:
                pipe.close()
            except OSError:
                pass
    if proc.poll() is None:
        raise AssertionError("application process survived terminate+kill")
    return (stdout or "") + (stderr or "")


# --- XTest driving -------------------------------------------------------

def click(x11, x, y):
    window, _ = x11.find_window()
    root_x = ctypes.c_int()
    root_y = ctypes.c_int()
    child = ctypes.c_ulong()
    if not x11.x11.XTranslateCoordinates(x11.display, window, x11.root, x, y,
            ctypes.byref(root_x), ctypes.byref(root_y), ctypes.byref(child)):
        return
    x11.x11.XRaiseWindow(x11.display, window)
    x11.x11.XSetInputFocus(x11.display, window, 1, 0)
    x11.xtst.XTestFakeMotionEvent(x11.display, 0, root_x.value, root_y.value, 0)
    x11.xtst.XTestFakeButtonEvent(x11.display, 1, 1, 0)
    x11.xtst.XTestFakeButtonEvent(x11.display, 1, 0, 0)
    x11.x11.XFlush(x11.display)
    time.sleep(0.25)


def hold_click(x11, x, y, hold=0.25):
    """Press-hold-release click: BottomSheet rows and the drag-handle pill
    only react to a held button sequence, not an instant click."""
    window, _ = x11.find_window()
    root_x = ctypes.c_int()
    root_y = ctypes.c_int()
    child = ctypes.c_ulong()
    if not x11.x11.XTranslateCoordinates(x11.display, window, x11.root, x, y,
            ctypes.byref(root_x), ctypes.byref(root_y), ctypes.byref(child)):
        return
    x11.x11.XRaiseWindow(x11.display, window)
    x11.x11.XSetInputFocus(x11.display, window, 1, 0)
    x11.xtst.XTestFakeMotionEvent(x11.display, 0, root_x.value, root_y.value, 0)
    x11.x11.XFlush(x11.display)
    time.sleep(0.05)
    x11.xtst.XTestFakeButtonEvent(x11.display, 1, 1, 0)
    x11.x11.XFlush(x11.display)
    time.sleep(hold)
    x11.xtst.XTestFakeButtonEvent(x11.display, 1, 0, 0)
    x11.x11.XFlush(x11.display)
    time.sleep(0.3)


def _keysym(x11, name):
    x11.x11.XStringToKeysym.argtypes = [ctypes.c_char_p]
    x11.x11.XStringToKeysym.restype = ctypes.c_ulong
    x11.x11.XKeysymToKeycode.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
    x11.x11.XKeysymToKeycode.restype = ctypes.c_ubyte
    x11.xtst.XTestFakeKeyEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint,
                                         ctypes.c_int, ctypes.c_ulong]
    keysym = x11.x11.XStringToKeysym(name.encode())
    return x11.x11.XKeysymToKeycode(x11.display, keysym)


def type_text(x11, text):
    for char in text:
        keycode = _keysym(x11, char)
        if not keycode:
            raise AssertionError(f"No X keycode for character {char!r}")
        x11.xtst.XTestFakeKeyEvent(x11.display, keycode, 1, 0)
        x11.xtst.XTestFakeKeyEvent(x11.display, keycode, 0, 0)
        x11.x11.XFlush(x11.display)
        time.sleep(0.02)


def press(x11, name):
    keycode = _keysym(x11, name)
    x11.xtst.XTestFakeKeyEvent(x11.display, keycode, 1, 0)
    x11.xtst.XTestFakeKeyEvent(x11.display, keycode, 0, 0)
    x11.x11.XFlush(x11.display)
    time.sleep(0.1)


def drive_until(x11, steps, predicate, requests, timeout=25):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        for x, y in steps:
            click(x11, x, y)
        if predicate():
            return
        time.sleep(0.25)
    raise AssertionError(f"Timed out driving UI; requests={requests()}")


def wait_window(x11, timeout=20):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            return x11.find_window()
        except AssertionError:
            time.sleep(0.1)
    raise AssertionError("Kitsune window never mapped")


def screenshot(x11, directory, name):
    try:
        window, _ = x11.find_window()
        path = Path(directory) / f"{name}.png"
        subprocess.run(["import", "-window", str(window), str(path)],
                       check=True, capture_output=True, timeout=15)
        print(f"failure screenshot: {path}", flush=True)
    except Exception as error:  # noqa: BLE001 - best effort on failure
        print(f"screenshot failed: {error}", flush=True)


# --- shared assertions ---------------------------------------------------

def assert_allowlist(fixture, allowed, scenario):
    seen = fixture.snapshot()
    for method, path, host in seen:
        assert (method, path) in allowed, \
            f"{scenario}: request outside allowlist: {method} {path} (host {host})"
        assert host == fixture.host, f"{scenario}: non-loopback host {host} for {path}"
    return seen


def assert_no_critical(output, scenario):
    assert "CRITICAL" not in output, f"{scenario} logged CRITICAL:\n{output}"


def assert_profile_audit(bus, scenario):
    services = bus.audit_services()
    for service in services:
        if service is not None:
            assert service == APPLICATION_ID, \
                f"{scenario}: unexpected secret service access: {service}"


def credentials_login(x11, geom, narrow):
    width, height = geom
    dialog_x = width // 2
    click(x11, dialog_x, 341)
    type_text(x11, "fox")
    click(x11, dialog_x, 388)
    type_text(x11, "p a s s")
    click(x11, dialog_x, 438)


# --- scenarios -----------------------------------------------------------

CONTROL_ALLOWED = {
    ("GET", "/anime/catalog/releases"),
    ("GET", "/poster.png"),
    ("GET", "/anime/releases/smoke-release"),
    ("GET", "/anime/releases/1"),
    ("GET", "/anime/franchises/release/1"),
    ("GET", COMMENTS_PATH),
}

LOGIN_ALLOWED = CONTROL_ALLOWED | {
    ("POST", "/accounts/users/auth/login"),
    ("GET", "/accounts/users/me/profile"),
    ("GET", "/accounts/users/me/favorites/ids"),
    ("GET", "/accounts/users/me/collections/ids"),
    ("GET", "/accounts/users/me/views/timecodes"),
    ("GET", HISTORY_PATH),
    ("GET", RATING_PATH),
}

WIDE_ALLOWED = LOGIN_ALLOWED | {
    ("POST", "/accounts/users/me/favorites"),
    ("POST", "/accounts/users/auth/logout"),
}

NARROW_ALLOWED = WIDE_ALLOWED | {
    ("DELETE", "/accounts/users/me/favorites"),
    ("POST", "/accounts/otp/get"),
    ("POST", "/accounts/otp/login"),
}


def scenario_wide(binary, fixture_dir, x11, root):
    scenario = "wide-login-sync-logout"
    fixture = AuthSyncFixture(fixture_dir)
    bus = PrivateBus(root)
    home = make_profile(root, "wide")
    proc = None
    output = ""
    try:
        bus.start()
        assert bus.helper("expect-absent", APPLICATION_ID) == 0, "Profile token not initially absent"
        proc = launch_app(binary, home, fixture.base_url, bus.address, narrow=False)
        try:
            window, attrs = wait_window(x11)
            geom = (attrs.width, attrs.height)
            width, height = geom
            wait_for(proc, "wide catalog",
                     lambda: fixture.count("GET", "/anime/catalog/releases") >= 1,
                     fixture.snapshot)
            time.sleep(1.0)
            auth_row = (110, height - 37)
            catalog_row = (110, 81)
            card = (int(width * 0.38), 200)
            fav = (width - 166, 28)
            back = (27, 27)
            retry = (int(width * 0.625), 153)
            logout = (int(width * 0.727), height - 75)
            logout_ok = (int(width * 0.592), int(height * 0.597))

            click(x11, *auth_row)
            time.sleep(0.8)
            credentials_login(x11, geom, narrow=False)
            wait_for(proc, "wide login",
                     lambda: fixture.count("POST", "/accounts/users/auth/login") >= 1
                     and fixture.count("GET", "/accounts/users/me/profile") >= 1,
                     fixture.snapshot)
            wait_for(proc, "wide credentials token saved",
                     lambda: bus.helper("expect-value", APPLICATION_ID, TOKEN) == 0, fixture.snapshot)
            wait_for(proc, "wide merge pull",
                     lambda: fixture.count("GET", "/accounts/users/me/favorites/ids") >= 1,
                     fixture.snapshot)
            time.sleep(0.5)

            click(x11, *catalog_row)
            time.sleep(0.8)
            drive_until(x11, [card],
                        lambda: fixture.count("GET", "/anime/releases/smoke-release") >= 1
                        or fixture.count("GET", "/anime/releases/1") >= 1,
                        fixture.snapshot)
            time.sleep(0.5)

            fixture.fail_favorites = True
            click(x11, *fav)
            wait_for(proc, "wide failed favorite POST",
                     lambda: fixture.count("POST", "/accounts/users/me/favorites") >= 1,
                     fixture.snapshot)
            time.sleep(0.5)
            assert 1 in favorites(home), "favorite not stored locally after failed POST"
            assert queue_ops(home) == 1, f"expected 1 queued op, got {queue_ops(home)}"
            fixture.fail_favorites = False

            click(x11, *back)
            time.sleep(0.8)
            click(x11, *auth_row)
            time.sleep(0.8)
            x11.scroll(5)
            x11.scroll(5)
            time.sleep(0.5)
            drive_until(x11, [retry],
                        lambda: fixture.count("POST", "/accounts/users/me/favorites") >= 2,
                        fixture.snapshot)
            wait_for(proc, "wide retry drain", lambda: queue_ops(home) == 0, fixture.snapshot)
            assert fixture.count("POST", "/accounts/users/me/favorites") == 2, \
                "expected exactly 2 favorite POSTs (fail + retry)"
            assert fixture.favorite_ids == [1], "retry did not update server favorites"

            x11.scroll(5)
            time.sleep(0.4)
            click(x11, *logout)
            time.sleep(0.8)
            click(x11, *logout_ok)
            wait_for(proc, "wide logout POST",
                     lambda: fixture.count("POST", "/accounts/users/auth/logout") >= 1,
                     fixture.snapshot)
            wait_for(proc, "wide token cleared",
                     lambda: bus.helper("expect-absent", APPLICATION_ID) == 0, fixture.snapshot)
            time.sleep(0.5)
            assert favorites(home) == [], f"favorites not wiped on logout: {favorites(home)}"
            assert position_entries(home) == {}, "watch positions not wiped on logout"
            assert queue_ops(home) == 0, "queue not cleared on logout"
            assert fixture.count("POST", "/accounts/users/auth/logout") == 1
        except Exception:
            screenshot(x11, root, scenario)
            raise
        finally:
            output = stop_app(proc)
        assert_no_critical(output, scenario)
        assert_allowlist(fixture, WIDE_ALLOWED, scenario)
        assert_profile_audit(bus, scenario)
        print(f"{scenario} requests: {json.dumps(fixture.snapshot())}", flush=True)
    finally:
        bus.cleanup()
        fixture.close()
        shutil.rmtree(home, ignore_errors=True)
        if bus.errors:
            raise AssertionError(f"{scenario} cleanup failures: {bus.errors}")
        if Path(home).exists():
            raise AssertionError(f"{scenario} temporary profile survived: {home}")


def scenario_narrow(binary, fixture_dir, x11, root):
    scenario = "narrow-expired-relogin"
    fixture = AuthSyncFixture(fixture_dir)
    bus = PrivateBus(root)
    home = make_profile(root, "narrow")
    proc = None
    output = ""
    try:
        bus.start()
        assert bus.helper("expect-absent", APPLICATION_ID) == 0, "Profile token not initially absent"
        proc = launch_app(binary, home, fixture.base_url, bus.address, narrow=True)
        try:
            window, attrs = wait_window(x11)
            geom = (attrs.width, attrs.height)
            width, height = geom
            wait_for(proc, "narrow catalog",
                     lambda: fixture.count("GET", "/anime/catalog/releases") >= 1,
                     fixture.snapshot)
            time.sleep(1.0)
            # f311351 made the narrow content an Adw.BottomSheet opened only
            # by the drag-handle pill gesture; the sheet carries the tab grid,
            # the auth row and the preferences/about menu. Drive the real
            # controls: pill press-hold-release opens the sheet, the auth row
            # sits in the sheet's first ListBox row.
            pill = (width // 2, 538)
            sheet_row = (int(width * 0.15), 455)
            sheet_close = (width // 2, 200)
            banner = (width // 2, height - 35)
            toast_close = (width - 68, height - 52)
            catalog_tab = (int(width * 0.25), height - 35)
            card = (width // 4, 200)
            fav = (width - 166, 28)
            back = (27, 27)
            otp_buttons = [(width // 2, 469), (width // 2, 522)]
            logout = (int(width * 0.694), 475)
            logout_ok = (324, 358)

            # Initial login through the real narrow sheet auth row (T8 336cf34
            # made it click-activatable; 1694ee8 guards against stacked dialogs
            # so a click opens exactly one AuthDialog). Single-dialog assertion:
            # exactly one login POST, and the post-login catalog navigation
            # below must succeed — a stacked duplicate would leave a stray
            # modal over the profile tab and block that navigation (the release
            # GET would never arrive, timing out drive_until).
            hold_click(x11, *pill)
            time.sleep(0.8)
            hold_click(x11, *sheet_row)
            time.sleep(0.8)
            credentials_login(x11, geom, narrow=True)
            wait_for(proc, "narrow credentials login",
                     lambda: fixture.count("POST", "/accounts/users/auth/login") >= 1,
                     fixture.snapshot)
            assert fixture.count("POST", "/accounts/users/auth/login") == 1, \
                "expected exactly one login POST (single AuthDialog)"
            wait_for(proc, "narrow credentials token saved",
                     lambda: bus.helper("expect-value", APPLICATION_ID, TOKEN) == 0, fixture.snapshot)
            wait_for(proc, "narrow fresh merge pull",
                     lambda: fixture.count("GET", "/accounts/users/me/favorites/ids") >= 1,
                     fixture.snapshot)
            time.sleep(0.5)
            click(x11, *sheet_close)
            time.sleep(0.6)

            # Favorite change while authenticated: add favorite drains.
            click(x11, *catalog_tab)
            time.sleep(0.8)
            drive_until(x11, [card],
                        lambda: fixture.count("GET", "/anime/releases/smoke-release") >= 1
                        or fixture.count("GET", "/anime/releases/1") >= 1,
                        fixture.snapshot)
            time.sleep(0.5)
            click(x11, *fav)
            wait_for(proc, "narrow favorite add drain",
                     lambda: fixture.count("POST", "/accounts/users/me/favorites") >= 1,
                     fixture.snapshot)
            wait_for(proc, "narrow add queue empty", lambda: queue_ops(home) == 0,
                     fixture.snapshot)
            assert 1 in favorites(home), "favorite add not stored locally"

            # Flip to 401; removing the favorite enqueues durably and the
            # dispatched DELETE is rejected -> expired banner, op stays queued.
            fixture.expired = True
            click(x11, *fav)
            wait_for(proc, "narrow expired DELETE",
                     lambda: fixture.count("DELETE", "/accounts/users/me/favorites") >= 1,
                     fixture.snapshot)
            time.sleep(0.8)
            assert queue_ops(home) == 1, f"expired op not durable: {queue_ops(home)}"
            assert 1 not in favorites(home), "local remove did not apply while expired"
            assert fixture.favorite_ids == [1], "401 must leave the server favorite intact"

            # OTP relogin through the real banner-opened AuthDialog resumes the
            # durable queue.
            click(x11, *back)
            time.sleep(0.6)
            # The sync-error toast overlays the banner button; dismiss it before
            # activating the real expired-session control.
            click(x11, *toast_close)
            time.sleep(0.3)
            click(x11, *banner)
            time.sleep(0.8)
            drive_until(x11, otp_buttons,
                        lambda: fixture.count("POST", "/accounts/otp/get") >= 1,
                        fixture.snapshot)
            wait_for(proc, "narrow OTP login",
                     lambda: fixture.count("POST", "/accounts/otp/login") >= 1,
                     fixture.snapshot, timeout=30)
            wait_for(proc, "narrow OTP token saved",
                     lambda: bus.helper("expect-value", APPLICATION_ID, OTP_TOKEN) == 0,
                     fixture.snapshot, timeout=30)
            wait_for(proc, "narrow OTP resume drain",
                     lambda: fixture.count("DELETE", "/accounts/users/me/favorites") >= 2,
                     fixture.snapshot, timeout=30)
            wait_for(proc, "narrow queue drained", lambda: queue_ops(home) == 0,
                     fixture.snapshot)
            assert fixture.count("DELETE", "/accounts/users/me/favorites") == 2, \
                "expected exactly 2 favorite DELETEs (401 + resumed success)"
            assert fixture.favorite_ids == [], "resumed delete did not reach the server"
            assert fixture.count("POST", "/accounts/otp/get") >= 1
            assert fixture.count("POST", "/accounts/otp/login") >= 1

            # Narrow profile/logout remain reachable via the sheet auth row:
            # logged-in row activation switches to the profile tab, then the
            # logout button + confirmation drain a real logout POST.
            hold_click(x11, *pill)
            time.sleep(0.8)
            hold_click(x11, *sheet_row)
            time.sleep(0.8)
            click(x11, *sheet_close)
            time.sleep(0.6)
            x11.scroll(5)
            time.sleep(0.5)
            click(x11, *logout)
            time.sleep(0.8)
            click(x11, *logout_ok)
            wait_for(proc, "narrow logout POST",
                     lambda: fixture.count("POST", "/accounts/users/auth/logout") >= 1,
                     fixture.snapshot)
            wait_for(proc, "narrow token cleared",
                     lambda: bus.helper("expect-absent", APPLICATION_ID) == 0, fixture.snapshot)
            time.sleep(0.5)
            assert fixture.count("POST", "/accounts/users/auth/logout") == 1
            assert favorites(home) == [], f"favorites not wiped on narrow logout: {favorites(home)}"
            assert queue_ops(home) == 0, "queue not cleared on narrow logout"
        except Exception:
            screenshot(x11, root, scenario)
            raise
        finally:
            output = stop_app(proc)
        assert_no_critical(output, scenario)
        assert_allowlist(fixture, NARROW_ALLOWED, scenario)
        assert_profile_audit(bus, scenario)
        print(f"{scenario} requests: {json.dumps(fixture.snapshot())}", flush=True)
    finally:
        bus.cleanup()
        fixture.close()
        shutil.rmtree(home, ignore_errors=True)
        if bus.errors:
            raise AssertionError(f"{scenario} cleanup failures: {bus.errors}")
        if Path(home).exists():
            raise AssertionError(f"{scenario} temporary profile survived: {home}")


def scenario_control(binary, fixture_dir, x11, root):
    scenario = "logged-out-control"
    fixture = AuthSyncFixture(fixture_dir)
    bus = PrivateBus(root)
    home = make_profile(root, "control")
    proc = None
    output = ""
    try:
        bus.start()
        assert bus.helper("expect-absent", APPLICATION_ID) == 0
        proc = launch_app(binary, home, fixture.base_url, bus.address, narrow=False)
        try:
            window, attrs = wait_window(x11)
            width, height = attrs.width, attrs.height
            wait_for(proc, "control catalog",
                     lambda: fixture.count("GET", "/anime/catalog/releases") >= 1,
                     fixture.snapshot)
            time.sleep(1.0)
            card = (int(width * 0.38), 200)
            fav = (width - 166, 28)
            drive_until(x11, [card],
                        lambda: fixture.count("GET", "/anime/releases/smoke-release") >= 1
                        or fixture.count("GET", "/anime/releases/1") >= 1,
                        fixture.snapshot)
            time.sleep(0.5)
            click(x11, *fav)
            wait_for(proc, "control favorite added locally",
                     lambda: 1 in favorites(home), fixture.snapshot)
            assert 1 in favorites(home), "first toggle did not add the favorite locally"
            click(x11, *fav)
            wait_for(proc, "control favorite removed locally",
                     lambda: favorites(home) == [], fixture.snapshot)
            assert favorites(home) == [], "second toggle did not remove the favorite locally"
            non_get = [entry for entry in fixture.snapshot() if entry[0] != "GET"]
            assert not non_get, f"{scenario} issued non-GET requests: {non_get}"
            assert queue_ops(home) == 0, "logged-out toggle must not enqueue"
            assert bus.helper("expect-absent", APPLICATION_ID) == 0
        except Exception:
            screenshot(x11, root, scenario)
            raise
        finally:
            output = stop_app(proc)
        assert_no_critical(output, scenario)
        assert_allowlist(fixture, CONTROL_ALLOWED, scenario)
        assert_profile_audit(bus, scenario)
        print(f"{scenario} requests: {json.dumps(fixture.snapshot())}", flush=True)
    finally:
        bus.cleanup()
        fixture.close()
        shutil.rmtree(home, ignore_errors=True)
        if bus.errors:
            raise AssertionError(f"{scenario} cleanup failures: {bus.errors}")
        if Path(home).exists():
            raise AssertionError(f"{scenario} temporary profile survived: {home}")


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: test_auth_sync_smoke.py BINARY FIXTURE_DIR")
    binary, fixture_dir = sys.argv[1], sys.argv[2]
    try:
        x11 = X11()
    except OSError as error:
        print(f"SKIP: X11/XTest libraries unavailable: {error}")
        return 77
    root = tempfile.mkdtemp(prefix="kitsune-auth-sync-")
    failed = False
    try:
        scenario_wide(binary, fixture_dir, x11, root)
        scenario_narrow(binary, fixture_dir, x11, root)
        scenario_control(binary, fixture_dir, x11, root)
    except Exception:
        failed = True
        print(f"failure artifacts (screenshots) retained under {root}", flush=True)
        raise
    finally:
        x11.close()
        if not failed:
            shutil.rmtree(root, ignore_errors=True)
    print("ALL SCENARIOS PASSED", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
