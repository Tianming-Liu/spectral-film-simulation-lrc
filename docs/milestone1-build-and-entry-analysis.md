# SpektraLab on Mac Catalyst and the Lightroom round trip

Reviewed upstream commit `7c3196a7210d404bb17e4563a4edc4b8acbe1578`. Source references below are relative to `SpektraLab/app/SpektraLab/` unless prefixed with the repository name.

## Reproducing the build

On 2026-12-09 the host reported macOS 27.2.1 (26B131), arm64 Apple M5, Xcode 27.2 (27B52), Python 3.14.6. The recursive clone exited 0 and `git submodule status` was empty. Homebrew installed CMake 4.5.1. The Catalyst script uses clang++, libtool, lipo, rsync and the Metal compiler directly. The project generator imports Python standard-library modules (`gen_project.py:50`); this build required neither xcodegen nor pip installations.

From the outer workspace, the commands below build the engine before generating the project. The generator tests for both the static library and metallib at `gen_project.py:166` and conditionally enables SPK_ENGINE at line 381. Generating too early can produce a successful app without the engine.

```bash
git clone --recurse-submodules https://github.com/JamesQiu2005/SpektraLab.git SpektraLab
HOMEBREW_NO_AUTO_UPDATE=1 brew install cmake
mkdir -p .build/m1
xcodebuild -downloadComponent MetalToolchain -exportPath "$PWD/.build/m1"
cd SpektraLab/app/SpektraLab
tools/build_engine_mac.sh
python3 gen_project.py
xcodebuild -project SpektraLab.xcodeproj -scheme SpektraLab -configuration Debug \
  -destination 'platform=macOS,variant=Mac Catalyst,arch=arm64' -derivedDataPath build/DerivedData build
xcodebuild -project SpektraLab.xcodeproj -scheme SpektraLab -configuration Release \
  -destination 'platform=macOS,variant=Mac Catalyst,arch=arm64' -derivedDataPath build/DerivedData ARCHS=arm64 build
```

`SpektraLab/README.md:51` documents the Xcode component. On this machine `xcrun -f metal` originally found a stub. The first engine build exited 1 after 11.08 s at shader compilation. Xcode reported the matching component uninstalled. Its download exited 0, installed Apple’s managed asset and exported a copy under `.build/m1`. Subsequent `xcrun metal --version` returned 32023.922. The dependency installs write to their normal Homebrew and Apple-managed locations.

| Step | Exit | Wall time | Output under `SpektraLab/app/SpektraLab/` |
|---|---:|---:|---|
| Catalyst engine and shaders | 0 | 16.15 s | `build/engine-macosx/libspektralab_engine.a` and `build/engine-macosx/EngineResources/` |
| Python project generator | 0 | 0.07 s | `SpektraLab.xcodeproj`, 469 sources, engine enabled |
| Debug, arm64 | 0 | 60.65 s | `build/DerivedData/Build/Products/Debug-maccatalyst/SpektraLab.app` |
| Release, arm64 | 0 | 156.77 s | `build/DerivedData/Build/Products/Release-maccatalyst/SpektraLab.app` |

`lipo -archs` reported x86_64 and arm64 for the engine. The 37 MiB resource directory includes `spektralab.metallib`, `spektralab.metalar` (72 native M5 pipelines), profile JSON and constants. Both app executables were arm64. Both passed `codesign --verify --deep --strict`, contained spklib-host and spkraw-host and had an EngineResources directory identical to the engine output. Neither signature carries the app-sandbox entitlement. Debug carries get-task-allow. Only Debug was GUI-tested.

Both builds succeeded with upstream warnings. The engine logs C-linkage warnings at `SpektraLab/engine/src/pipeline/engine.cpp:2243` and `:2397`; the app logs concurrency diagnostics at `Sources/Engine/MaskOverlay.swift:123` and `Sources/Services/LibraryPersistence.swift:235`, among others. Debug also logs a missing Swift library search directory inside the Metal toolchain. The build logs and wall times from `/usr/bin/time -p` are in the outer workspace’s `.build/m1/{engine-retry,project,debug,release}.log`. No build fixes were needed. After generation and both builds, `git status --short` was empty and `git diff --exit-code` returned 0.

## Runtime evidence

- `tools/selftest.sh --only export_selftest,crop_selftest` exited 0 in 11.91 s from the app directory. Export passed 1,291 checks including ImageIO pixel, profile and metadata readback (`tools/export_selftest.swift:860`). Crop passed 137. Four Leica Q3 fixture files were unavailable; their numeric cases ran.
- The upstream synthetic Metal smoke driver ran against the actual Catalyst archive and resource directory. The standard `tools/engine_smoke.sh:28` targets a separate macOS dylib, so the equivalent static-link command below includes Accelerate from the app's link flags (`gen_project.py:378`). An initial probe without Accelerate failed to link vImage. The final link exited 0 in 9.33 s. The driver exited 0 in 0.68 s with safe math and matching live-first and full-frame digests `23989e22c9b17915` on a 512 × 384 synthetic input.

