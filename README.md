English | [简体中文](README_CN.md)

<p align="center"><img src="docs/images/lrc-bridge-darkroom.png" alt="Two RAW files in the bridge darkroom, with an aurora preview on Portra 400 and Portra Endura paper"></p>

# Spectral Film Simulation for Lightroom Classic

A physically based spectral film simulation plug-in for Adobe Lightroom Classic. A separate SpektraLab Metal GPU bridge traces light through film and paper at 81 wavelengths using measured stock profiles and manufacturers’ data sheets. This models how a print forms beyond what a conventional 3D LUT or preset describes.

## The round trip

- **Image and catalog.** Develop from the original RAW and return a full-resolution, 16-bit ROMM RGB (ProPhoto RGB) TIFF with lossless ZIP/Deflate compression. Lightroom stacks each new TIFF above its source and carries over the star rating, color label and hierarchical keywords.
- **Recipes and versions.** Each TIFF records its own recipe revision. Re-edit an earlier print to branch from that revision, create a new stacked version by default, or overwrite the selected TIFF. The **Spectral Film Simulation** metadata panel shows Film, Paper, Film Edge, Recipe Key and Revision.
- **Film and batch controls.** Choose a film and paper in a neutral darkroom styled for Lightroom Classic. Film Edge adds stock markings and perforations. Sync settings across selected originals, then save the batch together.
- **Source identity.** Virtual copies have independent recipe keys even when they share a RAW. The bridge handles both composed and decomposed Unicode filenames (NFC/NFD).

## Build and install

The bridge supports Apple Silicon Macs (`arm64`) running macOS 14 or later. Building requires Xcode 27 or later, its Metal toolchain and Python 3. The round trip was verified on an M4 Mac with Adobe Lightroom Classic 15.2.

Replace `<your-github-username>` with the repository owner. If Xcode needs the Metal compiler, run `xcodebuild -downloadComponent MetalToolchain`.

```sh
git clone --recursive 'https://github.com/<your-github-username>/spectral-film-simulation-lrc.git'
cd spectral-film-simulation-lrc
scripts/build_bridge.sh --release
mkdir -p "$HOME/Applications"
ditto "SpektraLab/app/SpektraLab/build/LRBridge/Build/Products/Release-maccatalyst/SpektraLab LR Bridge.app" "$HOME/Applications/SpektraLab LR Bridge.app"
scripts/install_plugin.sh
scripts/install_plugin.sh --check
```

Open **File → Plug-in Manager**, enable **Spectral Film Simulation**, and use its settings to select `~/Applications/SpektraLab LR Bridge.app`. The bridge has its own application bundle, bundle ID and recipe store, so it can coexist with the standalone `/Applications/SpektraLab.app`.

**Names used during upgrades.** Lightroom menus, the plug-in display name, metadata tagset and bridge window title use **Spectral Film Simulation**. To preserve catalog metadata, preferences and in-place upgrades, the app retains its bundle ID (`com.spektralab.mac.lrbridge`), the plug-in retains its directory (`SpektraLRBridge.lrplugin`) and toolkit ID (`com.spektralab.lrbridge`), and exported TIFF names retain the `-spektra.tif` suffix. In Activity Monitor and the Dock, look for **SpektraLab LR Bridge**.

## Develop, re-edit and batch save

1. **First print.** Select an online RAW and choose **Develop in Spectral Film Simulation (RAW)...** from Lightroom’s plug-in extras. Pick a film and paper, adjust the print and click **Save to Lightroom**.
2. **Re-edit.** Select a returned TIFF and choose **Re-edit in Spectral Film Simulation...**. Keep **New Stacked Version** for another print, or select **Overwrite Existing TIFF** to update the same catalog photo.
3. **Batch.** Select several RAWs and open the Develop command. Adjust one frame, click **Sync to All…**, choose whether to include exposure, then confirm. Click **Batch Save to Lightroom** to render the selected frames.

**Overwrite preview in Lightroom Classic 15.2.** Overwrite updates the TIFF on disk and its Revision metadata immediately. The Library thumbnail can still show the previous render. Select the TIFF and choose **Library → Previews → Build Standard-Sized Previews**, or restart Lightroom Classic. New Stacked Version remains the default.

## Repository and local tests

The outer repository (`main`) contains the Lua plug-in, installer and tests. Its `SpektraLab` submodule pins the bridge code from `feat/lr-bridge`. The plug-in manages catalog updates and the bridge renders TIFFs and publishes recipe revisions. See the [session protocol](docs/session-protocol.md) for the request and result formats.

```sh
scripts/test_plugin.sh
scripts/build_bridge.sh
python3 scripts/test_bridge.py
scripts/test_plugin.sh --contract
```

The first command checks Lua 5.1, the Swift manifest reader and installer scenarios. The remaining commands build the Debug bridge, exercise it in an isolated home and verify the Lua-to-bridge contract. The bridge test fetches and verifies the Nikon fixture used by the contract test.

## Credits and license

[JamesQiu2005/SpektraLab](https://github.com/JamesQiu2005/SpektraLab) supplies the C++20/Metal GPU engine, film controls, Film Edge rendering and desktop darkroom. Andrea Volpato’s [andreavolpato/spektrafilm](https://github.com/andreavolpato/spektrafilm) provides the 81-wavelength physical model, measured film and paper profiles, and print and scan model.

The plug-in code is licensed under GPL-3.0-or-later. See [LICENSE](LICENSE) for the GPL v3 text and the [upstream notice](SpektraLab/LICENSE/NOTICE.md) for asset licenses, including CC BY-SA 4.0 for the spektrafilm profiles and their derivatives.
