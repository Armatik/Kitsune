# Network and account checks

## Running the local suite

Use a normal debug build. Meson records inherited environment variables in
its logs. The [suite runner](../run-suite.sh) passes only variables needed for
the tests. The GTK runner starts a private Mutter compositor.
The X11 runner uses Xvfb or Xwayland under the private compositor. No test
needs an AniLiberty account. The HTTP fixtures run on loopback and create
temporary data directories. [Private GUI buses](../gui-session.conf) skip
desktop service activation so a test cannot start a second document portal
over the user's Flatpak mount. The account smoke test starts its own Secret
Service explicitly.

```sh
meson setup _build
meson compile -C _build
tests/run-suite.sh headless -C _build
tests/run-suite.sh rollback -C _build
tests/run-suite.sh x11 -C _build
```

Set `-Dprofile=development` in a separate build directory to exercise
`net.armatik.Kitsune.Devel`. The development profile adds a diagnostics
button to the profile page. Its counters cover HTTP activity, shared GETs,
cache hits and request and JSON timings. They exclude response bodies,
queries and account identifiers.

When building in the development container, run the rollback suite on the
host if pytest dependencies are missing in the container. Run the headless
suite first so Meson generates the test schemas. A host-side rollback run
can then use `--no-rebuild`. The X11 runner can wrap `podman exec` by
forwarding `DISPLAY`, `XAUTHORITY`, `GDK_BACKEND` and `GSK_RENDERER`.

### Isolated Secret Service checks on Linux

The default suite skips the live Secret Service round trip. To exercise
both the native and older Python clients, install GNOME Keyring and the
Python `keyring` package on the test host. Use a compiled Linux build.

```sh
tests/run-suite.sh secrets -C _build --repeat 5
```

This optional suite runs Meson with `--no-rebuild`. It starts a private
D-Bus session and a new GNOME Keyring daemon under a temporary home. It
checks that the daemon owns `org.freedesktop.secrets` before using synthetic
credentials. If it cannot confirm the owner, it stops. It never uses the
desktop login for the compatibility check. A separate process tests the
libsecret file backend with a temporary keyring and no session bus. The
two Meson logs are `isolated-secrets` and `isolated-secret-file`.

On the desktop, a Python keyring entry can lack the schema metadata that
libsecret writes. Kitsune updates an existing item in the default collection
in place. If several matching items exist, automatic sign-in stops until
the user signs in again. A successful store operation saves the replacement
before removing duplicate items. Other applications and collections are
left alone. The file backend continues to use the libsecret password API.

### Focused regressions

| Meson test | What to check |
| --- | --- |
| `vala_api_transport` | Foreground capacity, shared GET cancellation, account changes, HTTP limits, 429 and truncated responses |
| `vala_api_client` | History, timecode and rating formats, refusal of offline writes, GET-only account diagnostics |
| `vala_session`, `vala_window` | Missing or delayed secrets, profile validation, first import, stale dialogs, local logout and automatic recovery |
| `vala_pending_queue`, `vala_pending_queue_store` | Ordering, coalescing, in-flight successors, unknown versions and failed saves |
| `vala_sync_engine` | Two independent clients, dropped acknowledgements, resets, interrupted history pages and conflicting progress |
| `vala_rating_sync`, `vala_rating_history_store` | Background request bound, cancellation, stale reads and recovery of pending changes |
| `vala_library`, `vala_profile_view` | 20,000 indexed episodes, 10,000 imported positions, UI responsiveness and ownership of private avatars |
| `vala_catalog_view`, `vala_search_dialog`, `vala_image_loader` | Cache-first display, query replacement, bounded downloads and cache clearing |

The sync tests share the fixture in [test_sync_engine.vala](sync/test_sync_engine.vala).
See [network scenarios](sync/net-sync-cases.vala), [reconciliation](sync/reconciliation-edge-cases.vala),
[recovery](sync/recovery-cases.vala), [collection changes](sync/membership-cases.vala),
[automatic transitions](sync/auto-collection-cases.vala), [history](sync/history-edge-cases.vala)
and [rating checkpoints](sync/rating-checkpoint-cases.vala).
To run one case after building the suite, pass its GLib test path directly.

```sh
GSETTINGS_SCHEMA_DIR="$PWD/_build/tests/vala" GSETTINGS_BACKEND=memory LC_ALL=C \
  _build/tests/vala/sync/vala-sync-engine-tests -p /net/sync/two-clients
```

## Invariants

* Soup uses asynchronous I/O. Six HTTP requests may run at once, with up to
  four background requests. Background GETs start with a burst of four and
  refill every 75 ms. A server 429 slows the refill to 500–2000 ms with
  gradual recovery. Interactive requests take priority over waiting reads.
  Matching GETs share a request within an identity,
  token generation and mutation revision. Cancelling one subscriber leaves the
  others attached. Images have four separate slots. Large JSON documents,
  episode indexes and image decoding use GTask. GTK stays on the main thread.
* Recovery requires a complete response. A partial HTTP 206 or a deferred
  HTTP 202 cannot replace a snapshot or acknowledge a queued write. An
  empty GET cannot restore account writes.