```bash
# From SpektraLab/app/SpektraLab, using zsh or bash
M1="$PWD/../../../.build/m1"
xcrun swiftc -target arm64-apple-ios17.0-macabi -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -parse-as-library -import-objc-header ../../engine/include/spektralab/spk_engine.h -I ../../engine/include \
  -O tools/engine_smoke.swift Sources/Model/{Format,Localization,FilmParams,CurveMath}.swift \
  build/engine-macosx/libspektralab_engine.a -lc++ -framework Metal -framework CoreText \
  -framework CoreGraphics -framework Foundation -framework Accelerate -o "$M1/smoke"
"$M1/smoke" build/engine-macosx/EngineResources 512 384
```

The Debug app launched twice using the upstream test’s uniquely identified, re-signed copy of the workspace build. The harness set CFFIXED_USER_HOME and a fresh defaults suite and used its bundled JPEG. Its second launch passed the stopped-batch restart test. No installed application or personal catalog was launched or used by these tests. Commands from the app directory:

```bash
M1="$(cd ../../../.build/m1 && pwd)"
mkdir -p "$M1/tmp"
TMPDIR="$M1/tmp" tools/export_preview_check.sh \
  --app "$PWD/build/DerivedData/Build/Products/Debug-maccatalyst/SpektraLab.app" --out "$M1/export-preview"
tiffutil -info "$M1/export-preview/run/size-S3.tif"
```

**The integrated export-preview test exited 1 in 34.13 s.** Of 38 assertions, four failed: the sRGB JPEG preview measured −0.468 stop versus the saved JPEG (allowed ±0.12) and a mean absolute difference of 9.30 code values (allowed 6), both before pressing Export and after completion. See `Sources/Mac/Export/MacExportPreviewCheck.swift:142`, `:179` and `:237`. A fresh isolated run with output directory `$M1/export-repeat` reproduced all four values, exited 1 in 35.22 s and passed the restart check again. The cause remains open. Five format/size cases wrote files. The test’s TIFF was 1024 × 683, 240 PPI, unsigned 16-bit RGB, sRGB with LZW compression, independently read by tiffutil. The RAW fixture suite was unavailable. Full RAW → Film Edge + Date Back + Crop → ProPhoto TIFF and LrC re-import remain integration acceptance cases. The complete report, screenshots and emitted sample files are under `.build/m1/export-preview/run/` in the outer workspace.

## Launch and data ownership

- `Sources/App/SpektraLabApp.swift:14` dispatches first-argument `cli` or `mcp` before UIKit. All other arguments enter the app. `SpektraLabApp.swift:25` initializes one AppServices model for the window group. An upstream launch with only `--lr-session file` therefore enters normal startup. Parse and validate the manifest before constructing the model. A missing or invalid manifest in session mode must terminate that launch.
- `Sources/App/AppServices.swift:363` defaults to the real library. Demo mode disables the real engine at line 97. At line 266 real-library startup loads persisted frames, adopts orphans and tidies storage. Split real rendering from use of the personal library. Inject per-session roots for originals, previews, masks, history, export scratch and settings. `Sources/Features/Import/ImportService.swift:58` derives the current root from Application Support and bundle ID. `Sources/Mac/Library/CatalogSourcesStore.swift:102` locates the registry, and lines 115 and 147 load and reopen the last source, which may be an external catalog. A separate defaults suite alone cannot isolate this. `tools/check_app.sh:6` also explains the standard-defaults users.
- `Sources/Agent/AgentClient.swift:23` dispatches the client protocol. `Sources/Agent/AgentWire.swift:23` computes the socket from bundle ID, temp directory and optional fixed home. Line 157 connects to the listener or opens the app hidden. `Sources/App/AppServices.swift:456` starts the server on a normal real launch. An answering socket causes the second listener to decline (`Sources/Agent/AgentServer.swift:42`), and agent commands require the user’s agent-access setting (`Sources/Agent/AgentExecutor.swift:69`). The installed app's Info.plist identifies it as `com.spektralab.mac`; the no-team build defaults to `com.spektralab.mac.local` (`gen_project.py:175`). Reusing the installed identity/home risks reaching its listener and reopening its data. A new process alone does not isolate storage.
- `Sources/Mac/Library/LibraryHost.swift:68` resolves the bundled spklib-host (or environment override), line 79 selects the default Libraries store, and line 134 launches a child with `--store` and private pipes. The collision is shared files and catalog ownership. Proposed design: dedicated bridge bundle ID launched by explicit app URL, session-scoped model, no registry startup or agent listener. The exact-photo path can bypass spklib-host. If catalog-backed operations are required, supply a private store **and** private documents. Decide whether simultaneous sessions use separate processes or are explicitly queued. Global browser, engine and settings state makes concurrent windows in one process a larger change.

## The session window

