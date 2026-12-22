# Kitsune

GNOME anime client for the AniLibria API. Native Vala + GTK4 + Libadwaita + GStreamer + Soup3.

Stable app ID: `net.armatik.Kitsune`; executable: `kitsune`; license: GPL-3.0-or-later.

## Commands

```bash
# Build & install
meson setup _build -Dprefix=$HOME/.local
meson compile -C _build
meson install -C _build

# GTK and other headless tests
tests/run-suite.sh headless -C _build

# Frozen rollback contracts and isolated X11 tests
tests/run-suite.sh rollback -C _build
tests/run-suite.sh x11 -C _build

# Optional Linux round trip in a temporary GNOME Keyring after building
tests/run-suite.sh secrets -C _build

# i18n (ONLY through Meson, never xgettext directly)
meson compile -C _build kitsune-pot
meson compile -C _build kitsune-update-po

# Clean rebuild
rm -rf _build && meson setup _build && meson compile -C _build
```

The default build always produces the native `kitsune` executable. There is no build option selecting another application implementation. Python 3 is a Meson test-harness dependency only; Python application modules, PyGObject, cairo and keyring are not build or runtime dependencies.

## Architecture

```
src/vala/
├── core/       # Models, media URL resolution, JSON helpers
├── api/        # ApiTransport/ApiClient (Soup3), request state, API errors
├── auth/       # SessionManager, OTP challenge, account data wiper interface
├── storage/    # Atomic writes, storage paths/status, watch-position/pending-queue stores, Library facade
├── sync/       # PendingQueue, SyncEngine, SyncDrainDispatcher, SyncPullMerger
├── platform/   # Token store interfaces, libsecret backend, Mutter display rotation
├── player/     # Replaceable PlayerBackend and GStreamer playbin3 implementation
├── ui/         # Catalog/release/tags/auth/profile/player views, dialogs, image loader, widgets/
├── window.vala # Navigation window, auth/profile rows, expired banner
└── application.vala, main.vala

src/kitsune/
├── ui/*.blp           # Shared Blueprint UI definitions (8 files)
└── ui/widgets/*.blp   # Shared Blueprint widget definitions (5 files)

src/kitsune.gresource.xml  # Shared resource manifest
src/aniliberty-logo.svg    # Shared logo resource
```

The native application implements catalog and discovery, search, release and episode flows, local library and tags, account authentication and synchronization, GStreamer playback, preferences and localization. It uses the stable application ID and preserves the existing XDG directory layout, JSON schemas, GSettings keys, token-storage contract and rollback fixtures.

macOS: `scripts/bundle-macos.sh` builds a self-contained `.app` + DMG and `scripts/test-isolated.sh` smoke-tests it. The GitHub Actions workflow `.github/workflows/build-macos.yml` runs on main pushes and version tags (tags without a `v` prefix, for example `1.0.0`). macOS integration remains deferred in the current Phase 8 acceptance scope.

## Key Patterns

- **Async HTTP**: Soup3 callbacks through the GLib event loop — no asyncio and no worker-thread HTTP API.
- **UI Templates**: `.blp` → `.ui` (blueprint-compiler) → native C GResource; registration is explicit in `ValaApplication.startup`.
- **Storage**: Atomic JSON writes and corruption quarantine; preserve on-disk formats and unknown future versions.
- **Navigation**: `Adw.NavigationView`, push/pop pages and adaptive Libadwaita layouts.
- **Synchronization**: Persistent operation queue, queue-first writes, timecode batching and generation-safe account lifecycle.
- **Pub/sub**: Vala signals and explicit lifecycle/dispose handling; review weak references and callback ownership carefully.

## Sync subsystem

Bidirectional synchronization covers favorites, five built-in collections and watch positions:

- `src/vala/sync/pending-queue.vala` — persistent FIFO queue with coalescing, retry/backoff and in-flight tracking.
- `src/vala/api/request-scheduler.vala` — bounded HTTP dispatch, shared GETs and subscriber cancellation.
- `src/vala/sync/sync-engine.vala` — lifecycle, preflight and completion facade.
- `src/vala/sync/sync-checkpoint.vala` — per-account baseline, operation receipts and history cursor.
- `src/vala/sync/membership-plan.vala` and `timecode-plan.vala` — reconcile confirmed, local and incoming state.
- `src/vala/sync/history-import.vala` and `rating-sync.vala` — paginated history and background personal ratings.
- `src/vala/auth/session-restorer.vala` — restore a saved session, including retry of transient profile read failures.
- `src/vala/sync/sync-drain-dispatcher.vala` — queue draining and save-timecode batches (up to 50 per request).
- `src/vala/sync/sync-pull-merger.vala` — server pull, merge strategies, timecode application and reindexing.
- `src/vala/storage/watch-positions-store.vala` — versioned watch-position persistence and conflict handling.
- `src/vala/storage/episode-index-store.vala` — episode ID reverse index and raw-cache recovery.
- `src/vala/auth/session-manager.vala` — credentials/OTP login, expiry, logout and generation-safe cleanup.

## Gotchas

- `Adw.LayoutSlot` uses the GtkWidget `id` property, not `slot-name`.
- Blueprint `output: '.'` breaks because `configure_file` creates `_build/src/kitsune` as a file.
- Built-in Favorites has the fixed ID `favorites`.
- Watch position `-1` means fully watched; positions `<= 5` are removed.
- GResource path: `/net/armatik/Kitsune/window.ui` (widgets are at the same level, without a `widgets/` prefix).
- GTK widget tests must use `is_parallel: false`.

## Testing

- **Native**: 72 tests in each profile, with 67 non-X11 and 5 X11 tests (`vala_preview_smoke`, `vala_slice_smoke`, `vala_library_smoke`, `vala_auth_sync_smoke`, `vala_player_smoke`). The non-X11 set includes core/api/storage/auth/sync/platform/player tests, UI tests, four frozen rollback drivers and `vala-version` (exact stdout `2.0.0`).
- **Validation**: desktop, AppStream and schema tests are registered when their validation tools are installed.
- The four rollback drivers in `tests/test_vala_rollback*.py` run pytest with `--noconftest` and use frozen fixtures/subprocess contracts, not production Python modules.
- Python harness scripts under `tests/vala/` are test-only and are not installed.
- Meson logs the inherited environment. The `tests/run-suite.sh` wrapper passes a small allowlist and selects the corresponding test suite.
- Run routine GUI tests through `tests/run-headless.sh`, which starts isolated headless Mutter and never maps windows on the user's desktop. Run the X11 suite with `tests/run-headless-x11.sh` for a private Xvfb or Xwayland display. Rootful `tests/run-xwayland.sh` is reserved for explicitly requested visible/X11-specific debugging.
- The enabled native suite runs in the `vala-dev` container plus a host display server. Rollback gates run on the host because the container Python environment lacks `idna`.
- Source of truth for test lists: `tests/meson.build`, `tests/vala/meson.build` and their subdirectories.

## Code Style

- Vala/GObject with GTK4 and Libadwaita; follow existing ownership and naming conventions.
- Strings: `_()` for gettext localization.
- GSettings for user preferences.
- No ORM; native storage uses the existing XDG/JSON formats. Linux tokens use libsecret.
