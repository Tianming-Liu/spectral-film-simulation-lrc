# Milestone 2 verification

The dedicated Catalyst executable rendered the NASA Nikon original through the Metal engine and Apple's system decoder. The resulting 4443 × 4079 TIFF carried a 16-bit ROMM RGB profile, Deflate compression, orientation 1 and the source EXIF capture time. Two virtual-copy items sharing a single original produced independently keyed revisions. The untagged-image case verified that the original catalog wall time and its +05:30 offset survived both initial publication and overwrite.

## Reproduction

Run from the outer workspace on Apple Silicon with Xcode and its Metal toolchain installed.

```sh
scripts/build_bridge.sh
python3 scripts/test_bridge.py
scripts/build_bridge.sh --release
```

The suite uses a unique fixed home below `.build/m2` and disposable request directories. Direct app launches also run under a macOS sandbox profile denying writes to the user’s personal SpektraLab application-support roots. A separate Launch Services case uses the explicit workspace app URL, a fixed home and `open -n -W`. The tests verify scratch cleanup, the lock inode's empty owner record and the absence of standalone SpektraLab data in the test home. They never request Lightroom catalog access.

The test driver caches a pinned 10,656,312-byte NEF under `.build/m2` with SHA-256 `5922721d13f11795557d97fdeb0a60b900086c402bc82a848ff280d15b99ffd4`. Its source is [the rawpy test fixture at the pinned commit](https://github.com/letmaik/rawpy/blob/5ab750e3044b55549bf2b21ada46df815a016103/test/iss030e122639.NEF). An untagged PNG made from the bundled feed photograph covers the EXIF fallback deterministically. The Debug-only smoke controls set the edit and invoke the same save path used by the toolbar.

## Checks

- The default project generator emitted 469 sources, `com.spektralab.mac.local` and an engine-enabled target. `git diff --exit-code -- SpektraLab.xcodeproj` exited 0. The upstream Debug build exited 0.
- Upstream `tools/selftest.sh --only export_selftest,crop_selftest` exited 0 with 1,291 export and 137 crop checks passed. The four optional Leica Q3 files were absent. Their numeric crop cases ran.
- The bridge generator emitted 475 sources. The refreshed Debug build and strict, deep code-signature verification exited 0. The executable was arm64 and exposed `_spk_engine_create` and `_spk_engine_destroy` in its debug dylib. The bundled metallib SHA-256 was `1fc6168fdad2e810dcce5353fb0d741b7891f351128df3392d9c4239aeaf1699`.
- Final builds of both configurations exited 0 with `scripts/build_bridge.sh` and `scripts/build_bridge.sh --release`. Both passed `codesign --verify --deep --strict` (exit 0), were arm64, and contained the same metallib. The automated GUI/export suite ran against Debug. A `strings -a` scan found the navigation smoke flag in the Debug dylib and zero `--lr-smoke-` strings in the Release executable. Release contained no debug dylib.
- The bundle ID was `com.spektralab.mac.lrbridge`. Both the display name and executable name were `SpektraLab LR Bridge`. The embedded source revision was `7c3196a7`. The scene manifest disabled multiple scenes.
- The 34 app result cases and separate fallback fault-injection witness passed. The bridge suite's negative cases assert both the result content and process exit status. `failed exit 1` and `busy exit 1` below are expected. The overall driver exited 0.

```text
EXDEV and ENOTSUP fallback publication and injected EIO rollback passed
cancel cancelled exit 0
close-window cancelled exit 0
dirty-close-keep-editing completed exit 0
dirty-cancel cancelled exit 0
route-and-strip-keys cancelled exit 0
dirty-quit cancelled exit 0
date-back-day-crossing completed exit 0
width 771 height 708 depth 16 profile ROMM RGB: ISO 22028-2:2013 compression 8 orientation 1 EXIF 2020:03:04 00:30:00 offset +14:00
launch-services completed exit 0
missing-session-id failed exit 1
duplicate-item failed exit 1
busy busy exit 1
stale-sweep-denied cancelled exit 0
stale-lock-virtual-copies completed exit 0
reject-cap failed exit 1
reject-preview failed exit 1
sync-False completed exit 0
sync-True completed exit 0
width 771 height 708 depth 16 profile ROMM RGB: ISO 22028-2:2013 compression 8 orientation 1 EXIF 2020:03:04 05:06:07 offset +05:30
overwrite completed exit 0
width 771 height 708 depth 16 profile ROMM RGB: ISO 22028-2:2013 compression 8 orientation 1 EXIF 2020:03:04 05:06:07 offset +05:30
Camera Raw XMP exposure +0.75 and nested mask structure preserved
overwrite-latest-warning completed exit 0
width 771 height 708 depth 16 profile ROMM RGB: ISO 22028-2:2013 compression 8 orientation 1 EXIF 2020:03:04 05:06:07 offset +05:30
Camera Raw XMP exposure +0.75 and nested mask structure preserved
new-version-latest-warning completed exit 0
refuse-layers failed exit 1
refuse-watermark failed exit 1
mixed-decoders completed exit 0
same-new-name completed exit 0
checksum failed exit 1
newer-schema failed exit 1
newer-frame-edit failed exit 1
silent-drop-layers failed exit 1
silent-drop-repairs failed exit 1
silent-drop-watermarks failed exit 1
damaged-lut failed exit 1
mismatched-dimensions failed exit 1
missing-original partial exit 0
nikon-original completed exit 0
width 4443 height 4079 depth 16 profile ROMM RGB: ISO 22028-2:2013 compression 8 orientation 1 EXIF 2012:03:04 17:20:59 offset absent
PASS immutable revisions, ZIP TIFF, XMP, safe refusal, unique placement and isolated home
```

## Polish regression coverage

- The router smoke check calls the Settings and pair routes and exercises both sheet presentation and replacement. It verifies the three permitted sheets, drives the session strip through the registered right and left key commands and checks that the brush key is absent. Valid local mask and watermark edits each failed save with the original TIFF byte-for-byte intact.
- Two dirty frames triggered the two-photo discard dialog on the native title-bar close action and on toolbar Cancel. The harness checked the title and both button labels, dismissed the close dialog and saved the edits. After inspecting the Cancel dialog, the harness invoked the same cancellation method used by its destructive button. The native Quit action returned a clean cancellation while both frames were dirty.
- On a Shanghai clock the Date Back formatter received March 4 at 00:30 for a manifest timestamp at +14:00. The TIFF witness independently read back the same wall clock and offset. The Nikon fixture retained its source EXIF.
- Each overwrite stages a single TIFF encode on a detached task. ImageIO read back the Camera Raw exposure value and the nested `crs:MaskGroupBasedCorrections[0].What` value, as well as the rendered scan’s EXIF offset. Changing the planned size temporarily disabled overwrite, then restoring the size allowed the original overwrite choice to complete. A persistent mismatch preserved the previous TIFF bytes.
- The tests made `latest` a directory to force rename failure after both overwrite and new-version publication. Both rows reported `saved`, with their actual paths, readable immutable revisions and warnings. No temporary pointer remained.
- Every launch checks protocol version 1 and the request UUID. The malformed identity case expects JSON null. Sandbox denial of stale scratch deletion produced a log warning and allowed launch. The next permitted sweep removed the abandoned directory.

## Reviewer notes

- The overwrite fallback exercised EXDEV and ENOTSUP on APFS through fault injection. Injecting EIO during placement verified restoration of the old bytes. Testing on actual SMB and exFAT volumes, Lightroom stacking, mask alignment and catalog preview refresh remains part of integration.
- The session uses Catalyst’s native window delegate for close confirmation. Quit and title-bar close were exercised on this host. The full single-frame format matrix and display inspection on multiple monitors remain integration cases.
- The TIFF, revision and result may reside on different volumes. A process interruption between publications requires the recovery described in the protocol. The upstream helper packaging includes spklib-host. The bridge bypasses catalog startup.
- Xcode emitted existing Swift concurrency and Metal toolchain search-path diagnostics. The Release option uses the upstream optimized and stripped configuration.

## Change inventory

The outer workspace contains `scripts/build_bridge.sh`, `scripts/test_bridge.py`, `scripts/bridge_tiff_check.swift`, `docs/session-protocol.md` and this report. The Git checkout starts at `SpektraLab/`. Untracked module files appear in the status listing and Git omits them from its diff statistic.

```text
 M app/SpektraLab/.gitignore
 M app/SpektraLab/Sources/App/AppRouter.swift
 M app/SpektraLab/Sources/App/AppServices.swift
 M app/SpektraLab/Sources/App/RootView.swift
 M app/SpektraLab/Sources/App/SpektraLabApp.swift
 M app/SpektraLab/Sources/Engine/EngineHost.swift
 M app/SpektraLab/Sources/Engine/ExportWriter.swift
 M app/SpektraLab/Sources/Features/Develop/DecodeSection.swift
 M app/SpektraLab/Sources/Features/Develop/DevelopCanvas.swift
 M app/SpektraLab/Sources/Features/Develop/DevelopPane.swift
 M app/SpektraLab/Sources/Features/Develop/LensCorrectionPart.swift
 M app/SpektraLab/Sources/Features/Develop/PadDevelopPage.swift
 M app/SpektraLab/Sources/Features/FilmEdge/FilmEdgeFlow.swift
 M app/SpektraLab/Sources/Features/Frame/CropScreen.swift
 M app/SpektraLab/Sources/Features/Import/ImportService.swift
 M app/SpektraLab/Sources/Features/Layers/LayerRules.swift
 M app/SpektraLab/Sources/Mac/Export/MacExportRun.swift
 M app/SpektraLab/Sources/Services/ExportService.swift
 M app/SpektraLab/Sources/Services/OpenFrameSession.swift
 M app/SpektraLab/gen_project.py
?? app/SpektraLab/Sources/Mac/LightroomBridge/LightroomRecipeStore.swift
?? app/SpektraLab/Sources/Mac/LightroomBridge/LightroomSessionController.swift
?? app/SpektraLab/Sources/Mac/LightroomBridge/LightroomSessionManifest.swift
?? app/SpektraLab/Sources/Mac/LightroomBridge/LightroomSessionView.swift
?? app/SpektraLab/Sources/Mac/LightroomBridge/LightroomSmoke.swift
?? app/SpektraLab/Sources/Mac/LightroomBridge/LightroomTIFF.swift
```

```text
 app/SpektraLab/.gitignore                          |  3 ++
 app/SpektraLab/Sources/App/AppRouter.swift         | 22 ++++++++++
 app/SpektraLab/Sources/App/AppServices.swift       | 20 +++++++--
 app/SpektraLab/Sources/App/RootView.swift          |  6 +++
 app/SpektraLab/Sources/App/SpektraLabApp.swift     | 12 +++++
 app/SpektraLab/Sources/Engine/EngineHost.swift     |  4 +-
 app/SpektraLab/Sources/Engine/ExportWriter.swift   | 22 ++++++++--
 .../Sources/Features/Develop/DecodeSection.swift   |  2 +
 .../Sources/Features/Develop/DevelopCanvas.swift   |  2 +
 .../Sources/Features/Develop/DevelopPane.swift     |  4 ++
 .../Features/Develop/LensCorrectionPart.swift      |  2 +
 .../Sources/Features/Develop/PadDevelopPage.swift  |  8 ++++
 .../Sources/Features/FilmEdge/FilmEdgeFlow.swift   |  4 ++
 .../Sources/Features/Frame/CropScreen.swift        |  2 +
 .../Sources/Features/Import/ImportService.swift    |  7 ++-
 .../Sources/Features/Layers/LayerRules.swift       |  8 +++-
 .../Sources/Mac/Export/MacExportRun.swift          | 11 +++--
 .../Sources/Services/ExportService.swift           | 26 +++++++++--
 .../Sources/Services/OpenFrameSession.swift        |  4 ++
 app/SpektraLab/gen_project.py                      | 51 +++++++++++++++-------
 20 files changed, 185 insertions(+), 35 deletions(-)
```

The final logs are `.build/m2/debug.log`, `.build/m2/release.log`, `.build/m2/tests-final.log` and `.build/m2/upstream-selftest-final.log`. Signature and binary checks are in `.build/m2/Debug-signature.log` and `.build/m2/Release-signature.log`. Under `.build/m2/evidence/` the suite retains the rendered Nikon TIFF, its captured manifest, result and revision, plus the overwritten TIFF containing the nested Camera Raw marker. Paths inside captured JSON refer to the original test invocation. The test cleans that working directory.
