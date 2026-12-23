# SPDX-License-Identifier: GPL-3.0-or-later

import ctypes
import ctypes.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit


COMMENTS_PATH = "/anime/releases/1/comments"
EMPTY_COMMENTS = json.dumps({
    "data": [],
    "meta": {"comments_count": 0, "cursor": {"next": None, "has_more": False}},
}).encode()


class FixtureServer:
    def __init__(self, fixture_dir, send_body=None):
        self.fixture_dir = Path(fixture_dir)
        self.send_body = send_body
        self.requests = []
        self.lock = threading.Lock()
        self.server = None
        self.thread = None

    def __enter__(self):
        fixture_dir = self.fixture_dir
        send_body = self.send_body
        requests = self.requests
        lock = self.lock

        # Give each card its own cache key. Repeated downloads of one URL
        # can be previews or cache misses and cannot prove that six cards loaded.
        pages = {}
        posters = set()
        for page in ("1", "2"):
            catalog = json.loads((fixture_dir / f"catalog-page-{page}.json").read_bytes())
            for release in catalog["data"]:
                poster = f"/posters/{release['id']}.png"
                release["poster"] = {"src": poster, "preview": poster}
                posters.add(poster)
            pages[page] = json.dumps(catalog).encode()

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                parsed = urlsplit(self.path)
                with lock:
                    requests.append(self.path)
                if parsed.path == "/anime/catalog/releases":
                    page = parse_qs(parsed.query).get("page", ["1"])[0]
                    if page not in pages:
                        self.send_error(404)
                        return
                    self.respond(pages[page], "application/json")
                elif parsed.path == "/anime/releases/smoke-release":
                    self.respond((fixture_dir / "release.json").read_bytes(), "application/json")
                elif parsed.path == COMMENTS_PATH:
                    self.respond(EMPTY_COMMENTS, "application/json")
                elif parsed.path.startswith("/anime/franchises/release/"):
                    self.respond(b"[]", "application/json")
                elif parsed.path == "/poster.png" or parsed.path in posters:
                    self.respond((fixture_dir / "poster.png").read_bytes(), "image/png")
                else:
                    self.send_error(404)

            def respond(self, body, content_type):
                self.send_response(200)
                self.send_header("Content-Type", content_type)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                if send_body is None:
                    self.wfile.write(body)
                else:
                    send_body(self.wfile, body)

            def log_message(self, format, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        return self

    def __exit__(self, exc_type, exc_value, traceback):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)

    @property
    def base_url(self):
        host, port = self.server.server_address
        return f"http://{host}:{port}"

    def snapshot(self):
        with self.lock:
            return list(self.requests)


class XWindowAttributes(ctypes.Structure):
    _fields_ = [
        ("x", ctypes.c_int), ("y", ctypes.c_int),
        ("width", ctypes.c_int), ("height", ctypes.c_int),
        ("border_width", ctypes.c_int), ("depth", ctypes.c_int),
        ("visual", ctypes.c_void_p), ("root", ctypes.c_ulong),
        ("c_class", ctypes.c_int), ("bit_gravity", ctypes.c_int),
        ("win_gravity", ctypes.c_int), ("backing_store", ctypes.c_int),
        ("backing_planes", ctypes.c_ulong), ("backing_pixel", ctypes.c_ulong),
        ("save_under", ctypes.c_int), ("colormap", ctypes.c_ulong),
        ("map_installed", ctypes.c_int), ("map_state", ctypes.c_int),
        ("all_event_masks", ctypes.c_long), ("your_event_mask", ctypes.c_long),
        ("do_not_propagate_mask", ctypes.c_long), ("override_redirect", ctypes.c_int),
        ("screen", ctypes.c_void_p),
    ]