* While disconnected, existing account operations stay queued. New account
  mutations and automatic progress updates pause. Guest data, custom tags,
  preferences and local logout remain available. A failed image download
  does not change API availability.
* The first sign-in with guest data requires an import choice. Deferring it
  survives a restart. Manual sync reopens the choice. A full pass runs on the
  first import, during reset, and after 24 hours since the last full pass.
  A manual refresh reads the current memberships, bulk progress and history
  head. With matching totals, page count and dated anchor it reuses recent
  history without moving the daily deadline. Otherwise it reads the tail.
  Five-minute passes read up to three recent history pages. Full history
  uses pages of 50 and checkpoints every ten pages and on interruption.
* Synchronization GETs wait for the shared Retry-After deadline outside
  the scheduler and retry the affected read up to three times. Cancellation,
  session changes and shutdown invalidate the wait. Mutations keep their
  existing durable queue and acknowledgement rules.
* `pending_ops.json` retains its version 1 format. The queue records the user's
  action before the library changes. After an uncertain response or restart,
  a read checks the latest intent before dispatch. A receipt reaches disk
  before the matching queue entry is removed. Logout with a known owner
  preserves other users' queue entries.
* `sync_snapshot.json` stores the current owner's confirmed remote state,
  operation receipts, conflicts and history cursor. A receipt refers to
  the operation ID and, for coalesced progress, its edit revision. A
  membership change records
  which local values may need repair if saving tags fails. An unknown file
  version blocks dispatch. A reset validates the incoming snapshots first and
  backs up local files for recovery from write errors. A multi-file reset
  cannot guarantee atomic recovery from power loss.
* For each resource compare the confirmed value, current local value and
  incoming value. A single-sided edit propagates to the other side. Equal
  values acknowledge the edit. Explicit queued choices take precedence over
  stale local copies. If a release has moved to another status, removing its
  old status must preserve the new one. A shared GET checks pending removals
  and automatic transitions against their expected source status. Newer
  collection receipts update those checks. A queued move followed by a
  removal retains its original source and any moves sent without a reliable
  acknowledgement. A stale UI suggestion cannot replace an intervening choice.
  A manual return to Watching or Postponed restarts the idle interval.
  Automatic postponement after 30 days keeps the original 180-day deadline.
  A contradictory collection snapshot pauses collection
  writes until a consistent snapshot has been reconciled. Favorite and progress
  operations can still be dispatched independently after recovery.
* A list returned by a successful membership mutation must reflect the
  requested change. A mismatch retains the operation for reconciliation.
  Empty 201 and 204 acknowledgements remain supported. There is no conditional
  DELETE in the API. A concurrent change can still land between the last read
  and the server processing the deletion.
* Two ordinary forward playback updates keep the furthest known position,
  with completion taking precedence. One bulk timecode read checks the ready
  advances across batches. The result is applied only to the relevant episodes.
  The player ignores an automatic save behind a position just received from
  another device. Rewinds, resets and rewatches have separate semantics.
  A local edit revision distinguishes a replacement from the old operation
  if queue cleanup failed. It stays off the wire. A missing row in a partial
  response cannot establish deletion. Without a server revision, a value that
  changes and changes back between reads is indistinguishable from an unchanged
  value. Concurrent writes after the last GET can still race.
* `rating_history.json` separates unknown, unrated, rated, pending and
  conflicting states. Two background reads may run concurrently. The editor
  lists only locally confirmed ratings. Public catalog and search page caches
  are anonymous, bounded to 64 and 32 entries respectively, and revalidated
  after display. Fallback age limits are 24 hours and one hour. Private avatars
  bypass the poster cache.

## Checking conflicts

| Scenario | Expected result | GLib test |
| --- | --- | --- |
| The site moves a title from Abandoned to Watched | Only Watched remains, with favorites and local tags preserved | `/net/membership/site-move` |
| Any one-sided website change among the five statuses and absence | The app follows the website, with no writes on the next sync | `/net/membership/site-matrix` |
| Two clients change the same title before reconciliation | Record the conflict and preserve a queued manual choice. Retire a removal targeting the previous status | `/net/membership/two-choices` |
| The first guest import encounters two different statuses | Merge takes the website status and uploads local-only entries | `/net/membership/first-merge` |
| The site changes a status while the app schedules a heuristic | Drop the stale automatic operation | `/net/auto-collection/remote-status` |
| A title returns to Watching after a long break | Respect the new selection across restarts | `/net/auto-collection/idle-after-sync` |
| Two clients start at 10 seconds and save 70 then 40 before the next timer | Both clients read back 70 and the second POST is skipped | `/net/reconciliation/concurrent-online` |
| Saving the reconciled queue fails | Discard the old save on recovery and preserve a later deliberate rewind | `/net/reconciliation/applied-progress-edit` |
| The app exits after a successful POST and before clearing the queue | Recover the receipt, then accept the next change on the website | `/net/recovery/receipt-then-edit` |
| The first collection check cancels a stale deletion, then local storage fails | Repair the confirmed status even when the next GET fails | `/net/recovery/no-baseline-receipt` |
| A session changes while a request is being dispatched | Cancel the request before reading the new credentials | `/api/session-changed-at-dispatch` |
| A player receives a pause or end event after logout | Leave the next account and guest data untouched | `/player-view/late-account-progress` |
| Another device completes an episode while its player stays open | Pause or close preserves completion. Opening the episode again permits a rewatch | `/player-view/concurrent-progress` |

