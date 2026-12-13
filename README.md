<p align="center">
  <img src="data/icons/hicolor/scalable/apps/net.armatik.Kitsune.svg" width="128" height="128" alt="Kitsune">
</p>

<h1 align="center">Kitsune</h1>

<p align="center">Libadwaita client for watching anime from <a href="https://anilibria.top">AniLiberty</a></p>

<p align="center">
  <a href="https://altlinux.space/alt-gnome/Kitsune/src/branch/main/LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg" alt="License"></a>
</p>

> Kitsune is an unofficial client. All content (catalog, descriptions, and subtitles) is provided in Russian by the [AniLiberty](https://anilibria.top) team through their public API.

## Features

- Release catalog with filters by genre, year, season, and type
- Search by title with instant results
- Release page with details, episode list, voice cast, and torrents
- Built-in video player with HLS playback and quality control
- Browse by genres and franchises
- Tags and favorites for organizing your library
- Episode watch progress tracking
- Customizable navigation — tab order and visibility
- Watch position saving
- Poster and release data caching for offline access
- Adaptive interface for desktop and mobile devices
- Russian and English language support

## Screenshots

<p align="center">
  <img src="data/screenshots/Kitsune-1.png" alt="Kitsune">
</p>

## Installation

### From ALT Linux repository

```sh
apt-get update
apt-get install kitsune-adw
```

### From ALS (ALT Linux Space)

```sh
apt-repo add rpm https://altlinux.space/api/packages/armatik/alt/group/sisyphus.repo noarch classic
apt-get update
apt-get install kitsune
```

### Building from source

**Dependencies:**

- Python 3.12+
- GTK 4
- Libadwaita >= 1.6
- GStreamer >= 1.24 (with gtk4paintablesink and hlsdemux plugins)
- Libsoup 3
- Meson 1.0+
- Blueprint Compiler
- python3-keyring (for session token storage)

**Build and install:**

```bash
meson setup _build
meson compile -C _build
sudo meson install -C _build
```

**Runtime dependencies:**

For proper video playback you also need:

- gst-plugin-gtk4
- libwebp-pixbuf-loader

### Optional Vala preview

A separate native Vala preview is available for migration development. The core, API, storage, and platform foundation is implemented, along with a real read-only catalog→release slice, the local library core, and the local-only Favorites and Tags UI: catalog pagination, poster images, navigation, offline handling, watch-position mutations, tags, episode index, raw release cache, auto-collections and a local Library facade with Python 1.0.0 rollback coverage. Phase 4 adds account authentication and synchronization: credentials/OTP login, persistent sessions, queue-backed favorites/collections/timecode sync, merge/pull/reindex, account cleanup, and functional auth/profile UI, with Python 1.0.0 rollback and fixture-only acceptance tests. Phase 5 adds the desktop player: a replaceable backend interface, GStreamer playbin3 playback, complete PlayerView controls and episode navigation, Mutter rotation, queue-first position flushing, and guarded close-time sync, with HLS/EOS/Python 1.0.0 rollback acceptance tests. Phase 6 adds discovery and search (search dialog, search navigation, discovery API, release actions, episode flows, adult-content gating), the preferences window with storage-usage and accent-color support, and localization; the SyncEngine internals are split into `SyncDrainDispatcher` (queue draining with timecode batching) and `SyncPullMerger` (server pull/merge strategies). macOS-only media keys are excluded; Android support remains a later phase behind the backend interface. The Python application remains the default (`-Dvala=disabled`); the opt-in preview is built with `-Dvala=enabled` and uses application ID `net.armatik.Kitsune.Devel`, so it is isolated from the stable `net.armatik.Kitsune` application and does not access its profile.

Building the preview requires a Vala compiler and the native GTK4/Libadwaita development files:

```bash
meson setup _build-vala-native -Dvala=enabled
meson compile -C _build-vala-native
meson test -C _build-vala-native --print-errorlogs vala-version
tests/run-xwayland.sh meson test -C _build-vala-native --print-errorlogs vala_preview_smoke vala_slice_smoke
```

The executable is `_build-vala-native/src/vala/kitsune-vala`. The Xwayland runner starts a standalone 1920x1080 display, guarantees that geometry (or fails fast), and sets `GDK_BACKEND=x11` for the smoke tests, which run against isolated temporary profiles and a local fixture server — no live service is contacted. The auth/sync acceptance smoke additionally uses a private D-Bus session and an in-memory mock Secret Service restricted to the Devel application. The default Python suite has 30 tests; with `-Dvala=enabled` the native Vala suite has 61 (56 non-X11 + 5 X11), for 91 enabled tests in total. The Phase 5 additions are `vala_gst_player`, `vala_player_view`, `vala_display_rotate`, `vala_player_smoke`, and `vala_rollback_player`; the Phase 6 additions include `vala_localization`, `vala_search_dialog`, `vala_search_navigation`, `vala_preferences_window`, `vala_discovery_api`, `vala_release_actions`, `vala_episode_flows`, `vala_adult_gating`, and `vala_application_actions`. Without `-Dvala=enabled`, no Vala toolchain is required and the preview is not built or installed.

## Community

- [Telegram channel](https://t.me/kitsune_linux) — news and updates
- [Telegram chat](https://t.me/kitsune_linux_chat) — discussion and support
- [Bug tracker](https://altlinux.space/alt-gnome/Kitsune/issues) — report an issue

## Contributing

Contributions in the form of fixes and improvements are welcome.

### Translation

Translations are managed through Meson:

```bash
meson compile -C _build kitsune-pot          # Update translation template
meson compile -C _build kitsune-update-po    # Update translation files
```

## AniLiberty

Kitsune is powered by content from the [AniLiberty](https://anilibria.top) team — a non-commercial project dedicated to translating and dubbing anime.

- [Website](https://anilibria.top)
- [Telegram](https://t.me/anilibria)
- [VK](https://vk.com/anilibria)
- [API documentation](https://anilibria.top/api/docs/v1)

## License

Kitsune is licensed under [GPL-3.0-or-later](LICENSE).

---

> AI tools were used during the development of this project.
