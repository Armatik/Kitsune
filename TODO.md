# TODO

## Adaptive home page

- [x] Keep Catalog accessible and respect saved desktop and mobile tab preferences.
- [x] Rank each day from `/anime/schedule/now` locally. Use Favorites first,
  then Watching, Watched, On hold, Dropped, Planned and uncategorized.
  Use the highest matching group once per release. Within each group sort by
  personal score descending (unrated last), then localized title and release ID.
  Preview the first three and open the same ordered list for the entire day.
  Keep the list stable while scrolling and refresh it when the library changes.
- [x] Show the most recently interrupted episode first. Otherwise offer a newly
  published episode if the viewer was caught up, then the next unwatched episode
  of a started title. Never skip a gap or auto-resume dropped titles. Use cached
  local progress before network responses and keep the hero height stable.
- [x] Without a playback candidate, offer a suitable title from
  `/media/promotions` using its release ID. Respect content filters, skip ads
  and keep external links separate. Fall back to the illustrated catalog slide.
- [x] Add new episodes, team videos from `/media/videos` under “Видео от команды
  AniLiberty” and `/anime/releases/recommended` with an optional release ID.

- [ ] Consider showing team notices dismissible by ID and channel links near videos.

## Kitsune website

- [ ] Once the Kitsune site is live, set the About dialog website and support URL to its homepage and support page. Keep the community chat available in Details.

## AniLiberty team

- [ ] When AniLiberty publishes its team roster on `aniliberty.top`, update the
  “More about the team” link in the About dialog and its test to replace
  the [archived team page](https://anilibria.tv/pages/team.php).

## Android phone

- [ ] Review the [phone test results and proposals](build-aux/android/phone-review.md) before changing shared styles or player controls.

## Android TV build option

- [ ] Add a dedicated Android TV build option independent of the CPU ABI.
  Keep the phone build as the default and share the application core.
- [ ] Review each feature for TV. Decide which features to omit, simplify
  or adapt for a remote control. Keep the phone feature set unchanged.
- [ ] Support D-pad navigation, OK, Back and playback controls. Make focus
  visible and restore it when returning to a list or leaving the player.
- [ ] Test on the Android TV projector using only the remote. Launch from
  the TV home screen, choose a title and episode, play, seek and return
  to the same selection.

## Migration: Gtk.FlowBox → Gtk.GridView

Move grid-based release / genre / franchise / tag views from
`Gtk.FlowBox` (eager rendering of every child) to `Gtk.GridView`
(virtualised, backed by `Gio.ListModel`).

### Affected files

- `src/kitsune/ui/widgets/release_card.{py,blp}`
- `src/kitsune/ui/widgets/genre_card.{py,blp}`
- `src/kitsune/ui/widgets/franchise_card.{py,blp}`
- `src/kitsune/ui/widgets/tag_card.{py,blp}`
- `src/kitsune/ui/widgets/content_grid.{py,blp}`
- `src/kitsune/ui/catalog_view.py`
- `src/kitsune/ui/genres_view.py`, `franchises_view.py`, `tags_view.py`
- `src/kitsune/ui/{genre,franchise,tag}_releases_view.py`
- `src/kitsune/window.py` — `_refresh_visible_cards` walks flowbox
  children directly; switch to model-item update + factory rebind.
- Widget tests: rewrite or recreate.

### Why we deferred

Current scale is small (catalog page is 12–30 items, sub-views tens
not thousands). FlowBox memory footprint is acceptable; pull-refresh,
adult-blur and tag-badge refresh are already wired to it. Benefit is
marginal for today's users; cost is significant (~1.5–2 weeks).

### When to revisit

- If user-facing lists routinely exceed 500 items (watch history,
  large collections).
- If GNOME shifts FlowBox to deprecated status.
- If we hit a UX problem that virtualisation specifically solves
  (scroll jank on slower hardware, memory pressure on phones).

### Migration sketch

1. Define a per-card `Gtk.SignalListItemFactory`: setup-bind-unbind-teardown.
2. Replace `flowbox.append_child(Card(item))` with `liststore.append(item)`.
3. Translate `min/max-children-per-line` → GridView `min/max-columns`.
4. Rebuild CSS — `flowbox > flowboxchild` selectors become `gridview > child`.
5. Move `Adw.Clamp` to wrap GridView's own ScrolledWindow output,
   verify adaptive layout.
6. Re-wire `edge-overshot` (pull-refresh) and `EventControllerScroll`
   (source-device filter) on the right inner ScrolledWindow.
7. Replace per-card `refresh_tag_badges()` / `refresh_adult_blur()` with
   model-item-update + factory rebind.
8. Migrate widget tests one by one.

## Vala preview: first-run storage banner and wide auto-pagination

Pristine profiles can miss `data/kitsune-devel` / `cache/kitsune-devel/releases`
until the first atomic write. The current missing-directory path is classified as
an IO error and reveals the storage banner; the banner shrinks the catalog
viewport enough that wide auto-pagination may stall until the user scrolls
(one-shot near-end recheck sees the settled two-row height).

Revisit during the Vala UI parity phase:

- create the preview storage directories on first run, or classify a genuinely
  missing store as MISSING rather than IO_ERROR;
- re-arm the catalog near-end check when the storage banner reveals/unrevers;
- add a regression smoke with a pristine HOME and no pre-created storage dirs.

Harness note: `vala_slice_smoke` intentionally pre-creates healthy storage dirs
(like `vala_library_smoke`) so it tests the catalog slice deterministically.

## Vala Phase 4 non-blocking follow-ups

Reviewed and accepted with Phase 4; schedule before/with later phases:

- Clarify plan text or add library storage gates to `SyncEngine.can_dispatch`
  (local writes are already gated in `Library`; server-apply gates pulls).
- Production queue-recovery UI path: after `PendingQueueStore.recover_empty()`
  the composition root must recreate `PendingQueue`/sync wiring (the rollback
  driver already proves this).
- Test hygiene: bounded `wait_until` deadlines, shared native test-utils mirror,
  remove vacuous `queue_size >= 0` wait, trailing newlines.
- Maintainability: split `sync-engine.vala` drain vs merge and `window.vala`
  auth wiring when Phase 5/6 touches them; replace `TagCard.synced` static flag
  with a `TagsView.set_synced()` seam; document single-writer invariant.
- Parity/polish: numeric-string timestamps, object-form malformed timecode
  consistency, `update_profile(null)` stale sync label, 381–450sp auth
  breakpoint parity, `owned_operations`/caller-cancellable cleanup on completion.
