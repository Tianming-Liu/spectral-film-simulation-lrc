# Milestone 1 review and Milestone 2 decision record

Reviewer: Claude. Scope: Codex's `docs/milestone1-build-and-entry-analysis.md`, upstream `SpektraLab` at `7c3196a7`. Source paths are relative to `SpektraLab/app/SpektraLab/Sources/`. Nothing inside `SpektraLab/` was modified; probes ran in `/tmp/cgtest`.

## Verdict

**Milestone 1: PASS WITH CAVEATS. Milestone 2: GO.**

- The build, the clean tree and the citations are as Codex reported.
- The integrated preview check was left as "cause open". It is a defect in the test harness that appears on an XDR display, not a divergence between preview and export (§2).
- Codex missed four facts that change Milestone 2 design: ZIP versus LZW, `ExportWriter` already replacing files atomically, global decoder and seed settings, and `open` dropping arguments. They are folded into the decisions below.

## 1. Build and citation audit

| Claim | Check | Result |
|---|---|---|
| HEAD `7c3196a7…` and clean tree | `git rev-parse HEAD`; `git status --short` | Confirmed; status is empty, so the generated `.xcodeproj` and `build/` are gitignored |
| Engine library | `build/engine-macosx/libspektralab_engine.a` (4.5 MB) and `EngineResources/` | Present |
| App bundles | `build/DerivedData/Build/Products/{Debug,Release}-maccatalyst/SpektraLab.app` | Present; Release also has its dSYM |
| Test artifacts | `.build/m1/export-preview/run/` | Present: `report.json`, 38 checks, 4 failures |

I spot-checked 45 `file:line` citations: the eight required files plus the Agent, CatalogSources, LibraryHost, OpenFrameSession, Routes, AppRouter, ExportRecipe, EngineHost, OutputTransform and EngineWire files. All are accurate to within one line. Codex omitted these load-bearing paths:

1. **`Engine/ExportWriter.swift:165-166, 296-302`.** The writer already stages a `.<name>.partial-XXXX` sibling and reads it back to check container, size, depth and resolution (`:223-245`). Only then does it publish, with `FileManager.replaceItemAt` if the target exists or `moveItem` if not. Codex said an atomic replacement path had to be implemented; it mostly exists. The catch is that `ExportService` points the writer at a scratch folder in `$TMPDIR` (`Services/ExportService.swift:141-142, 282`), not at the destination.
2. **`App/AppServices.swift:97`.** The real engine is gated on `realLibrary`, so the bridge cannot get Metal rendering without the "real library" startup path. The session mode must split that flag rather than reuse `--demo` or `--first-run`.
3. **`Model/FrameEdit.swift:322-333`.** `RawDecoderChoice.current` is an app-wide static, and the comment says "no sidecar carries it". A recipe therefore does not by itself determine the pixels.
4. **`App/AppServices.swift:263-264`.** `darkroom.bodySeed` and `darkroom.cropIsFrame` read global `settings`, which feed film-edge rendering and the export geometry (`Services/ExportService.swift:189-195`).
5. **`Services/ExportService.swift:174-176, 412-419`.** A missing original silently exports at preview size, and a missing LUT silently exports without the LUT. Both must be hard errors in bridge mode.
6. **`Features/Import/ImportService.swift:113`.** The capture date comes from EXIF `DateTimeOriginal`, then the file *creation date*, then `Date()`. On a RAW that ImageIO cannot parse, Date Back prints the copy date.
7. **`Model/FrameEdit.swift:654`.** `schemaVersion = max(schemaVersion, currentSchema)` keeps a newer version number, but `layers`, `watermarks` and `repairs` decode with `try?` (`:649-652`). Unknown newer content is silently dropped and would be re-encoded as v5.

## 2. Root cause of the −0.468 stop result: harness artifact, NOT a blocker

**Evidence**