## Published examples and test coverage

The [SDK's account observations](https://anipy.ru/ru/docs/py-aniliberty/api-notes/)
from 16 October 2026 include published HTTP recordings. The local tests
use synthetic identifiers and values, with no external network dependency.

* [History and timecodes](https://github.com/LLIJIYAPNIK/py-aniliberty/blob/21008bcdc38204e82c103bddd95a73dec29780f2/tests/cassettes/test_views/test_timecodes_lifecycle.yaml)
  contain two pages with matching timestamps, episode and release objects
  and a separate list of three-field timecodes. See
  `/net/history/account-shape`. A newer timecode takes precedence over delayed history.
* [Ratings](https://github.com/LLIJIYAPNIK/py-aniliberty/blob/21008bcdc38204e82c103bddd95a73dec29780f2/tests/cassettes/test_ratings/test_rating_lifecycle.yaml)
  show a personal score on the rating endpoint and an aggregate on the
  release after the score is set. The nested history sample also has the
  aggregate. See `/api-client/account-contract-fields`.
* [Collections](https://github.com/LLIJIYAPNIK/py-aniliberty/blob/21008bcdc38204e82c103bddd95a73dec29780f2/tests/cassettes/test_collections/test_collections_lifecycle.yaml)
  show a move from PLANNED to WATCHED and a subsequent GET returning a
  single status. See `/net/membership/round-trip` and `/net/membership/newer-receipt`.

The history example predates the UTC period and completion filters and
`meta.counts`. It cannot establish current ordering or filter behavior.
The loopback tests cover UTC boundaries, empty results and malformed
replies. For current service behavior the optional checker compares all
six filtered totals against the corresponding counts, including zeros.
It separately reports whether each filter yielded rows to inspect.

## Optional read-only service check

The [AniLiberty API reference](https://anilibria.top/api/docs/v1) and its
[OpenAPI schema](https://anilibria.top/storage/api/docs/v1?aniliberty-api-v1-docs.json)
describe paginated history, bulk timecodes and a single-release rating.
The client accepts timecodes with or without a timestamp. The service can
skip rapid forward saves within ten seconds. Tests cover confirmation after
that interval. The documented wire limit is 1,000 entries. The dispatcher
sends at most 50 at a time.

With the account owner's permission, Linux developers can check the live
schema using a previously saved session for the selected build profile.
This opt-in program is excluded from installation, the default build and
`meson test`. Run it in the desktop session where the login was saved.

```sh
meson compile -C _build kitsune-inspect-account
(ulimit -c 0 && _build/tests/vala/api/kitsune-inspect-account --read-only)
```

Append `--history-only` after `--read-only` to check just the profile and
history. This narrower mode issues at most nine GETs and skips the personal
rating endpoint, bulk timecodes and collection IDs.

A login saved by the development Flatpak can be scoped to its sandbox.
Build the checker with `-Dprofile=development` in `_build-devel`, then
expose only a temporary directory containing the executable. This runs
the checker in place of the application and leaves the installation alone.

```sh
meson compile -C _build-devel kitsune-inspect-account
(
  set -eu
  ulimit -c 0
  d=$(mktemp -d "$PWD/_build-devel/devel-contract.XXXXXX")
  trap 'rm -f "$d/inspect" && rmdir "$d"' EXIT
  install -m 755 _build-devel/tests/vala/api/kitsune-inspect-account "$d/inspect"
  flatpak run --no-documents-portal --filesystem="$d:ro" --command="$d/inspect" \
    net.armatik.Kitsune.Devel --read-only --history-only
)
```

The program uses Kitsune's Secret Service backend and the fixed HTTPS API
origin. It takes no token argument. A GET for the profile verifies the saved
session before any library access. If that check fails, the program stops
and leaves the stored login alone. It uses GETs for up to two history
pages, the four UTC periods, both completion filters, one personal rating
when a release is present, the bulk timecode list and collection IDs.
It never starts application sync, saves API results, or changes the session.
It prints fixed boolean observations and, on failure, the stage and last HTTP
status. Exit 77 means there was no usable saved login or Secret Service.
Never paste a token, a raw account response or a keyring dump into a report.

The checker distinguishes a decoded response from a nonempty sample.
It validates account ownership where present, both history pages, date
bounds and the shapes of the timecode rows. Equal dates are inconclusive
for sorting. A sample can show which fields were present, observed ordering
and whether a release occurred under multiple statuses. A zero total can
confirm that a filter agrees with the counters. It cannot validate the dates
of rows for that period. A single snapshot with unique statuses cannot
prove that the server enforces exclusivity on writes. The client rejects
contradictory status snapshots before applying removals or resetting data.
