<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/header-en-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/header-en-light.svg">
    <img src="docs/assets/header-en-light.svg" width="724" alt="Spectral Film Bridge · Lightroom Classic darkroom bridge for SpektraLab">
  </picture>
</p>

<p align="center">English · <a href="README_CN.md">简体中文</a></p>

Spectral Film Bridge is an independent bridge for Adobe Lightroom Classic. It develops the original RAW in a separate Metal-powered darkroom. The upstream SpektraLab engine uses the spektrafilm physical model to simulate film exposure and paper printing at 81 wavelengths spaced 5 nm apart. The engine uses measured film and paper profiles from spektrafilm and additional film stocks that SpektraLab digitized from manufacturers’ published data sheets.

<p align="center"><img src="docs/images/lrc-bridge-darkroom.png" width="840" alt="Aurora print preview and film controls in the bridge darkroom"></p>
<p align="center"><em>The bridge darkroom: an aurora frame on Portra 400, printed on Portra Endura.</em></p>

## What comes back

| Stage | Result |
| --- | --- |
| Source | The bridge decodes the original RAW independently of Lightroom Develop settings. It rejects offline originals and Smart Preview-only selections. |
| Calculation | Light passes through the film and paper model at 81 wavelengths in 5 nm steps. |
| File | A full-resolution, 16-bit ROMM RGB (ProPhoto RGB) TIFF with lossless ZIP/Deflate compression. |
| Catalog | Lightroom stacks the new TIFF above its source and copies the star rating, color label and hierarchical keywords. |

Each TIFF records its recipe revision. **Re-edit** resumes from that revision and defaults to **New Stacked Version**. **Overwrite Existing TIFF** requires matching pixel dimensions. Virtual copies have independent recipe keys, and filenames can use either Unicode NFC or NFD.

## Build and install

**Apple Silicon only (`arm64`), macOS 14+.** Building requires Xcode 27, the Metal toolchain and Python 3. If the Metal compiler is missing, run `xcodebuild -downloadComponent MetalToolchain`. The round trip was tested on an M4 Mac with Adobe Lightroom Classic 15.2.

1. **Clone the repository and its submodule.**

   ```sh
   git clone --recursive https://github.com/Tianming-Liu/spectral-film-simulation-lrc.git && cd spectral-film-simulation-lrc
   ```

2. **Build the release bridge.**

   ```sh
   scripts/build_bridge.sh --release
   ```

3. **Install the app and plug-in.** The final command verifies the deployed Lua plug-in copy.

   ```sh
   mkdir -p "$HOME/Applications"
   ditto "SpektraLab/app/SpektraLab/build/LRBridge/Build/Products/Release-maccatalyst/SpektraLab LR Bridge.app" "$HOME/Applications/SpektraLab LR Bridge.app"
   scripts/install_plugin.sh
   scripts/install_plugin.sh --check
   ```

4. **Enable the plug-in in Lightroom Classic.** Open **File → Plug-in Manager**, enable **Spectral Film Bridge**, and select `~/Applications/SpektraLab LR Bridge.app` in its settings. Reload the plug-in if Lightroom was already open. The bridge has its own bundle ID and recipe store and can coexist with a standalone SpektraLab installation.

## In Lightroom Classic

All three commands appear in the **Library** menu and under **File → Plug-in Extras**. Keep the original RAW online. A Smart Preview alone is insufficient, and Lightroom Develop adjustments do not carry into the darkroom.

The first command, **Open in Spectral Film Bridge...**, routes original RAWs to Develop and marked TIFFs to Re-edit. With both kinds available, choose one group or cancel. The dialog counts eligible photos and lists skipped paths and reasons. The two manual commands follow in the order shown below.

The installer copies the plug-in by default. Use `--link` for a development symlink. Shortcuts are opt-in.

```sh
scripts/install_plugin.sh --link --with-shortcuts
scripts/install_plugin.sh --with-shortcuts --shortcut '@k'
scripts/install_plugin.sh --remove-shortcuts
```

The default is Shift + Command + Y (⇧⌘Y, `$@y`). No shortcut conflicts were found when tested with Lightroom Classic 15.2 on macOS. Use `--shortcut` to choose another binding.

