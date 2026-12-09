# Milestone 2 code and architecture review

Reviewer: Claude. Scope: Codex's Milestone 2 implementation of SpektraLab LR Bridge: the 14 modified upstream files (`git diff` in `SpektraLab/`), the six files in `Sources/Mac/LightroomBridge/`, `scripts/build_bridge.sh`, `scripts/test_bridge.py` and `scripts/bridge_tiff_check.swift`, checked against `docs/milestone1-claude-review.md` (D1–D5, U1–U6), `docs/milestone2-verification.md` and `docs/session-protocol.md`. Source paths are relative to `SpektraLab/app/SpektraLab/Sources/`. No source file was modified.

## Verdict

**CHANGES REQUESTED: 0 P0, 7 P1, 16 P2.**

The core is sound and Milestone 3 (the Lua plug-in) can start now:

- process and storage isolation
- the exclusive lock
- immutable recipe revisions and schema refusal
- dimension-guarded atomic overwrite with XMP carry-over
- strict full-resolution export

The P1 items are gaps in UI gating, one baked-in pixel bug (the Date Back day), main-thread publication, and two result-semantics problems. All should be fixed in M2 polish before the M3 acceptance run.

### What I verified independently

- **Upstream stays intact.** Every new parameter defaults to the previous behaviour: `tiffCompression: 5`, `captureTime: nil`, `strictOriginal: false`, `edits: [:]`, `queueDevelop: true` and `renderingEngine: .automatic`. All bridge references in upstream files sit behind `#if SPK_LR_BRIDGE`. `gen_project.py` excludes `LightroomBridge/` from the default project and has no stale `APP` references.
- **Release ships no test hooks.** `LightroomSmoke.swift` is `#if DEBUG && SPK_LR_BRIDGE`, and the RAW-fixture bypass (`LightroomSessionController.swift:91-95`) is `#if DEBUG`. `strings` on the Release executable finds no `--lr-smoke-preview`, `--lr-smoke-exposure` or `performClose:`; the Debug build has all three.
- **Quit leaves a clean result.** I launched the Debug app in an isolated home and sent it a Quit Apple Event (the path ⌘Q takes). It wrote `{"outputs":[],"status":"cancelled"}`, exited 0, removed its scratch directory and left the lock file empty. The Quit path therefore needs no new handler.
- **Lock.** `active.lock` uses `O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW` with mode 0600, and a non-blocking `flock`. The record is written under the lock with `ftruncate`, `write` and `fsync`. The inode is never unlinked, and on `finish` it is truncated before `close` (`lock = nil` runs `deinit` before `exit`). A crash releases the kernel lock. I found no race: the stale-PID probe is informational only, and `flock` decides.
- **Newer-schema recipes cannot be saved over.** Revisions are published with `renamex_np(..., RENAME_EXCL)`. A newer `bridgeSchema` or `frameEdit.schemaVersion` becomes a `problems` entry, and from then on the item is:
  - excluded from Sync (`LightroomSessionController.swift:124`)
  - excluded from Copy and Paste shortcuts (`LightroomSessionView.swift:92`)
  - not shown in the Develop pane (`:53-63`)
  - refused at Save (`LightroomSessionController.swift:144`), so its TIFF is never overwritten

  The checks run on the generic dictionary before `FrameEdit` is decoded (`LightroomRecipeStore.swift:21-28`).
- **Preview and capped plans are blocked twice:** at Save preflight (`LightroomSessionController.swift:151-154`) and inside the batch before rendering (`Services/ExportService.swift`, `strictOriginal` hunk).
- **Sync to All defaults match U4 exactly.** The default set is every offered group except `filmExposure`, `light`, `hdr`, `watermark`, `repair` and `lensCorrection`; "Include exposure" adds `filmExposure` and `light` (`LightroomSessionController.swift:121-122` against `Model/SettingsClipboard.swift:101-102`). Changes commit through `OpenFrameSession.recording`/`change`, which lands in `commit` and `library.update` (`Services/OpenFrameSession.swift:1112`).
- **Strip switching:** `DevelopPane` follows `frameID` changes (`Features/Develop/DevelopPane.swift:114`).

## P0: Blockers

None.

## P1: Fix in M2 polish

### P1-1. The Settings cover is reachable, which exposes `CatalogSourcesStore` and spklib-host (breaks D1)

**Path:**