- The four failures are only the P-step luminance and code-difference checks (`report.json`). Saturation agrees: 0.455 for the preview against 0.460 for the file. The bug this check exists to catch is the reverse: about **+1.0** stop brighter and less saturated (`Mac/Export/MacExportPreviewCheck.swift:10-21, 43-45`). Here the sign is reversed and saturation is unchanged.
- I re-ran the identical metric (48×32 cells, 2 % inset, linear-light median ratio and mean code difference) on the saved **same capture**, `preview-before.png` and `preview-after.png`, against `file.jpg`. The result is **+0.005 stop and 0.54 codes**, about 100× inside the bars. The capture is fully opaque (alpha 255 everywhere), so compositing is ruled out. The pixels on screen equal the file.
- The only difference is the path. The harness draws the in-memory `CGImage` from `UIGraphicsImageRenderer` (`:99-108`) directly into an 8-bit sRGB `CGContext` (`:121-131`). The PNG encoder writes the reference values.
- This host has a **Liquid Retina XDR** display (`system_profiler`). On an extended-range display, `UIGraphicsImageRenderer`'s default format (`preferredRange = .automatic`) produces an extended-range image. A CoreGraphics probe (`/tmp/cgtest/t.c`) shows that, on macOS 27, an image tagged with content headroom is **tone-mapped** when drawn into an SDR context; untagged images are left alone, as `CGImage.h` documents:

  | encoded value | headroom 0 | headroom 2 | headroom 4 |
  |---|---|---|---|
  | 0.4 → sRGB8 | 102 | 94 (≈ −0.26 stop) | 83 (≈ −0.65 stop) |

  A headroom of about 3, typical of XDR at normal brightness, reproduces both −0.468 stop and roughly 9 codes. The check's bars were calibrated on an M3 Max on 2026-11-20 (`:43-45`), presumably on an SDR path or an older OS.

**Verdict: (a) a test-harness artifact (XDR, macOS 27, CoreGraphics HDR tone-mapping of the capture), not specific to JPEG. It is not a blocker for M2.**

It does not reach our workflow. The TIFF comes from the engine export path (`Engine/EngineHost.swift:1048-1120`), and the harness only measures how its own screenshot is turned into cells.

Two adjacent risks are real and are addressed in the decisions:

- **EDR.** If `edrByDefault` is on, the Develop canvas on XDR can show highlights above SDR white that a 16-bit ProPhoto TIFF cannot hold. The bridge session must force EDR and HDR off (`Model/FilmParams.swift:734-753`).
- **Bridge self-checks.** Any check we write must compare file-encoded captures, or use `UIGraphicsImageRendererFormat.preferredRange = .standard`.

## 3. Decisions for Milestone 2

### D1: Process, bundle ID and storage isolation. Decided: dedicated bundle ID, one session at a time.

- **Bundle ID `com.spektralab.mac.lrbridge`**, display name "SpektraLab LR Bridge", built from the same sources with a `SPK_LR_BRIDGE` flag and set in `gen_project.py`. This alone isolates everything keyed on the bundle ID:
  - storage root (`Features/Import/ImportService.swift:58-63`) and the Libraries store (`Mac/Library/LibraryHost.swift:80-82`)
  - agent socket (`Agent/AgentWire.swift:22-34`)
  - UserDefaults domain and UIScene restoration
  - TCC grants
- **Launch:** `open -n -W -a "<explicit app path>" --args --lr-session <manifest>`. Without `-n`, macOS hands an already-running app no arguments, so a second session would be silently lost. `-W` lets the Lua task wait on process exit instead of polling.
- **Startup:** in `SpektraLabMain.main` (`App/SpektraLabApp.swift:14`), detect `--lr-session` before `AppServices.launch()`. Parse and validate the manifest, then build `AppServices(realLibrary: false, …)` with a new `engine: .real` flag that replaces the coupling at `:97`. An invalid manifest writes `result.json {status:"failed"}` and exits non-zero.
- **Skip entirely:**
  - `CatalogSourcesStore.start()`
  - `AgentServer.shared.start` (`App/AppServices.swift:456`)
  - `spklib-host`
  - library move and onboarding sheets
  - `copyIn` and `link(folder:)`
- **Storage:** frames adopt in place through `adoptLibraryFiles` (`Features/Import/ImportService.swift:593`) into an in-memory `FrameCatalog`. Previews, masks and the export scratch live under `~/Library/Application Support/SpektraLRBridge/sessions/<sessionId>/`, deleted on clean exit and swept at launch if older than 7 days.
- **Concurrency:** exactly one active session. The app takes `SpektraLRBridge/active.lock`, holding `{pid, sessionId}`, with `flock` and checks for a stale pid using `kill(pid,0)`. The Lua side checks the same lock first and shows "A SpektraLab session is already open" instead of launching. A second launch that gets past Lua writes `status:"busy"` and exits.
  - Not queued: `RawDecoderChoice.current`, `FilmParams.edrByDefault` and the engine are process-global statics, so concurrent windows in one process are out of scope.
