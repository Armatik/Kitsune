# Packages on ALT Linux Space

[Forgejo workflow](../../.forgejo/workflows/packages.yml)

| Event | Flatpak and Android arm64 | ALT Sisyphus x86_64 |
| --- | --- | --- |
| Push to main | Replace the nightly prerelease with both Devel builds and SHA256SUMS | Publish kitsune-devel to the ALT registry |
| Push a tag matching the Meson version (e.g. 2.0.0) | Create a stable release with both packages and SHA256SUMS | Skip |
| Other branches, pull requests, manual runs | Build artifacts only, APK unsigned | RPM and SRPM artifacts on non-tag refs |

Builds use `als-huge`. The signing and publication job uses
[`als-tiny`](https://docs.altlinux.space/ci-cd/runners) with a five-minute limit.
Forgejo artifact actions v3 transfer the files between jobs.
Different commits can build in parallel when runners are available.
[Concurrency groups](https://forgejo.org/docs/latest/user/actions/reference/#concurrencygroup)
queue repeated runs for the same ref and commit. Main builds check the remote branch tip before
signing, publishing packages and replacing nightly. These checks do not
lock the branch during uploads. The ALT job publishes independently.
Stable tags have no `v` prefix. Minor and patch must each be below 100 for
the Android version code. Devel uses the workflow run number.

## Runner images

Each job pins a Linux x86_64 image from [armatik/images](https://altlinux.space/armatik/images).
The application workflow does not update the operating system packages.

| Image | Build environment |
| --- | --- |
| runner-flatpak | ALT Sisyphus with GNOME SDK and Platform 51 |
| runner-rpm | ALT Sisyphus with the build requirements from the spec |
| runner-android | Debian 13 with Vala, Meson and JDK 21 |
| runner-publish | Debian 13 with signing and registry tools |

When dependencies change, update the corresponding Dockerfile in
`armatik/images`. Rebuild there and run the following command
from the Kitsune root with the new package tag and runner name.

```sh
bash build-aux/ci/pin-runner.sh flatpak git-fa1862ce25d0-148893
```

The script uses Skopeo and jq to verify the registry digest and platform.
It updates the workflow and, for Android, the local Dockerfile.
Update both Flatpak manifests for any GNOME runtime change. Test the new pins on a branch
before merging. Preserve old image digests for previous releases.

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
| REGISTRY_TOKEN | Existing [profile secret](https://altlinux.space/user/settings/actions/secrets) with `write:package` |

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

## Downloads and Flatpak updates

The [publisher](publish-packages.sh) uses the same package token for ALT,
[Generic](https://forgejo.org/docs/latest/user/packages/generic/) and
[Container](https://forgejo.org/docs/latest/user/packages/container/) uploads.
It links each package to the repository. Open **Packages** and select the
Generic entry to download the APK, Flatpak or SHA256SUMS.

| Git ref | Generic package | Version | OCI tag |
| --- | --- | --- | --- |
| main | kitsune-devel | VERSION-devel.RUN_NUMBER | devel |
| Release tag | kitsune-stable | VERSION | stable |

Generic versions remain available. On a repeated upload the publisher
compares existing files byte for byte and rejects a different build with
the same version. The stable OCI channel tracks the highest numeric tag.
As in [Matras](https://altlinux.space/toxblh/matras/src/branch/master/README.md),
the Flatpak client reads the ALS-specific OCI index. The job checks the
Flatpak ref and digest there after upload. The stock Forgejo container
registry lacks this index. The client can cache it for about 30 minutes.
See [installation commands](../../README.md#flatpak-and-android-on-als).
