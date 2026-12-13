# Kitsune

GNOME anime client for AniLibria API. Python 3.13 + GTK4 + Libadwaita 1.8 + GStreamer 1.28 + Soup3.

App ID: `net.armatik.Kitsune`, License: GPL-3.0-or-later

## Commands

```bash
# Build & install
meson setup _build -Dprefix=$HOME/.local
meson compile -C _build
meson install -C _build

# Tests (30 Meson tests: 17 non-GUI + 10 widget via xvfb-run + 3 validation)
meson test -C _build

# i18n (ONLY through Meson, never xgettext directly)
meson compile -C _build kitsune-pot/kitsune-update-po

# Optional native Vala preview (disabled by default: -Dvala=disabled)
meson setup _build-vala-native -Dvala=enabled
meson compile -C _build-vala-native
meson test -C _build-vala-native --print-errorlogs vala-version
tests/run-xwayland.sh meson test -C _build-vala-native --print-errorlogs vala_preview_smoke vala_slice_smoke

# Clean rebuild
rm -rf _build && meson setup _build && meson compile -C _build
```

## Architecture

```
src/kitsune/
├── api/client.py          # Soup3 async HTTP (callback pattern, not asyncio)
├── auth/                  # Account session and token storage
│   ├── session.py         # SessionManager: login/OTP/logout, 401 expiry
│   └── token_store.py     # Bearer token via python-keyring (no backend → logged out)
├── models/                # Dataclasses with from_dict() parsing
│   ├── release.py         # Release, Episode, Genre, Member, Torrent
│   ├── catalog.py         # CatalogResponse, PaginationMeta
│   ├── franchise.py       # Franchise
│   ├── user.py            # User
│   └── collection.py      # CollectionEntry, Timecode
├── player/
│   ├── gst_player.py      # GStreamer playbin3 + gtk4paintablesink
│   ├── display_rotate.py  # Mutter D-Bus screen rotation
│   └── macos_media_keys.py# MPRemoteCommandCenter integration (macOS only)
├── storage/               # JSON files in XDG dirs, atomic writes (fsync → rename)
│   ├── release_cache.py   # ~/.cache/kitsune/releases/
│   ├── tags_store.py      # ~/.local/share/kitsune/tags.json
│   ├── watch_positions.py # ~/.local/share/kitsune/watch_positions.json
│   ├── pending_queue.py   # ~/.local/share/kitsune/pending_ops.json
│   ├── sync_manager.py    # Bidirectional sync (see Sync subsystem)
│   ├── episode_index.py   # episode_id → (release_id, ordinal) reverse index
│   ├── auto_collections.py# Watching→Watched/Postponed/Abandoned automation
│   └── search_index.py    # Local search index
└── ui/
    ├── *_view.py           # Views (catalog, search, release, player, genres, franchises, tags, profile)
    ├── *.blp               # Blueprint UI definitions (8 files)
    └── widgets/            # Reusable widgets (content_grid, release_card, genre_card, franchise_card, tag_card)
        └── *.blp           # Blueprint widget definitions (5 files)
```

The optional `src/vala/` tree is a separate native executable (`kitsune-vala`), not code loaded into the Python process. The core/api/storage/platform foundation, a real read-only catalog→release slice, the local library core, and the local-only Favorites and Tags UI are implemented: catalog pagination, poster image loading and caching, catalog↔release navigation, offline handling, watch-position mutations, tags, episode index, raw release cache, auto-collections and a local Library facade with Python 1.0.0 rollback coverage. Phase 4 adds account authentication and synchronization: credentials/OTP login, persistent generation-safe sessions, queue-backed favorites/collections/timecode sync, merge/pull/reindex, account cleanup, and functional auth/profile UI with Python 1.0.0 rollback and fixture-only acceptance coverage. Phase 5 adds the desktop player: a replaceable PlayerBackend, GStreamer playbin3 playback, full PlayerView controls and episode navigation, Mutter display rotation, queue-first position flush, guarded close-time sync, and HLS/EOS/rollback acceptance coverage. Phase 6 adds discovery and search (search dialog, search navigation, discovery API, release actions, episode flows, adult-content gating, navbar registry), the preferences window with storage-usage and accent-color support, and localization (GMO catalog + `vala_localization`); the SyncEngine internals are split into `SyncDrainDispatcher` (queue draining with timecode batching) and `SyncPullMerger` (server pull/merge strategies). macOS-only media keys remain excluded; Android support remains a later phase behind the existing backend interface. The default build stays Python (`-Dvala=disabled`); the opt-in preview is enabled with `-Dvala=enabled`, uses `net.armatik.Kitsune.Devel`, and does not access the stable Python profile.