- **Minor:** the scratch root `$TMPDIR/SpektraLab-Exports` is shared with the installed app. An older app may clear it at launch (`Services/ExportService.swift:140`), so the bridge treats a vanished scratch file as a per-item failure rather than a crash.

### D2: Session window and Sync to All. Decided: a new clean root, not a wrapped `MainWindowLayout`.

- **`LightroomSessionView`** replaces `MainWindowLayout` inside `RootView.stack` (`App/RootView.swift:91`) when in session mode, so the sheet, cover and scene lifecycle at `:18` and `:73` is kept. It has a bottom horizontal strip in manifest order, holding an `[itemId: LibraryFrame.ID]` map, and routes only to:
  - `.develop`
  - `.crop` (source and gate framing)
  - Film Edge flow
  - Export, driven by our Save action

  Wrapping or hiding parts of `MainWindowLayout` is rejected because it reads the whole store (`Mac/LibraryUI/MainWindowLayout.swift:168`) and exposes the Light Table, pairing, Finder drops and the browser (`:187-198`, `:497`).
- **Menus:** gate `AppMenuCommands` and the import and library commands (`App/SpektraLabApp.swift:32`) on session mode. Keep Develop undo and redo, and Copy/Paste Settings.
- **Hidden in bridge mode for M2:**
  - Edit's local layers (成片 masks) and Watermarks: LrC does local work and watermarking.
  - Edit's finished crop (`printCrop`): it would cut away the film edge, and LrC can crop the TIFF.

  Hiding these removes three external-asset dependencies from D4.
- **Sync to All** reuses `SettingsClipboard.applied(to:picture:)` (`Model/SettingsClipboard.swift:313`). It already keeps the target's own crop, gate framing, body seed and frame seed (`:384-395`), lays the film edge along the target's orientation, and re-meters the target. Default groups:
  - **Synced:** `filmAndPaper`, `format`, `filmEdgeAndDateBack`, `enlarger`, `couplers`, `preflash`, `decodeTemperature`, `decodeTint`, `decodeCurve`, `lens`, `curve`, `colour`, `lut`.
  - **Not synced (per frame):**
    - `filmExposure`: the per-frame exposure the user asked to keep.
    - `light`: Edit's exposure lives here.
    - `hdr`: forced off.
    - `watermark` and `repair`: dust is per frame.
    - `lensCorrection`: depends on camera and lens, and a batch can mix bodies.

  A checkbox in the sync dialog, "Include exposure", adds `filmExposure` and `light`. The source edit is snapshotted once and applied to every other session frame through each frame's `OpenFrameSession` commit path, so undo history and develop invalidation run (`Services/OpenFrameSession.swift:1054-1108`).

### D3: TIFF compression and atomic overwrite. Decided: switch to ZIP for the bridge; overwrite only when dimensions match.

**Measured** with ImageIO on this host. Both tags are honoured, the round trip is bit-exact, and ImageIO writes no predictor tag.

| Same image | None | LZW (5, current) | ZIP/Deflate (8) |
|---|---|---|---|
| Upstream engine export `size-S3.tif` (1024×683×16-bit) | 4.20 MB | **5.31 MB (+27 %)** | **3.90 MB (−7 %)** |
| Synthetic grain, 6000×4000×16-bit ProPhoto | 137 MB | 169 MB (+23 %), encode 1.0 s | 125 MB (−9 %), encode 2.4 s |

LZW without a predictor *inflates* grainy 16-bit film output, so the comment at `Engine/ExportWriter.swift:182` is wrong for this data. **Use ZIP (8)**, as the plan's spec already says. Implementation keeps the upstream diff to one line: add `tiffCompression: Int = 5` to `ExportOrder` and to `ExportWriter.write`; the bridge passes 8. Upstream behaviour does not change. LrC and Photoshop read Deflate TIFFs; verify the import in the M3 acceptance test.

**Overwrite protocol for Re-edit** (`writeMode:"overwrite"`), per item:

