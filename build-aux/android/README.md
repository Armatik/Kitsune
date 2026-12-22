# Kitsune for Android

This experimental build targets arm64-v8a, Android 12 (API 31) or newer. It builds the same Vala application, GTK templates and Soup client as the desktop version. The launcher package is `net.armatik.kitsune`.

Run from the repository root on Linux x86-64 with Docker. The build downloads SDK 36, Build Tools 36.0.0 and NDK r27c from Google. Check the [Android SDK licence](https://developer.android.com/studio/terms) before using these tools.

```sh
mkdir -p _build-net/android
docker build -t kitsune-android:local -f build-aux/android/Dockerfile build-aux/android
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$PWD:/source:ro" -v "$PWD/_build-net/android:/work" kitsune-android:local
```

The APK is at `_build-net/android/project/.pixiewood/package/Kitsune-2.0.0-arm64-v8a.apk`. Install it on a test phone with `adb install -r` or open it in the Android file manager. The script runs apksigner and zipalign verification. Keep the generated `_build-net/android/debug.keystore` for updates on test devices. This is a local debug identity with the standard Android debug password. Never use it to publish a release.

The working directory caches the toolchain, native dependencies, generated resources and a copy of the project. Use a fresh directory after removing source files or changing dependency versions. Preserve the test key separately when doing this.

## Porting notes

* [Matras](https://altlinux.space/toxblh/matras/src/commit/b0a9f441c8ebd1e69f016ca1d089c08daed4827d/build-aux/android) and [Cassette for Android](https://altlinux.space/toxblh/Cassette/src/branch/adaptive-droid/build-aux/android) provided the Pixiewood build pattern.
* The build retrieves [Pavel Subach’s Cassette Android files](https://altlinux.space/powertux/Cassette/src/commit/32dc13aa9fdd4ae882aa53671da6e227803a13b3/build-aux/android) for VAPIs, Meson wraps, GTK frame clock and system key patches, and the LGPL gettext implementation. The APK uses OpenSSL 3.5.10, Android system roots and a separate WebP decoder.
* The account token lives in memory until Android ends the process. Sign in again to continue syncing. GTK assets and persistent library data have separate directories so replacing assets leaves the library intact.
* The APK is for local evaluation. Review third-party distribution obligations, release signing, persistent credentials and device-specific playback before publishing.

## Video playback

Android uses the same GTK PlayerView as Linux. The AndroidPlayer backend sends commands to Media3 ExoPlayer on the Android UI thread. Its SurfaceView sits below the transparent GTK player page. No frame copies through JNI are needed. Position, buffering and playback events return to the GTK thread through GlibContext. Each stream has a distinct session identifier. Switching quality can replace the source at the current position while keeping playback paused.

The packager verifies the AndroidX and Guava downloads against media3.lock. When upgrading Media3, review the dependency graph and resources, update the lock and test the packaged APK on hardware. The packaging script handles ExoPlayer resources explicitly.

For a phone smoke test use a guest library. Check HLS playback, seek while paused, change quality, open the speed menu, skip an intro, and let one episode end. Enable the rotation button in preferences, rotate the player, switch episodes, then go back. Verify the original orientation and saved positions. Check Home and resume in both playing and paused states.