1. Develop › Lens Correction shows "Install Lens Profiles in Settings…" whenever the lens database is empty, which is always true for a fresh bridge bundle ID (`Features/Develop/LensCorrectionPart.swift:420-421`).
2. That item calls `router.show(.settings)` (`:203-207`). `.settings` is a cover (`App/AppRouter.swift:85`), and the bridge only intercepts `.printCrop` (`:161-163`).
3. Settings › Sources uses `MacLibraryUI.store(model)`, which is the lazy `CatalogSourcesStore` (`App/AppServices.swift:49`, `Mac/LibraryUI/MacLibraryUIState.swift:15`).
4. From there, "New Catalog…" and "Open Catalog or Folder…" call `store.open(url)` (`Mac/Settings/MacSettingsSources.swift:90, 125-128`), which drives the catalog host.
5. Settings › Develop also toggles EDR/HDR defaults, RAW decoder and `cropRemapsFrame` in the middle of a session (`Mac/Settings/MacSettingsDevelop.swift:125-156`).

**Fix:** make `AppRouter.show`/`present` an allow-list under `SPK_LR_BRIDGE`:

- covers: only `.crop` and `.filmEdge`, with `.printCrop` mapped to `.crop`
- sheets: only `.copySettings`, `.history` and `.info`

Drop `.settings`, `.pairPlace`, `.pairWith`, `.export` and `.exporting`, and hide the lens menu's `openSettings` entry under the flag.

### P1-2. Local masks can still be created with the `B` key (breaks U3)

Removing `LayersPanel` (`Features/Develop/PadDevelopPage.swift:360-376`) does not remove the mask tools:

- `maskKeys` is still registered (`:554`, `:585-600`). `B` lights the brush (`Mac/MacShortcuts.swift:136`) and appears in the Keyboard Shortcuts menu.
- `MaskStage` is still overlaid on the canvas (`Features/Develop/DevelopCanvas.swift:271-276`).
- A stroke with nothing picked calls `session.makeLayer(.brush, …)` (`Features/Layers/MaskTools.swift:210-213`).

The resulting mask is invisible and cannot be removed without Undo. It is baked into the TIFF through `finishedLayers` and persisted in the recipe's `layers`.

**Fix:**

- Wrap `maskKeys` and the `MaskStage` overlay in `#if !SPK_LR_BRIDGE`, or make `LayerRules.takesMasks` return false in bridge builds.
- Add a guard in `save()` that refuses an item whose edit has non-empty `layers` or `watermarks`, with a clear error.

### P1-3. Half-Frame Pair is reachable from the Film Edge flow (breaks D2)

In Film Edge › Film, choosing Half offers `enterPair` (`Features/FilmEdge/FilmEdgeFlow.swift:542-548`). It dismisses the cover and presents `.pairWith` (`Features/Pair/PairParts.swift:107-125`), which runs `AppServices.makePair`. That creates a pair frame that is not in `bridge.frames`: it is never saved, and the user loses the work silently.

**Fix:** pass `enterPair: nil` under `SPK_LR_BRIDGE`, and drop `.pairWith` and `.pairPlace` in the router allow-list (P1-1).

### P1-4. Date Back can print the wrong day

- The bridge sets `frame.captureDate` to the absolute instant of the manifest's `dateTimeOriginal` (`LightroomSessionController.swift:102`; manifest comment at `LightroomSessionManifest.swift:17-18`).
- Date Back formats that instant with `Calendar.current`, the Mac's time zone (`Model/FilmEdge.swift:826-828`, through `Features/FilmEdge/FilmEdgeResolver.swift:202`).
- Example: `2020-03-04T00:30:00+05:30` on a Mac set to UTC−8 prints 2020-03-03.

The upstream convention, used by ImportService's EXIF parse, is the camera wall clock in the current zone. The suite's case (+05:30 on a +08:00 host) cannot catch this because the day does not change.

**Fix:**

- Build `captureDate` by parsing the first 19 characters (the wall clock) with a formatter set to `TimeZone.current`. EXIF already uses the wall-clock string, so EXIF and Date Back then agree.
- Add a case such as `2020-03-04T00:30:00+14:00`.
- State in the protocol that Date Back prints the wall-clock date of `dateTimeOriginal`.

### P1-5. Publication runs synchronously on the main actor, and overwrite usually encodes twice

The per-item loop runs without any `await` (`LightroomSessionController.swift:182-225`). It covers:

- `verify`
- `LightroomTIFF.overwrite`: a full `CopyImageSource` write, then a full decode and ZIP re-encode, then `F_FULLFSYNC`
- `MacExportRun.place`: a cross-volume `copyItem`

The `OffsetTimeOriginal` fallback (`LightroomTIFF.swift:61-74`) is not rare. It fires whenever the rendered scan carries an offset, which means every injected capture time and most cameras made after about 2019. For a 100 MP 16-bit frame that is roughly 600 MB or more of decoded pixels plus a second ZIP encode for each item. With N items the window beachballs for the whole phase.

