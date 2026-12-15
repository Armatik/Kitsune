# Navbar pushed-tag refresh/retry fixture fix

## Root cause

`NavigationEndpoints` counted every HTTP request in one global `queries` array. The pushed-tag test took its baseline as soon as `TagReleasesView` existed, before either the tag page's initial release fetch or unrelated asynchronous release-page traffic was guaranteed to have arrived. The new comments request could therefore arrive after the baseline and make the exact global-count assertion impossible.

The fixture also returned `[]` for comments. That decode failure created a comments `Retry` button which could be selected instead of the window banner's retry action.

## Fix

Changed only `tests/vala/test_navbar.vala`:

- added a dedicated counter incremented only for `GET /anime/releases/1`;
- waited for the initial tag-release request before taking the baseline;
- retained exact equality assertions requiring one additional request for Refresh and one for Retry;
- returned a valid empty comments page to keep comments error UI and unrelated traffic out of the tag-navigation test.

No production code or other test files were changed.

## RED evidence

Before the fix:

```text
tests/run-headless.sh meson test --no-rebuild -C _build-community --print-errorlogs vala_navbar
not ok /navbar/pushed-tag-refresh-retry - ERROR:../tests/vala/test_navbar.vala:797:test_pushed_tag_refresh_and_retry_stay_on_page: assertion failed: (spin_until (() => endpoints.queries.length == initial_requests + 1))
Summary of Failures:
1/1 kitsune:vala_navbar FAIL
```

An intermediate run with path-specific Refresh accounting also confirmed the comments Retry-button collision at the Retry assertion. Giving the fixture a valid comments response removed that collision.

## GREEN evidence

Built in the `vala-dev` container (using `/usr/bin/gcc` because the container's default `~/.local/bin/cc` wrapper left a stale binary):

```text
distrobox enter vala-dev -- env PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin CC=/usr/bin/gcc meson compile -C _build-community vala-navbar-tests
[3/3] Linking target tests/vala/vala-navbar-tests
```

Required headless test:

```text
tests/run-headless.sh meson test --no-rebuild -C _build-community --print-errorlogs vala_navbar
1/1 kitsune:vala_navbar OK               2.58s
Ok:                1
Fail:              0
```
