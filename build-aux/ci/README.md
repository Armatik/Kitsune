# Packages on ALT Linux Space

[Forgejo workflow](../../.forgejo/workflows/packages.yml)

| Event | Flatpak and Android arm64 | ALT Sisyphus x86_64 |
| --- | --- | --- |
| Push to main | Replace the nightly prerelease with both Devel builds and SHA256SUMS | Publish kitsune-devel to the ALT registry |
| Push a tag matching the Meson version (e.g. 2.0.0) | Create a stable release with both packages and SHA256SUMS | Skip |
| Other branches, pull requests, manual runs | Build artifacts only, APK unsigned | RPM and SRPM artifacts on non-tag refs |

The jobs use the [ALS runner](https://docs.altlinux.space/ci-cd/runners)
and Forgejo-compatible artifact actions v3. A stale main build stops before
publication. The ALT job is independent of the two release assets.
Stable tags have no `v` prefix. Minor and patch must each be below 100 for
the Android version code. Devel uses the workflow run number.

## Repository setup

Configure [Actions secrets](https://altlinux.space/armatik/Kitsune/settings/actions/secrets)
before the first push. Protect main, release tags and access to workflow
changes. Use a separate single-key PKCS#12 store per Android profile with
the same password for the key and store. Back up the keys securely for
future updates. Encode each store as single-line Base64 in its secret.

| Secret | Value |
| --- | --- |
| ANDROID_DEVEL_KEYSTORE_BASE64 | Devel signing store |
| ANDROID_DEVEL_KEYSTORE_PASSWORD | Devel store password |
| ANDROID_RELEASE_KEYSTORE_BASE64 | Stable signing store |
| ANDROID_RELEASE_KEYSTORE_PASSWORD | Stable store password |
| ALT_PACKAGE_TOKEN | Token of the package owner with `write:package` |

Only the signing step for the selected channel receives its key. A missing
key stops publication of the pair. Release creation uses the
[automatic repository token](https://forgejo.org/docs/latest/user/actions/basic-concepts/#automatic-token).
The release job never uses a debug key.

## ALT package

The [ALT build](../alt/build.sh) runs rpmbuild as a build user in a disposable
Sisyphus container. The source archive comes from Git HEAD. The spec runs
the application profile test and verifies the installed version.
The binary RPM goes to the [ALT registry](https://forgejo.org/docs/latest/user/packages/alt/)
under the group `kitsune-devel`. The source RPM stays in the CI artifacts.
See also [ALS packaging](https://docs.altlinux.space/alt-repo/rpm-build-ci).

After the first successful upload, run as root on ALT Sisyphus x86_64.

```sh
apt-repo add rpm https://altlinux.space/api/packages/armatik/alt/group/kitsune-devel.repo x86_64 classic
apt-get update
apt-get install kitsune-devel
```

The RPM conflicts with the native `kitsune` package because both own
`/usr/bin/kitsune`, translations and action icons. It can coexist with
the stable Flatpak. Check the proposed package changes before installing.