class X11:
    def __init__(self):
        self.x11 = ctypes.CDLL(ctypes.util.find_library("X11") or "libX11.so.6")
        self.xtst = ctypes.CDLL(ctypes.util.find_library("Xtst") or "libXtst.so.6")
        self.x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
        self.x11.XOpenDisplay.restype = ctypes.c_void_p
        self.x11.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
        self.x11.XDefaultRootWindow.restype = ctypes.c_ulong
        self.x11.XQueryTree.argtypes = [ctypes.c_void_p, ctypes.c_ulong,
            ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_ulong),
            ctypes.POINTER(ctypes.POINTER(ctypes.c_ulong)), ctypes.POINTER(ctypes.c_uint)]
        self.x11.XFetchName.argtypes = [ctypes.c_void_p, ctypes.c_ulong,
            ctypes.POINTER(ctypes.c_char_p)]
        self.x11.XGetWindowAttributes.argtypes = [ctypes.c_void_p, ctypes.c_ulong,
            ctypes.POINTER(XWindowAttributes)]
        self.x11.XTranslateCoordinates.argtypes = [ctypes.c_void_p, ctypes.c_ulong,
            ctypes.c_ulong, ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.c_int),
            ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_ulong)]
        self.x11.XFree.argtypes = [ctypes.c_void_p]
        self.x11.XCloseDisplay.argtypes = [ctypes.c_void_p]
        self.x11.XFlush.argtypes = [ctypes.c_void_p]
        self.x11.XRaiseWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
        self.x11.XSetInputFocus.argtypes = [ctypes.c_void_p, ctypes.c_ulong,
            ctypes.c_int, ctypes.c_ulong]
        self.xtst.XTestFakeMotionEvent.argtypes = [ctypes.c_void_p, ctypes.c_int,
            ctypes.c_int, ctypes.c_int, ctypes.c_ulong]
        self.xtst.XTestFakeButtonEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint,
            ctypes.c_int, ctypes.c_ulong]
        self.display = self.x11.XOpenDisplay(None)
        if not self.display:
            raise AssertionError(f"Cannot open X11 display {os.environ.get('DISPLAY')}")
        self.root = self.x11.XDefaultRootWindow(self.display)

    def close(self):
        if self.display:
            self.x11.XCloseDisplay(self.display)
            self.display = None

    def children(self, window):
        root = ctypes.c_ulong()
        parent = ctypes.c_ulong()
        children = ctypes.POINTER(ctypes.c_ulong)()
        count = ctypes.c_uint()
        if not self.x11.XQueryTree(self.display, window, ctypes.byref(root),
                ctypes.byref(parent), ctypes.byref(children), ctypes.byref(count)):
            return []
        try:
            return [children[index] for index in range(count.value)]
        finally:
            if children:
                self.x11.XFree(children)

    def find_window(self):
        candidates = []
        for window in self.children(self.root):
            name = ctypes.c_char_p()
            if self.x11.XFetchName(self.display, window, ctypes.byref(name)) and name:
                title = name.value.decode("utf-8", "replace")
                self.x11.XFree(name)
                if title == "Kitsune":
                    attributes = XWindowAttributes()
                    if self.x11.XGetWindowAttributes(self.display, window,
                            ctypes.byref(attributes)) and attributes.map_state == 2:
                        candidates.append((window, attributes))
        if len(candidates) != 1:
            raise AssertionError(f"Expected one mapped Kitsune window, found {len(candidates)}")
        return candidates[0]

    def click_first_card(self, narrow):
        deadline = time.monotonic() + 10
        while True:
            try:
                window, attributes = self.find_window()
                break
            except AssertionError:
                if time.monotonic() >= deadline:
                    raise
                time.sleep(0.05)
        relative_x = attributes.width // 4 if narrow else int(attributes.width * 0.39)
        relative_y = min(180, attributes.height // 3)
        root_x = ctypes.c_int()
        root_y = ctypes.c_int()
        child = ctypes.c_ulong()
        if not self.x11.XTranslateCoordinates(self.display, window, self.root,
                relative_x, relative_y, ctypes.byref(root_x), ctypes.byref(root_y),
                ctypes.byref(child)):
            raise AssertionError("Could not translate the card coordinates to the X11 root")
        print(f"X11 click: window={window} size={attributes.width}x{attributes.height} "
              f"relative=({relative_x},{relative_y}) root=({root_x.value},{root_y.value})", flush=True)
        self.x11.XRaiseWindow(self.display, window)
        self.x11.XSetInputFocus(self.display, window, 1, 0)
        self.xtst.XTestFakeMotionEvent(self.display, 0, root_x.value, root_y.value, 0)
        self.xtst.XTestFakeButtonEvent(self.display, 1, 1, 0)
        self.xtst.XTestFakeButtonEvent(self.display, 1, 0, 0)
        self.x11.XFlush(self.display)

    def scroll(self, button):
        window, attributes = self.find_window()
        relative_x = attributes.width // 2
        relative_y = attributes.height // 2
        root_x = ctypes.c_int()
        root_y = ctypes.c_int()
        child = ctypes.c_ulong()
        if not self.x11.XTranslateCoordinates(self.display, window, self.root,
                relative_x, relative_y, ctypes.byref(root_x), ctypes.byref(root_y),
                ctypes.byref(child)):
            raise AssertionError("Could not translate the scroll coordinates to the X11 root")
        self.x11.XRaiseWindow(self.display, window)
        self.x11.XSetInputFocus(self.display, window, 1, 0)
        self.xtst.XTestFakeMotionEvent(self.display, 0, root_x.value, root_y.value, 0)
        for _ in range(40):
            self.xtst.XTestFakeButtonEvent(self.display, button, 1, 0)
            self.xtst.XTestFakeButtonEvent(self.display, button, 0, 0)
            self.x11.XFlush(self.display)
            time.sleep(0.03)


def wait_for(process, description, predicate, requests, timeout=20):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if process.poll() is not None:
            stdout, stderr = process.communicate()
            raise AssertionError(f"kitsune exited while waiting for {description}: "
                                 f"status={process.returncode}\nstdout:\n{stdout}\nstderr:\n{stderr}")
        if predicate():
            return
        time.sleep(0.05)
    raise AssertionError(f"Timed out waiting for {description}; requests={requests()}")


def use_catalog_navigation(env):
    """Run catalog interaction scenarios with an existing user's tab order."""
    app_id = env.get("KITSUNE_TEST_APPLICATION_ID", "net.armatik.Kitsune")
    env["GSETTINGS_BACKEND"] = "keyfile"
    path = Path(env["XDG_CONFIG_HOME"]) / "glib-2.0" / "settings" / "keyfile"
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists():
        tabs = json.dumps(["catalog", "genres", "franchises", "tags"])
        path.write_text(f"[{app_id.replace('.', '/')}]\nnavbar-desktop='{tabs}'\nnavbar-mobile='{tabs}'\n")


def run_mode(binary, fixture, mode, narrow):
    storage_profile = os.environ.get("KITSUNE_TEST_STORAGE_PROFILE", "kitsune")
    with tempfile.TemporaryDirectory(prefix=f"kitsune-slice-{mode}-") as home:
        # Like test_library_smoke: without the storage dirs the app raises the
        # storage error banner, shrinking the viewport until wide auto-pagination
        # hinges on a race between the recheck idle and GTK allocation.
        (Path(home) / "data" / storage_profile).mkdir(parents=True, exist_ok=True)
        (Path(home) / "cache" / storage_profile / "releases").mkdir(parents=True, exist_ok=True)
        env = os.environ.copy()
        env.update({
            "GDK_BACKEND": "x11",
            "GSETTINGS_BACKEND": "memory",
            "HOME": home,
            "XDG_DATA_HOME": str(Path(home) / "data"),
            "XDG_CACHE_HOME": str(Path(home) / "cache"),
            "XDG_CONFIG_HOME": str(Path(home) / "config"),
            "KITSUNE_API_BASE_URL": fixture.base_url,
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
            wait_for(process, f"{mode} catalog page 1",
                lambda: any(urlsplit(request).path == "/anime/catalog/releases" and
                    parse_qs(urlsplit(request).query).get("page") == ["1"]
                    for request in fixture.snapshot()), fixture.snapshot)
            first_page_posters = {f"/posters/{release_id}.png" for release_id in range(1, 7)}
            cache = Path(home) / "cache" / storage_profile / "posters"
            wait_for(process, f"{mode} first six catalog posters downloaded and decoded",
                lambda: first_page_posters.issubset(fixture.snapshot())
                and len(list(cache.glob("*.png"))) >= 6, fixture.snapshot)
            if narrow:
                x11.scroll(5)
            wait_for(process, f"{mode} catalog page 2",
                lambda: any(urlsplit(request).path == "/anime/catalog/releases" and
                    parse_qs(urlsplit(request).query).get("page") == ["2"]
                    for request in fixture.snapshot()), fixture.snapshot)
            if narrow:
                x11.scroll(4)
            # The page-2 request can be issued before the flowbox children are
            # allocated, so a single click may land on a non-interactive grid.
            # Retry the click until the release request appears (condition-based,
            # like a user re-clicking); the release/poster/liveness/CRITICAL
            # assertions below are unchanged.
            release_deadline = time.monotonic() + 20
            while True:
                x11.click_first_card(narrow)
                try:
                    wait_for(process, f"{mode} release",
                        lambda: "/anime/releases/smoke-release" in fixture.snapshot(),
                        fixture.snapshot, timeout=2)
                    break
                except AssertionError:
                    if process.poll() is not None or time.monotonic() >= release_deadline:
                        raise
            wait_for(process, f"{mode} poster", lambda: "/poster.png" in fixture.snapshot(), fixture.snapshot)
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
        print(f"{mode} requests: {json.dumps(requests)}", flush=True)
        print(f"{mode} lifetime: {time.monotonic() - started:.3f}s", flush=True)


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: test_slice_smoke.py BINARY FIXTURE_DIR")
    global x11
    try:
        x11 = X11()
    except OSError as error:
        print(f"SKIP: X11/XTest libraries unavailable: {error}")
        return 77
    try:
        for mode, narrow in (("wide", False), ("narrow", True)):
            with FixtureServer(sys.argv[2]) as fixture:
                run_mode(sys.argv[1], fixture, mode, narrow)
    finally:
        x11.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
