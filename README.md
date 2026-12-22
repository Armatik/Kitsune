<p align="center">
  <img src="data/icons/hicolor/scalable/apps/net.armatik.Kitsune.svg" width="128" height="128" alt="Kitsune">
</p>

<h1 align="center">Kitsune</h1>

<p align="center">Libadwaita client for watching anime from <a href="https://aniliberty.top">AniLiberty</a></p>

<p align="center">
  <a href="https://altlinux.space/alt-gnome/Kitsune/src/branch/main/LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg" alt="License"></a>
</p>

> Kitsune is an unofficial client. All content (catalog, descriptions, and subtitles) is provided in Russian by the [AniLiberty](https://aniliberty.top) team through their public API.

## Features

- Release catalog with filters by genre, year, season, and type
- Search by title with instant results
- Release page with details, episode list, voice cast, and torrents
- Built-in video player with HLS playback and quality control
- Browse by genres and franchises
- Tags and favorites for organizing your library
- Episode watch progress tracking
- Sync favorites, collections and watch progress across devices
- Personal ratings and comments on releases
- Customizable navigation — tab order and visibility
- Watch position saving
- Poster and release data caching for offline access
- Adaptive interface for desktop and mobile devices
- Russian and English language support

### Sync and offline use

When you first sign in, choose how to combine your local library with your account. Cancelling leaves guest progress on this device. Choose Sync now in your profile to return to the import options.

On first sign-in, Merge uploads titles found only on the device. When the same title already has different collection statuses on the website and the device, Merge keeps the website status.

After the first sync, Kitsune remembers the last confirmed state of each title. If you move a series from Abandoned to Watched on the website and leave it untouched in the app, the next sync leaves it only in Watched. Removals work the same way. Favorites and custom tags are independent of this status. When both sides change the status differently, a pending manual selection in the app takes precedence during reconciliation. Kitsune checks removals and automatic moves against the website to protect a new choice there.

When two devices play the same episode forward, Kitsune keeps the furthest known position. Completion takes priority over partial progress. You can still rewind or start the episode again. The API has no revision for conditional writes, so simultaneous changes between a check and a save can still overwrite each other.

Kitsune checks for changes every five minutes. It runs a full sync on the first import and after 24 hours. A manual refresh can reuse a recent complete history if the server still reports the same history markers. Personal ratings load gradually. The editor lists only ratings already known on this device.

When offline, you can still browse cached content, edit local tags, change settings and sign out locally. Account changes and progress updates pause until the connection returns. Guests can keep using the local library. Kitsune checks outstanding changes against the server before retrying uncertain writes.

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

### Flatpak and Android on ALS

After the first publication, open [Kitsune Packages](https://altlinux.space/armatik/Kitsune/packages) and select the Generic package `kitsune-stable` or `kitsune-devel`. Each version contains an x86_64 Flatpak, a signed arm64 APK and checksums.

For updates through Flatpak, add the desired channel. Both can coexist. Enable Flathub for the GNOME runtime. These remotes rely on HTTPS and the ALS registry without additional GPG verification.

**Stable**

```sh
flatpak remote-add --user --if-not-exists --no-use-for-deps --no-gpg-verify kitsune-stable \
  'oci+https://altlinux.space/api/packages/armatik/container#stable'
flatpak install --user kitsune-stable net.armatik.Kitsune
flatpak update --user net.armatik.Kitsune
```

**Devel**

```sh
flatpak remote-add --user --if-not-exists --no-use-for-deps --no-gpg-verify kitsune-devel \
  'oci+https://altlinux.space/api/packages/armatik/container#devel'
flatpak install --user kitsune-devel net.armatik.Kitsune.Devel
flatpak update --user net.armatik.Kitsune.Devel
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
- libsecret 0.19.0 or later with development files (Linux)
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

Both profiles register 72 native tests, including 67 that run without X11 and five X11 tests. Desktop, AppStream and GSettings validation depend on the tools available at configure time. Four rollback suites use frozen fixtures and pytest with `--noconftest`. Python test helpers are excluded from the installation.

```bash
tests/run-suite.sh headless -C _build
tests/run-suite.sh rollback -C _build
tests/run-suite.sh x11 -C _build
```

The suite runner limits which environment variables Meson can record in its logs. GTK tests use an isolated Mutter compositor. X11 tests use a private Xvfb display or Xwayland inside Mutter. Network tests use local servers and temporary profiles. Account tests run with a private D-Bus session and a mock Secret Service. Run the rollback suite on the host if the container lacks pytest dependencies. See [sync scenarios and API limits](tests/vala/NET.md).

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

Kitsune is powered by content from the [AniLiberty](https://aniliberty.top) team — a non-commercial project dedicated to translating and dubbing anime.

- [Website](https://aniliberty.top)
- [Telegram](https://t.me/aniliberty_tv)
- [VK](https://vk.com/aniliberty)
- [Support AniLiberty](https://aniliberty.top/support)
- [API documentation](https://aniliberty.top/api/docs/v1)

## License

Kitsune is licensed under [GPL-3.0-or-later](LICENSE).

---

> AI tools were used during the development of this project.