1. **Preflight:**
   - The target exists and is the TIFF LrC registered (compare the manifest's `existingTiffPath`).
   - The destination volume is writable.
   - The RAW is readable, so the preview-size fallback cannot trigger.
   - The planned output pixel size **equals** the existing TIFF's size. If it does not, LrC's crop and masks, which are stored in normalised coordinates, would land in the wrong place. Refuse to overwrite and offer "Save as new version" instead (default; see open item U2).
2. Render through `ExportService` to its scratch folder as now. Require `.saved` for this item. Reject a capped or preview-sized plan (`made.plan.isCapped`, `made.fromPreview`).
3. Copy the result to `<dest dir>/.<name>.spkpart-<uuid>` (same volume as the target), `fsync` with `F_FULLFSYNC`, then read it back with ImageIO and check: width × height, 16 bits, compression 8, ROMM ICC, orientation 1, and `DateTimeOriginal` present.
4. **XMP carry-over.** If the old TIFF has an embedded XMP packet (LrC writes develop settings *inside* TIFFs when "Automatically write changes into XMP" is on), copy it into the staged file with `CGImageDestinationCopyImageSource` and merged metadata. Otherwise LrC flags a disk/catalog metadata conflict, and "Import settings from disk" would erase the user's masks. The catalog stays authoritative either way.
5. Publish with `rename(2)` over the target (atomic on APFS/HFS+). On `ENOTSUP`/`EXDEV` volumes (some SMB or exFAT shares), rename the old file to `.<name>.spkold`, rename the new file into place, then delete the old one. If any step fails, the original is untouched or restored.
6. Only after publishing, append the item to `result.json`, which is itself written to a temp file and renamed.

**New version:** `MacExportRun.place` (`Mac/Export/MacExportRun.swift:269-293`, `RENAME_EXCL` with numbered suffixes) chooses the final name. The app reports the actual path; Lua must not assume `newTiffPath`.

### D4: `recipeKey` and the persistence envelope. Decided: an opaque UUID held in LrC custom metadata; never a path hash.

- The plan's `sha256(catalogPath + rawPath)` is **rejected**. Virtual copies collide, and a move or rename orphans the recipe. LrC Lua also has no SHA-256; only `LrMD5` exists.
- **`recipeKey` = a UUID v4** from `LrUUID.generateUUID()`, minted on the first Develop and stored in plugin custom metadata `spk_recipeKey` on the **source photo**. A virtual copy is its own `LrPhoto` with its own metadata, so it gets its own key.
- Every derivative TIFF gets `spk_recipeKey`, `spk_sourceUuid` (from `photo:getRawMetadata('uuid')`) and `spk_revision`.
- Re-edit from a TIFF resolves the source with `catalog:findPhotoByUuid`, falling back to `findPhotoByPath(rawPath)`, and loads **that TIFF's revision**, not the latest.
- **Store:** `~/Library/Application Support/SpektraLRBridge/recipes/<recipeKey>/<revision>.json` plus `latest`. Files are immutable and written by temp-file-and-rename. Envelope:

```json
{
  "bridgeSchema": 1,
  "recipeKey": "UUID", "revision": "UUID", "parentRevision": "UUID|null", "createdAt": "ISO8601",
  "source": { "lrPhotoUuid": "…", "rawPath": "…", "rawSize": 0, "rawMTime": "ISO8601", "virtualCopyName": "…|null", "lrCaptureTime": "ISO8601" },
  "app": { "version": "2.5.0", "gitCommit": "7c3196a7", "engineProfileRevision": "…" },
  "globals": { "rawDecoder": "system|libraw", "bodySeed": 1, "cropRemapsFrame": true, "edr": false },
  "frameEditSchema": 5,
  "frameEditSHA256": "…",
  "frameEdit": { "…FrameEdit JSONEncoder output, sorted keys…": "" },
  "assets": [ { "kind": "lut", "name": "…", "sha256": "…", "path": "assets/<sha256>.cube" } ],
  "output": { "path": "…", "width": 0, "height": 0, "compression": 8, "colour": "ProPhoto" }
}
```

- **Schema safety:** before calling `FrameEdit.init(from:)`, parse the envelope as a generic dictionary.
  - If `bridgeSchema` or `frameEdit.schemaVersion` is newer than the build supports, open read-only with a banner and never re-save over it.
  - After decoding, if the raw JSON had non-empty `layers`, `watermarks` or `repairs` but the decoded value is empty, report "recipe content lost", because the `try?` at `Model/FrameEdit.swift:649-652` hides it.
  - Verify `frameEditSHA256`.
- **Globals:** apply `globals` before the first develop. `RawDecoderChoice.current`, `settings.bodySeed` and `cropRemapsFrame` are process-wide, so a session uses one decoder. If items' recipes disagree, warn and use the first item's choice.
- **External dependencies:**
  - LUTs are copied into `assets/` by content hash and re-registered into the session's managed-LUT store on restore. A missing asset refuses the save, rather than the silent drop at `Services/ExportService.swift:416-419`.
  - Masks and watermarks are hidden in M2 (D2), so there is nothing to persist.
  - Repairs are inline data in `FrameEdit`. Confirm in M2 that they reference no files.

### D5: Missing gaps and hidden risks

1. **Capture date and EXIF.** The manifest carries LrC's `dateTimeOriginal`, which reflects "Edit Capture Time". The bridge sets `frame.captureDate` from it, which drives Date Back through `Engine/EngineWire.swift:109-112`. If ImageIO found none, the bridge injects EXIF `DateTimeOriginal` and `OffsetTimeOriginal` into the TIFF. LrC's SDK cannot set capture time afterwards; `setRawMetadata` has no `dateTimeOriginal`. Without this, a RAW from an unsupported camera prints its file-copy date (`Features/Import/ImportService.swift:113`).
2. **RAW decode.** Pin the decoder per session (D4). With LibRaw, `RawDecoderChoice.forFile` silently falls back to Apple for refused files (`Model/FrameEdit.swift:343-349`); record the actual decoder per item. Reject smart-preview-only or offline originals in Lua using `photo:checkPhotoAvailability()`.
3. **Size cap.** `DevicePolicy.current.developCapMegapixels` is about 120 MP (`Scheduler/DevicePolicy.swift:59-65`). A 100 MP RAW with full-width film-edge overscan can exceed it, and the plan is silently capped. Surface `isCapped` in the UI and refuse a full-resolution promise.
4. **Order of film edge and crop.** With the film edge on, `pictureGeometry` replaces the source crop with the gate framing (`Engine/EngineWire.swift:119-124`), and the behaviour depends on the global `cropRemapsFrame`. Expose a single "Crop" that means source and gate framing. Keep `printCrop` hidden (D2); LrC crops the finished TIFF.
5. **Lua 5.1.5 and the SDK.**
   - Pass only the manifest path on the command line, in a plugin-owned ASCII directory; all user paths go inside the JSON. This avoids quoting failures with spaces, quotes or non-ASCII names in `LrTasks.execute`.
   - The JSON encoder must escape control characters and pass UTF-8 through unchanged.
   - Stack with `catalog:addPhoto(path, stackWithPhoto, 'above')`. Verify behaviour when `stackWithPhoto` is a virtual copy.
   - Inherit metadata through `setRawMetadata('rating'|'label')` and `addKeyword`.
   - After an overwrite, LrC has no "reload pixels" API. Verify in M4 that the preview refreshes from the file's modification time; the fallback is to tell the user to "Update preview".
6. **Mac Catalyst and TCC.** A new bundle ID gets fresh Files-and-Folders and removable-volume prompts. The first launch from LrC may sit behind a prompt while Lua waits. The `-W` wait needs a user-cancellable progress scope. Disable scene state restoration in session mode.
7. **EDR and HDR.** Force both off in sessions so the preview cannot show above-white highlights that an SDR ProPhoto TIFF cannot hold (§2).
8. **Save semantics.** "Save / Batch Save to Lightroom" must snapshot the edits of every item at the press, run as one batch under the `MacExportRun.start` guard (`Mac/Export/MacExportRun.swift:134-137`), and report per-item `saved`, `failed` or `skipped`. Partial success is a valid `status:"partial"`.

## 4. Open items for the user before M2

| # | Question | Recommendation |
|---|---|---|
| U1 | Does "Save to Lightroom" **end the session** (the app quits and LrC imports everything), or stay open with incremental imports? | End the session. It fits `open -W`, needs no polling and gives the simplest failure model. |
| U2 | Re-edit overwrite when the output **size changes** (film format or edge changed): block it, or allow it with a warning that LrC crop and masks will shift? | Block and default to a new version. |
| U3 | Hide SpektraLab's local masks, watermarks and finished crop in bridge mode, since LrC does them? | Yes, for M2. |
| U4 | Sync-to-All defaults: exclude film exposure and Edit Light, keep Enlarger print brightness and colour timing? | As in D2, with an "Include exposure" checkbox. |
| U5 | Default RAW decoder for the bridge: Apple (Core Image) or LibRaw? | Apple, the upstream default, for camera coverage and metadata. |
| U6 | A second LrC invocation while a session is open: refuse, or queue? | Refuse with a dialog. |