A beachball invites Force Quit. Force Quit between `move(target → backup)` and `move(stage → target)` in the `ENOTSUP` path (`LightroomTIFF.swift:94-96`) leaves the registered TIFF missing until someone restores `.spkold` by hand.

**Fix:**

- Move each item's verify/stage/publish step into a `Task.detached` (these functions touch no main-actor state; pass URLs and sizes), and update `progress` and `status` between items.
- Stage in one pass: take the scan's `CGImageMetadata`, add the old file's non-`tiff`/`exif`/`exifEX`/`aux` tags, and call `CGImageDestinationAddImageAndMetadata(dest, image, merged, scanProperties)` once. Drop the `CopyImageSource` path and the fallback.

### P1-6. A failed `latest` pointer marks a published item as failed

`row.outputPath` and `row.revision` are set, then `try pending.advanceLatest()` can throw (`LightroomSessionController.swift:212-215`; `LightroomRecipeStore.swift:65-68`). If it does, the row becomes `failed` even though:

- the TIFF is already published (overwritten, or placed as a new file)
- the revision document is already immutable on disk

The protocol tells Lua to update metadata only for `saved` rows (`docs/session-protocol.md:93`). After a failed overwrite row, LrC still records the old `spk_revision` against new pixels. After a failed new-version row, an orphan TIFF is left that is never imported.

`latest` is advisory: a re-edit always loads an explicit revision (`docs/session-protocol.md:72`).

**Fix:**

- Treat a `latest` failure as a warning: log it, keep `status: "saved"`, optionally add a per-row `warning`, and remove the stray `.<rev>.latest` temp file.
- Reserve `failed` for cases where the user-visible file did not change.

### P1-7. Cancel, window close and Quit discard all edits without confirmation

- Cancel sits next to Save (`LightroomSessionView.swift:29-30`) and calls `finish(cancelled)` at once (`LightroomSessionController.swift:230`).
- The close button, ⌘W and Quit do the same through `windowClosed()` (`:231-237`; `LightroomSessionView.swift:101-106`).

One misclick throws away a whole batch of edits.

**Fix:**

- When any frame's edit differs from `baseline`, show a confirmation ("Discard changes to N photos?") on Cancel.
- For the window, intercept `windowShouldClose:` on the Catalyst NSWindow, or at minimum on Cancel and ⌘W.
- Quit can keep the current behaviour, which writes a clean `cancelled` result.

## P2: Acceptable to defer

