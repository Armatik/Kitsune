# Profiling the catalog and release page

Use a development build with symbols on Linux. Run from the repository root.
The script drives XTest inside a private display and bus. It never uses the
desktop account, external API or video. Each rate gets a new temporary home,
then a second process reuses its application cache. The OS page cache is left
alone. A local fixture shares a single body bandwidth budget (KiB/s) between
parallel requests in 4 KiB chunks. It does not simulate WAN latency or loss.

```sh
p="$PWD/_build/perf"
meson setup "$p" -Dprofile=development --buildtype=debugoptimized
meson compile -C "$p" kitsune
cc -shared -fPIC -o "$p/probe.so" tests/perf/probe.c $(pkg-config --cflags --libs gtk4) -ldl
mkdir -p "$p/schema"
cp "$p/data/net.armatik.Kitsune.Devel.gschema.xml" "$p/schema/"
glib-compile-schemas "$p/schema"
run_kitsune_profile() {
    env -i HOME="$HOME" USER="$USER" PATH="$PATH" LANG=C.UTF-8 \
        XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" GTK_A11Y=none ALSOFT_DRIVERS=null \
        GSETTINGS_SCHEMA_DIR="$p/schema" PERF_DIR="${PERF_DIR:-}" \
        KITSUNE_WINDOW_WIDTH="${KITSUNE_WINDOW_WIDTH:-900}" \
        dbus-run-session --config-file="$PWD/tests/gui-session.conf" -- \
        tests/run-headless-x11.sh python3 tests/perf/ui.py \
        "$p/src/vala/kitsune" "$p/probe.so" "$@"
}
run_kitsune_profile 300 300 650 1000
printf "[net.armatik.Kitsune.Devel]\\nepisodes-view='grid'\\n" >"$p/schema/50-grid.gschema.override"
glib-compile-schemas "$p/schema"
run_kitsune_profile 300 300 650 1000
KITSUNE_WINDOW_WIDTH=480 run_kitsune_profile 12 300 650 1000
```

For CPU samples, use a fresh output directory with permission to record
user-space cpu-clock events. Run separately from timing measurements.

```sh
export PERF_DIR="$(mktemp -d "$p/samples.XXXXXX")"
run_kitsune_profile 300 300 1000
perf report --stdio -i "$PERF_DIR/300-warm.data"
unset PERF_DIR
```

The JSON lines report milliseconds. A 4 ms high-priority GLib source logs
intervals of at least 16 ms. A zero gap means no interval reached 16 ms.
The probe begins at the first timeout dispatch and excludes startup before
that point. The first observed after-paint from launch is reported separately.
The click happens after six posters have been cached plus 350 ms to settle.
The release interval includes navigation, HTTP completion, layout and animation.
`over50` counts heartbeat gaps over 50 ms during this interval.
`max_frame_work` is the maximum before-paint to after-paint duration.
`first_row_paint` is the first after-paint following an episode insertion,
even if the row is below the fold. `last_row` times final insertion.
These timings include scheduling and software rendering. They cannot establish
a GPU presentation rate or identify individual CPU functions. Compare builds
on the same idle machine, with the same renderer, fixture and view mode.