Lightroom Classic 15.2 prefixes the command title with three ASCII spaces. The installer migrates the previous title when its receipt confirms ownership and registers Lightroom in System Settings under App Shortcuts. Removal releases a tool-added listing only when no other app shortcuts remain.

Combine distinct modifiers `^` Control, `~` Option, `$` Shift or `@` Command with a lowercase ASCII letter or digit. The installer records ownership of the exact menu binding in `com.adobe.LightroomClassicCC7`. It preserves unclaimed bindings, including identical ones, and reports conflicts when a binding has changed. Close the system shortcut editor while installing. Restart Lightroom and check the menu and shortcut in your current module. Removal alone leaves the plug-in installed. Combine removal with `--uninstall` to remove both. Ordinary uninstall keeps the binding.


1. **First print.** Select a RAW and choose **Develop in Spectral Film Bridge (RAW)...**. Pick a film and paper in the neutral-gray darkroom. Enable **Film Edge** for stock markings and perforations, then click **Save to Lightroom**.
2. **Re-edit.** Select a returned TIFF and choose **Re-edit in Spectral Film Bridge...**. Adjust that print’s recipe and save a new stacked version, or overwrite the selected TIFF.
3. **Batch.** Select several RAWs and run the Develop command. Adjust one frame, click **Sync to All…**, choose whether to include exposure, then click **Batch Save to Lightroom**.

In the Metadata panel, select the **Spectral Film Bridge** tagset to see Film, Paper, Film Edge, Recipe Key and Revision.

## Names kept for compatibility

Lightroom’s menus and metadata tagset and the bridge window use **Spectral Film Bridge**. Existing installations and catalogs retain these identifiers.

| Component | Name or identifier |
| --- | --- |
| Bridge app · bundle ID | `SpektraLab LR Bridge.app` · `com.spektralab.mac.lrbridge` |
| Activity Monitor process | **SpektraLab LR Bridge** |
| Plug-in folder · toolkit ID | `SpektraLRBridge.lrplugin` · `com.spektralab.lrbridge` |
| TIFF filename suffix | `-spektra.tif` |

## Lightroom Classic 15.2 & known limitations

Overwriting a TIFF requires matching pixel dimensions and immediately updates the file on disk and its Revision. The Library thumbnail can still show the previous print in Lightroom Classic 15.2. Select the TIFF and choose **Library → Previews → Build Standard-Sized Previews**, or restart Lightroom Classic. For this reason, **New Stacked Version** is the default. The bridge runs only on Apple Silicon Macs.

## Repository and tests

The outer repository (`main`) contains the Lua plug-in, installer and tests. The `SpektraLab` submodule pins a commit from `feat/lr-bridge`. The plug-in updates the catalog while the bridge renders TIFFs and saves recipe revisions. Request and result formats are documented in the [session protocol](docs/session-protocol.md).

You can skip these tests when building and using the plug-in.

```sh
scripts/test_plugin.sh
scripts/build_bridge.sh
python3 scripts/test_bridge.py
scripts/test_plugin.sh --contract
```

The first command checks the Lua 5.1 plug-in, the Swift session-manifest reader and installer scenarios. The remaining commands build the Debug bridge, exercise it in a temporary home directory and verify the Lua-to-bridge contract. The bridge test downloads and verifies the Nikon fixture used by the contract test.

## Credits and license

Thank you to [JamesQiu2005/SpektraLab](https://github.com/JamesQiu2005/SpektraLab) for the C++20/Metal GPU engine, film controls, Film Edge rendering and desktop darkroom framework.

Thank you to Andrea Volpato for the 81-wavelength physical model, measured film and paper profiles, and print and scan models in [andreavolpato/spektrafilm](https://github.com/andreavolpato/spektrafilm).

The Lightroom plug-in and the SpektraLab engine are licensed under **GPL-3.0-or-later**. The spektrafilm characterization data and derived LUTs are licensed under **CC BY-SA 4.0**. See [LICENSE](LICENSE) and the [SpektraLab notice](https://github.com/Tianming-Liu/SpektraLab/blob/c626afbb4b9f92d616ead01f9493a0648823a57b/license/NOTICE.md).

Spectral Film Bridge uses its own name and icon. It is independent of Adobe and the SpektraLab trademark holders and is neither affiliated with nor endorsed by them. Adobe, Lightroom and SpektraLab are trademarks of their respective holders.
