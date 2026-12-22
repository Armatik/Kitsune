# SPDX-License-Identifier: GPL-3.0-or-later
"""Run only under tests/run-headless-x11.sh on a private session bus."""
import ctypes
import json
import os
from pathlib import Path
import random
import signal
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zlib

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tests/vala'))
from test_slice_smoke import FixtureServer, X11, wait_for


def poster():
    # Deterministic RGB image with ~70 KiB of incompressible data.
    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data))
    rng = random.Random(12)
    scale = int(os.environ.get('KITSUNE_PERF_POSTER_SCALE', '1'))
    if scale not in range(1, 5):
        raise ValueError('poster scale must be 1–4')
    pixels = b''.join(b'\0' + rng.randbytes(120) * (10 * scale) for _ in range(560 * scale))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>2I5B', 400 * scale, 560 * scale, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(pixels)) + chunk(b'IEND', b''))


class Link:
    def __init__(self, rate):
        self.rate = rate
        self.lock = threading.Lock()
        self.deadline = 0
        self.drop_release = os.environ.get('KITSUNE_PERF_DROP') == '1'
        self.releases = 0

    def send(self, stream, body):
        time.sleep(float(os.environ.get('KITSUNE_PERF_RTT_MS', '0')) / 1000)
        # Truncate the second detail response after headers. The cached
        # release should stay usable and the next visit must revalidate it.
        if self.drop_release and body.startswith(b'{') and b'"episodes"' in body and b'"data"' not in body:
            with self.lock:
                self.releases += 1
                if self.releases == 2:
                    body = body[:len(body) // 2]
        for i in range(0, len(body), 4096):
            piece = body[i:i + 4096]
            with self.lock:
                self.deadline = max(time.monotonic(), self.deadline) + len(piece) / (self.rate * 1024)
                deadline = self.deadline
            time.sleep(max(0, deadline - time.monotonic()))
            stream.write(piece)


def back(x11):
    x11.x11.XKeysymToKeycode.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
    x11.xtst.XTestFakeKeyEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong]
    alt, left = [x11.x11.XKeysymToKeycode(x11.display, k) for k in (0xffe9, 0xff51)]
    for key, down in ((alt, 1), (left, 1), (left, 0), (alt, 0)):
        x11.xtst.XTestFakeKeyEvent(x11.display, key, down, 0)
    x11.x11.XFlush(x11.display)