```
src/vala/
├── core/       # Models, media URL resolution, JSON helpers
├── api/        # ApiTransport/ApiClient (Soup3), request state, API errors
├── auth/       # SessionManager, OTP challenge, account data wiper interface
├── storage/    # Atomic writes, storage paths/status, watch-position/pending-queue stores, Library facade
├── sync/       # PendingQueue, SyncEngine, SyncDrainDispatcher (queue drain, timecode batching), SyncPullMerger (pull/merge strategies)
├── platform/   # Token store interfaces, libsecret backend, Mutter display rotation
├── player/     # Replaceable PlayerBackend and GStreamer playbin3 implementation
├── ui/         # Catalog/release/tags/auth/profile/player views, dialogs, image loader, widgets/
├── window.vala # Navigation window, auth/profile rows, expired banner
└── application.vala, main.vala
```

See `docs/superpowers/specs/2026-12-09-vala-migration-design.md` for the migration design.

macOS: `scripts/bundle-macos.sh` builds a self-contained `.app` + DMG,
`scripts/test-isolated.sh` smoke-tests it; GitHub Actions workflow
`.github/workflows/build-macos.yml` runs on main pushes and version tags
(tags without `v` prefix, e.g. `1.0.0`).

## Key Patterns

- **Async HTTP**: Soup3 callback `(data, error)` via GLib event loop — no asyncio, no threads
- **UI Templates**: `.blp` → `.ui` (blueprint-compiler) → `.gresource` (glib-compile-resources)
  - Two `custom_target` needed for ui/ and ui/widgets/ directories
  - `install_subdir` must `exclude_files` all `.blp` files
- **Models**: Dataclasses with `from_dict(cls, data)` factory, safe `.get()` defaults
- **Storage**: Atomic JSON writes (mkstemp → write → close → replace)
- **Navigation**: Adw.NavigationView, push/pop pages, Adw.MultiLayoutView for adaptive layout
- **Widget binding**: `@Gtk.Template(resource_path=...)` + `Gtk.Template.Child()`

## Sync subsystem

Bidirectional sync with the AniLibria account (favorites, 5 built-in collections,
watch positions) is organized around a persistent operation queue. Every local
write (star a release, mark an episode as watched, etc.) is enqueued in
`PendingQueue` and then drained asynchronously to the server:

- `src/kitsune/storage/pending_queue.py` — persistent FIFO queue (`~/.local/share/kitsune/pending_ops.json`) with coalescing, exponential backoff retry `[10, 30, 60, 120, 300, 600]`, and in-memory in-flight tracking.
- `src/kitsune/storage/sync_manager.py` — `SyncManager` routes write-through through the queue, drains via `GLib.idle_add`, batches save_timecode ops (up to 50 per HTTP call), reacts to `session-expired` (pause) / `session-restored` (resume) / `logged-out` (clear queue).
- `src/kitsune/storage/watch_positions.py` — v2 schema `{version, entries: {key: {pos, episode_id, updated_at}}}` with lazy v1 migration. `apply_server_entry` does conflict resolution (local wins on tie).
- `src/kitsune/storage/episode_index.py` — reverse index `episode_id → (release_id, ordinal)`, populated opportunistically by `release_cache.save`, used as fallback for pulled timecodes.
- `src/kitsune/auth/session.py` — `SessionManager` has `is_expired()` / `clear_expired()` / `force_logout_cleanup()`; 401 from server flips `_expired=True`. `logout()` wipes all synced local data before the server POST.
- Session-expired banner — inline `Adw.Banner` in `window.blp` next to `offline_banner`; revealed by `session-expired`, hidden by `session-restored` / `logged-out`. `button-clicked` → `on_session_banner_login` in `window.py` opens the auth dialog.
- `src/kitsune/ui/profile_view.py` — pending-ops indicator with retry-now button, subscribed to `queue-changed` / `sync-complete`.