1. **Only the decoder is compared across recipes.** `bodySeed` and `cropRemapsFrame` are applied from the first recipe without a warning (`LightroomSessionController.swift:73, 79-83`). This breaks D4's "warn if recipes disagree". A geometry change is caught later by the dimension guard; a body-seed change is silent. Compare the whole `Globals`.
2. **Silent-drop detection only checks for emptiness** (`LightroomRecipeStore.swift:32-37`). Unknown keys added by a newer build at the same schema number are dropped without notice. Re-encode the decoded edit and compare key paths with the raw `frameEdit`, and refuse the item if any key was lost.
3. **Recipe durability.** The revision temp file is not `F_FULLFSYNC`ed before `RENAME_EXCL` (`LightroomRecipeStore.swift:105-109`), and no directory is fsynced after the recipe or TIFF rename (`LightroomTIFF.swift:79-92`). After a power loss, LrC may hold an `spk_revision` whose file is empty.
4. **New-version output is not fsynced or read back after placement** (`MacExportRun.place`, called at `LightroomSessionController.swift:204`). D3 required this only for overwrite, but a cross-volume copy is not verified.
5. **`skipped` and `failed` are used inconsistently with the protocol.** Save-time "Original missing" is reported `failed`, while the same condition at load is `skipped` (`LightroomSessionController.swift:148-149, 220`). Use `skipped` for input problems, as `docs/session-protocol.md:66` says.
6. **Window-close detection relies on private class names** (`NSWindowWillCloseNotification` plus `UINSWindow`, `LightroomSessionView.swift:101-104`). Confirm by hand that closing the Sync popover or the Film Edge cover never ends the session; prefer the scene-disconnect path plus `windowShouldClose:`.
7. **Overwrite eligibility in the view.** `canOverwrite` reads the TIFF header on every SwiftUI body pass (`LightroomSessionView.swift:31-33, 42`), which is slow on SMB. The automatic switch to `new_version` (`:47`) also sticks after the user reverts the format change that caused it. Cache the existing size per item, and restore the requested mode when sizes match again.
8. **← and → follow the library browser, not the session strip** (`Features/Develop/PadDevelopPage.swift:523-529`, `browserNeighbour` at `:628`), so frame keys do nothing in the bridge. Route them to the strip.
9. **`MaskFinding.shared.pageOpened` still runs the subject finder** on every page open (`Features/Develop/DevelopPane.swift:106, 184`). That is wasted GPU time and writes into scratch. Skip it in bridge builds.
10. **Sync creates an `OpenFrameSession` for every target** (`LightroomSessionController.swift:126`), and each queues a develop. Memory and time grow with batch size; acceptable for M2, so measure with 50 frames.
11. **EXIF and Date Back can disagree on capture time.** EXIF `DateTimeOriginal` is injected only when the source has none (`Engine/ExportWriter.swift:191-197`), as D5.1 says, so an LrC "Edit Capture Time" reaches Date Back but not the TIFF's EXIF. Document this in the protocol.
12. **The crop screen's Finished side silently opens the source crop** (`App/AppRouter.swift:161-163`, `Features/Frame/CropScreen.swift:352`). Hide the side switch in bridge builds.
13. **A failed sweep aborts the launch.** `try fm.removeItem` on a stale session directory makes the whole launch `failed` (`LightroomSessionController.swift:43-46`). Make it best effort.
14. **Re-edit trusts the recipe's source.** Restore does not compare the recipe's `source.lrPhotoUuid`, `rawSize` or `rawMTime` with the manifest (`LightroomRecipeStore.swift:18-57`). Warn when the original has changed.
15. **LrC rotation written into the file is dropped.** XMP carry-over skips the `tiff` prefix (`LightroomTIFF.swift:46`), so an LrC rotation stored as XMP `tiff:Orientation` in the file is lost. The catalog stays authoritative; note it for the M4 metadata-conflict check.
16. **Smaller items:**
    - The lock's `open` failure always reports `EACCES` (`LightroomSessionManifest.swift:83`).
    - The minimum window size is no longer applied (`App/RootView.swift:34-38`).
    - The decoder-mismatch warning is not echoed in `result.json`.
    - The full single-frame format matrix (135, half, XPan, 135 sprocket, 120 and cine overscan) and Date Back reachability are untested; add them to the integration pass.

## Milestone 3 protocol readiness

**`docs/session-protocol.md` is ready for the Lua plug-in, with these clarifications.** None of them changes the wire shape.

1. **Date Back semantics** (P1-4): Date Back prints the wall-clock date and time of `dateTimeOriginal`, independent of the Mac's time zone.
2. **Saved versus failed after publication** (P1-6): once fixed, `failed` means the file on disk is unchanged. Until then, Lua must treat a `failed` row that has both `outputPath` and `revision` as "pixels changed": update `spk_revision` for an overwrite, or import the new version.
3. **Fresh identifiers:** a fresh `sessionId` is required for each invocation, not just a fresh directory. The bridge creates `sessions/<sessionId>` with `withIntermediateDirectories: false`, so a reused ID fails.
4. **UUID case:** the bridge echoes `recipeKey` and `revision` in uppercase, so Lua should compare case-insensitively and store them uppercase.
5. **Paths:**
   - `resultPath` must be byte-identical to `dirname(manifest) + "/result.json"`: no `//`, no `..`, no trailing slash, and the same Unicode normalisation as the argument.
   - Keep the request directory plugin-owned and ASCII, as D5.5 says, because it is the only path that crosses the shell.
6. **Distinguishing results:** consider adding top-level `version` and `sessionId` to `result.json` so Lua can reject a stale or foreign result. This is optional while directories are fresh.
7. **Exit codes and missing results:** keep the existing rule that Lua consumes the JSON and ignores `open -W`'s exit code. A missing `result.json` after the process ends means "interrupted": re-read the existing TIFF's size and modification time before retrying an overwrite.
8. **Busy check:** the lock file may be empty (a clean exit truncates it). Lua must treat an empty or unparsable record as "not busy" and let the kernel lock decide.

## Re-Review Sign-Off

Reviewer: Claude, 2026-12-09. This is a read-only check of the current diff (20 upstream files plus `LightroomBridge/`), `docs/session-protocol.md`, `docs/milestone2-verification.md`, and the Debug and Release executables built at 17:01 and 17:03.

**Verdict: APPROVED, ready for Milestone 3.** No P0 or P1 findings remain.