def run(x11, server, home, rate, count, mode):
    profile = 'kitsune-devel'
    cache = home / 'cache' / profile
    (home / 'data' / profile).mkdir(parents=True, exist_ok=True)
    (cache / 'releases').mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, HOME=str(home), XDG_CACHE_HOME=str(home / 'cache'),
               XDG_CONFIG_HOME=str(home / 'config'), XDG_DATA_HOME=str(home / 'data'),
               GSETTINGS_BACKEND='memory', KITSUNE_API_BASE_URL=server.base_url,
               KITSUNE_MEDIA_BASE_URL=server.base_url)
    command = ['env', 'LD_PRELOAD=' + str(Path(sys.argv[2]).resolve()), sys.argv[1]]
    if os.environ.get('PERF_DIR'):
        path = Path(os.environ['PERF_DIR']) / f'{rate}-{mode}.data'
        command = ['perf', 'record', '-e', 'cpu-clock:u', '-F', '499', '--user-callchains', '--call-graph',
                   'dwarf,8192', '-o', str(path), '--', *command]
    before = len(server.snapshot())
    def requests():
        return server.snapshot()[before:]
    with tempfile.TemporaryFile(mode='w+') as log:
        start = time.monotonic()
        proc = subprocess.Popen(command, env=env, stderr=log, start_new_session=True)
        try:
            wait_for(proc, 'catalog', lambda: any('catalog' in r for r in requests()), requests)
            wait_for(proc, 'poster cache', lambda: len(list((cache / 'posters').glob('*.png'))) >= 6, requests)
            time.sleep(.35)
            cycles = int(os.environ.get('KITSUNE_PERF_VISITS', '1'))
            if cycles < 1:
                raise ValueError('visits must be positive')
            rss = []
            visits = []
            for visit in range(cycles):
                if visit:
                    back(x11)
                    time.sleep(.5)
                previous = requests().count('/anime/releases/smoke-release')
                visits.append(time.monotonic())
                x11.click_first_card(env.get('KITSUNE_WINDOW_WIDTH') == '480')
                wait_for(proc, 'release', lambda: requests().count('/anime/releases/smoke-release') > previous,
                         requests, timeout=6)
                time.sleep((2 if not visit else .65) + count / 300)
                if not os.environ.get('PERF_DIR'):
                    status = Path(f'/proc/{proc.pid}/status').read_text()
                    rss.append(int(status.split('VmRSS:')[1].split()[0]))
            assert proc.poll() is None
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGTERM)
            proc.wait(timeout=5)
            log.seek(0)
            output = log.read()
            for line in output.splitlines():
                if not line.startswith('TRACE '):
                    print(line, file=sys.stderr)
    assert 'CRITICAL' not in output
    events = [line.split() for line in output.splitlines() if line.startswith('TRACE ')]
    rows = [int(e[2]) / 1e6 for e in events if e[1] == 'row']
    paints = [int(e[2]) / 1e6 for e in events if e[1] == 'paint']
    click = visits[0]
    frame_start = None
    frame_times = []
    for event in events:
        if event[1] == 'begin':
            frame_start = int(event[2])
        elif event[1] == 'paint' and frame_start is not None and frame_start >= click * 1e6:
            frame_times.append((int(event[2]) - frame_start) / 1000)
            frame_start = None
    assert paints
    for lo, hi in zip(visits, visits[1:] + [float('inf')]):
        assert sum(lo <= row < hi for row in rows) >= count, 'missing episode rows during navigation'

    def gaps(lo, hi):
        return [int(e[3])/1000 for e in events if e[1] == 'gap' and lo <= int(e[2])/1e6 < hi]
    delays = gaps(click, float('inf'))
    print(json.dumps(dict(rate=rate, mode=mode, episodes=count, rows=len(rows),
                          visits=cycles, rss_kib=rss,
                          posters=sum('poster' in r for r in requests()),
                          first_paint=round(1000*(paints[0]-start)),
                          catalog_gap=max(gaps(start, click), default=0),
                          first_row_paint=round(1000*(next(p for p in paints if p >= rows[0])-click)),
                          last_row=round(1000*(rows[-1]-click)),
                          first_list_added=round(1000*(rows[count-1]-click)),
                          max_frame_work=max(frame_times, default=0),
                          release_gap=max(delays, default=0),
                          over50=sum(d > 50 for d in delays))), flush=True)


def main():
    count = int(sys.argv[3])
    source = ROOT / 'tests/fixtures/ui'
    x11 = X11()
    try:
        for rate in map(int, sys.argv[4:]):
            with tempfile.TemporaryDirectory() as tmp:
                home = Path(tmp)
                for page in source.glob('catalog-page-*.json'):
                    (home / page.name).write_bytes(page.read_bytes())
                release = json.loads((source / 'release.json').read_text())
                release['episodes_total'] = count
                release['episodes'] = [dict(release['episodes'][0], ordinal=i, sort_order=i,
                                            id=f'00000000-0000-0000-0000-{i:012d}')
                                       for i in range(1, count+1)]
                (home / 'release.json').write_text(json.dumps(release))
                (home / 'poster.png').write_bytes(poster())
                link = Link(rate)
                with FixtureServer(home, link.send) as server:
                    for mode in ('cold', 'warm'):
                        run(x11, server, home, rate, count, mode)
                    if link.drop_release:
                        assert link.releases >= 3, 'expected a successful follow-up request after truncation'
    finally:
        x11.close()


if __name__ == '__main__':
    main()