Pub/sub everywhere uses the callback-list pattern (`connect_*` methods storing callables in a list), NOT GObject signals.

For the full architecture + stage-by-stage history see
`docs/superpowers/specs/2026-04-12-sync-overhaul-design.md`.

## Gotchas

- `Adw.LayoutSlot` uses GtkWidget `id` property, NOT `slot-name`
- Blueprint `output: '.'` breaks because `configure_file` creates `_build/src/kitsune` as a file
- Built-in "Избранное" tag has hardcoded `id='favorites'`, `builtin=True`
- Watch position `-1` means fully watched; position `<= 5` is removed from storage
- GResource path: `/net/armatik/Kitsune/window.ui` (widgets same level, no widgets/ prefix)
- Widget tests must run `is_parallel: false` (GTK not thread-safe)

## Testing

- **Non-GUI** (17): models, watch_positions, tags_store, navbar, storage,
  search_index, release_cache, user_model, collection_model, token_store,
  session, sync_manager, pending_queue, episode_index, sync_flow, api_client,
  auto_collections — fast, no display
- **Widget** (10): episode_logic, content_grid, tags_view, catalog_view,
  genres_view, release_card, tag_card, release_view, player_view,
  profile_view — need xvfb-run, `is_parallel: false`
- **Native Vala** (61, only with `-Dvala=enabled`): 56 non-X11 + 5 X11 (`is_parallel: false`; X11 suites via `tests/run-xwayland.sh`). core/api/storage/auth/sync/platform/player unit tests, UI widget/view tests, `vala_session`, `vala_pending_queue`, `vala_sync_engine`, `vala_auth_dialog`, `vala_profile_view`, `vala_gst_player`, `vala_player_view`, `vala_display_rotate`, `vala_localization`, `vala_search_dialog`, `vala_search_navigation`, `vala_preferences_window`, `vala_discovery_api`, `vala_release_actions`, `vala_episode_flows`, `vala_adult_gating`, `vala_application_actions`, `vala_rollback`, `vala_rollback_library`, `vala_rollback_sync`, `vala_rollback_player`, `vala-version` (exact stdout `1.0.0`), `vala_preview_smoke`, `vala_slice_smoke`, `vala_library_smoke`, `vala_auth_sync_smoke`, and `vala_player_smoke` (fixture-only auth/sync and HLS/direct-media playback, EOS auto-next and real-WM close flush; Devel-only isolation). Run routine GUI tests through `tests/run-headless.sh`, which starts an isolated headless Mutter with the requested virtual geometry and never maps windows on the user's desktop. Rootful `tests/run-xwayland.sh` is reserved for explicitly requested visible/X11-specific debugging; never use it for routine test runs. The enabled suite runs in the `vala-dev` container plus a host display server; its Python environment lacks `idna`, so rollback/Python gates run on the host — the host default suite (30/30) remains the Python regression gate. Full enabled suite: 91 tests (30 Python + 61 native).
- Source of truth for test lists: `tests/meson.build` and `tests/vala/meson.build`
- Fixtures in `conftest.py`: `mock_client` (StubClient), `mock_tags`, `mock_cache`, `sample_release`, `sample_genre`, `sample_tag`

## Code Style

- Python, no type annotations enforced
- Strings: `_()` for i18n (gettext via builtins)
- GSettings for all user preferences
- No ORM — everything through system PyGObject; single pip dependency: `keyring` (token storage)