- `Sources/App/RootView.swift:91` selects MainWindowLayout. Its sheet/cover and scene lifecycle at lines 18 and 73 are reusable. `Sources/Mac/LibraryUI/MainWindowLayout.swift:168` reads all store images, line 187 adds a trailing browser, and line 198 accepts Finder drops. At line 497 the grid exposes Light Table, pairing and removal. Add a session root above this layout, with an ordered manifest-ID-to-frame-ID map and a horizontal bottom strip. Scope menu commands (`Sources/App/SpektraLabApp.swift:32`), keyboard navigation, imports and selection to that mode.
- `Sources/Features/Import/ImportService.swift:593` adopts specific file URLs and variants in place. Use it with the isolated FrameCatalog, preserve manifest order, and explicitly report every unreadable entry. The normal copy-in at line 260 and recursive folder linking at line 323 change the selection semantics. Key strip and results by Lightroom photo/variant identity so two virtual copies sharing one RAW can keep independent edits.
- `Sources/App/AppServices.swift:682` returns the shared per-frame OpenFrameSession for Develop and Film Edge. `Sources/Services/OpenFrameSession.swift:449` enters the session, line 1054 commits, line 1108 updates the frame edit and line 1412 closes it. Use the ordinary page lifecycle on strip selection; retain the session catalog across switches. `Sources/App/Routes.swift:18` opens Develop, while line 45 maps source Crop, finished Crop and FilmEdgeFlow; `Sources/App/AppRouter.swift:167` handles inline cropping. For Sync to All reuse group-aware paste (`Sources/Model/SettingsClipboard.swift:326`), which accounts for target aspect and camera-specific settings. Define which groups sync and preserve per-frame seeds and framing as intended.

## Saving and re-editing

- Use an explicit `ExportRecipe(format: .tiff, size: .full, colour: .proPhoto, destination: .files)`. `Sources/Model/ExportRecipe.swift:45` specifies 16 bits per component, line 99 names the space and line 218 supplies the stock TIFF recipe. The caller passes one ID or the manifest's ordered array to `Sources/Services/ExportService.swift:256`. The service plans from each frame's edit, supports a preview fallback and applies a device ceiling (line 184), creates a temporary batch folder (line 282), prepares a per-frame export order with source metadata (line 422) and awaits each job (line 446). Reject missing RAWs and surface any cap before promising full resolution. Use the one-batch guard in `Sources/Mac/Export/MacExportRun.swift:134` because ExportService.start stops the preceding batch. Snapshot edits or hold editing while saving. For every manifest ID verify a written URL, handle partial failures and atomically publish each output before publishing its result. Starting another batch discards its predecessor's temporary files. The existing Mac destination writer stages a hidden sibling and renames exclusively with collision suffixes (`Sources/Mac/Export/MacExportRun.swift:269`). Reuse it for new versions and implement an explicit atomic replacement path for authorized overwrite.
- Film Edge and Date Back belong to FrameEdit. `Sources/Engine/EngineWire.swift:109` resolves stock and date text using the frame, line 152 selects host cut geometry and lines 201–205 serialize overscan and date imprint into the engine wire. Enable film processing and the requested edge/date settings, resolve gate framing and keep EXIF date or custom text available. A source/gate crop and a crop of the finished border have distinct effects (`Sources/Model/FrameEdit.swift:464`, `Sources/Services/ExportService.swift:196`, `Sources/Engine/EngineHost.swift:1080`). Use the same edit and crop stage as the preview.
- `Sources/Engine/EngineHost.swift:1048` selects target and depth; `Sources/Engine/OutputTransform.swift:62` uses ROMM RGB for ProPhoto. Line 153 builds the tagged CGImage. EngineHost calls ExportWriter at line 1120. `Sources/Engine/ExportWriter.swift:149` validates depth, line 183 sets TIFF compression **5 (LZW)**, line 239 checks encoded depth and line 327 selectively carries source metadata. The plan requires ZIP/Deflate. Test encoder support and inspect the actual TIFF compression tag, embedded ICC, 16-bit pixels, orientation, EXIF and border/date/crop on the same real fixture before accepting that requirement.
- `Sources/Model/FrameEdit.swift:440` implements Codable schema 5, with stable keys at line 615, backward-compatible decoding at 629 and encoding at 660. Persist JSONEncoder's complete edit per version under a durable opaque recipeKey, in an envelope with source identity, bridge schema, engine/profile revision and external asset references. Decode with JSONDecoder on reopen, validate schema and dependencies, restore to the adopted frame before entering Develop. Handle unknown newer schemas before decoding and rewriting; several optional fields have permissive fallbacks at lines 648–652. The source contains no recipeKey lookup. A saved ExportRecipe describes the file format and size. Persist or explicitly reject dependencies on custom LUTs, mask images, watermarks and global body-seed/crop settings for reproducible re-edit. Keep previous recipes for versioned saves and use staged replacement of an existing derivative so a failed render preserves it.
- The local app uses an unsandboxed file model (`Sources/Features/Import/ImportService.swift:60`); security-scoped bookmark handling exists at line 69. A Lightroom-provided path alone grants no sandbox extension. Verify access on protected/removable volumes and separately validate RAW read and TIFF destination write. Review distribution signing, helper signatures and entitlements under the final bundle ID. The generated project signs bundled helpers at `gen_project.py:278` and uses ad-hoc signing without a team at line 393. The user-script build setting at line 301 governs Xcode build phases.