| Item | Status | Evidence |
|---|---|---|
| P1-1 Settings and catalog isolation | Resolved | Under `SPK_LR_BRIDGE`, `AppRouter.show` allows only the `.crop` and `.filmEdge` covers and maps `.printCrop` to `.crop`. `present` and `swapSheet` allow only the `.copySettings`, `.history` and `.info` sheets. No code outside the router sets `cover` or `sheets` directly. The lens menu item "Install Lens Profiles in Settings…" is compiled out. |
| P1-2 Masks via B | Resolved | `LayerRules.takesMasks` returns `false` in bridge builds. The `MaskStage` overlay and the whole of `keysContent` are compiled out (`DevelopCanvas.swift`, `PadDevelopPage.swift`). `save()` refuses an item with kept layers or watermarks (`LightroomSessionController.swift:174-176`). |
| P1-3 Half-Frame Pair | Resolved | `FilmStepPanel(…, enterPair: nil)` in bridge builds, and the router drops `.pairWith` and `.pairPlace`. |
| P1-4 Date Back day | Resolved | `dateBackCaptureDate` parses the first 19 characters (the wall clock) in `TimeZone.current` with an `en_US_POSIX` formatter (`LightroomSessionManifest.swift:26-32`). A wall time skipped by a daylight-saving change becomes a per-item problem instead of a wrong date. EXIF still uses the original wall-clock string and offset. |
| P1-5 Main-thread publication | Resolved | Verify, stage, publish and the recipe write run in `Task.detached` (`LightroomSessionController.swift:222-224`). `LightroomRecipeStore` and `MacExportRun.place` are non-isolated. Staging is now one pass: the scan's metadata plus the old TIFF's non-camera XMP, written once with `CGImageDestinationAddImageAndMetadata`, then checked for the capture offset, flushed with `F_FULLFSYNC` and read back (`LightroomTIFF.swift:40-81`). |
| P1-6 latest pointer | Resolved | `advanceLatest()` cannot throw and returns a warning, so the row stays `saved` with `warning`. A new version's revision is now bound to the final collision-resolved name through `place(…, beforePublish:)` before the `RENAME_EXCL` publish. A losing candidate is discarded (`LightroomRecipeStore.swift:91-118`). |
| P1-7 Discard confirmation | Resolved | Cancel, the title-bar close button and ⌘W go through `LightroomCloseGuard`. When any frame is dirty it shows "Discard changes to N photos?", and closing is refused while saving. Window and scene notifications are matched to the guarded window, which also fixes P2-6. The verification report covers the close dialog, the Cancel dialog and Quit while frames are dirty. |

**Protocol.** All eight clarifications are present in `docs/session-protocol.md` and match the code:

1. Date Back prints the wall clock. Code: `dateBackCaptureDate`.
2. `failed` means nothing was published, and a `saved` row may carry a `warning`. Code: the publish path has no throw after publication.
3. A fresh `sessionId` and an ASCII request directory are required for each invocation.
4. `recipeKey` and `revision` are uppercase.
5. `resultPath` must be byte-identical. Code: a UTF-8 `elementsEqual` comparison.
6. Results carry `version` and `sessionId`, with `sessionId` explicitly `null` for an undecodable request. Code: `LightroomResult.encode`.
7. A missing result means "interrupted": re-read the TIFF's size and modification time before retrying.
8. An empty lock record is not a busy indication.

**Release and upstream.**
- The Release executable contains no `--lr-smoke-*` strings and no `performClose:`. Only the production "Discard changes to" string is present, while Debug contains the smoke flags.
- The `gen_project.py` diff is the same as in the first review, so default generation is unchanged. The tracked `SpektraLab.xcodeproj` is unmodified.
- The selected P2 fixes are present: P2-7 (cached TIFF sizes, and the picker no longer flips the mode), P2-8 (arrow keys walk the session strip), P2-9 (the mask finder is compiled out), P2-12 (the crop target switch is hidden) and P2-13 (the sweep is best effort).

**New residual items, all P2.** None blocks M3.

1. Quit while a detached publication is running only sets `closeRequested`. The process can then terminate without writing `result.json`. Publication stays atomic, except during the EXDEV/ENOTSUP backup window, and the protocol's missing-result recovery covers it. Defer termination with `applicationShouldTerminate`, or refuse Quit while `saving`.
2. `LightroomCloseGuard` replaces Catalyst's private NSWindow delegate through key-value coding and forwards everything else to it. It was verified on this host; re-verify after each macOS update.
3. `docs/session-protocol.md` §Publication still says "Preserve any returned paths and revision IDs when reporting a publication failure". This is vestigial now that a `failed` row means nothing was published, so delete or reword it.
