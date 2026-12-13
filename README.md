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

- Vala compiler
- GTK 4 development files
- Libadwaita >= 1.6 development files
- GStreamer >= 1.24 development files (with gtk4paintablesink and hlsdemux plugins)
- Libsoup 3 development files
- JSON-GLib development files
- libsecret development files (Linux)
- Meson 1.0+
- Blueprint Compiler
- Python 3 with pytest (test harness only)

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

### Native application and tests

Kitsune is a native Vala application. The default build installs the `kitsune` executable with stable application ID `net.armatik.Kitsune`; no alternate application implementation is built or installed. The application preserves the existing XDG directory layout, JSON storage formats, GSettings keys and token-storage behavior.

The test suite contains 62 native tests (57 non-X11 + 5 X11), plus desktop/AppStream/schema validation when the corresponding tools are available. Four rollback suites use frozen fixtures and subprocess contracts through pytest `--noconftest`; Python harness scripts under `tests/vala/` are test-only and are not installed.

```bash
meson test -C _build --print-errorlogs vala-version
tests/run-headless.sh meson test -C _build --print-errorlogs
```

The headless runner starts an isolated Mutter compositor and does not map windows on the user's desktop. X11 smoke tests use a standalone display and local fixture servers with isolated temporary profiles; no live service is contacted. Account and synchronization tests additionally use a private D-Bus session and an in-memory mock Secret Service. macOS integration is deferred in the current Phase 8 acceptance scope.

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
