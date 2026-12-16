# Lightroom Classic round-trip protocol v1

Spectral Film Bridge is the display name of the Lightroom plug-in and macOS bridge. The app bundle is `SpektraLab LR Bridge.app` and its bundle identifier is `com.spektralab.mac.lrbridge`.

The Lightroom plug-in owns the request directory and catalog changes. The bridge reads the original in place, renders the TIFF, and owns recipe revisions. Generate a fresh UUID for `sessionId` and create a fresh plug-in-owned ASCII request directory for each invocation, including retries. Only its manifest path crosses the shell. Put all user-supplied paths in the JSON document. Write UTF-8 JSON to `session.json` by atomic rename before launch. Use absolute, expanded POSIX paths. Keep the request, recipes, originals and outputs outside the bridge's disposable `sessions` directory.

Launch by explicit app path and pass only the manifest path. The plug-in must quote both paths for the shell, wait in a cancellable Lightroom task and read the result even on nonzero exit.

```sh
open -n -W -a "/path/to/SpektraLab LR Bridge.app" --args --lr-session "/path/to/request/session.json"
```

## Request

```json
{
  "version": 1,
  "sessionId": "A70622C3-89BB-4615-BF8A-A112071697A8",
  "mode": "re_edit",
  "recipeStoreDir": "/Users/example/Library/Application Support/SpektraLRBridge/recipes",
  "resultPath": "/path/to/request/result.json",
  "defaultWriteMode": "new_version",
  "items": [{
    "itemId": "selection-1",
    "lrPhotoUuid": "6D54B2D2-9E67-470A-A092-2C198AC0E7A8",
    "recipeKey": "060A3B60-00A3-454A-80ED-A24B18EDCB10",
    "rawPath": "/Volumes/Photos/DSC_0001.NEF",
    "dateTimeOriginal": "2026-12-09T08:35:00+08:00",
    "virtualCopyName": "Warm print",
    "revision": "8219694C-AF19-46FD-8E12-D838E84E681D",
    "existingTiffPath": "/Volumes/Photos/DSC_0001-spektra.tif",
    "newTiffPath": "/Volumes/Photos/DSC_0001-print.tif",
    "defaultWriteMode": "overwrite"
  }]
}
```

- `mode` accepts `develop` or `re_edit`. Every re-edit item supplies the revision recorded on its derivative. New Develop items omit `revision`. Use the source photo's plug-in metadata UUID v4 as `recipeKey`, minted once via `LrUUID.generateUUID()`. Virtual copies have independent keys and may share a source file. The nonempty ordered array must have distinct item IDs and distinct recipe keys.
- `lrPhotoUuid` identifies the Lightroom source. Resolve a derivative back to its source by UUID, with the saved RAW path as fallback. Reject offline originals and smart-preview-only selections in Lightroom. `dateTimeOriginal` is the catalog-adjusted capture instant in ISO 8601, including seconds and a numeric offset or Z, without fractional seconds. Date Back prints the camera wall-clock date and time (the first 19 characters), independent of the offset difference between the camera and the Mac. For example, `2020-03-04T00:30:00+14:00` stamps March 4 when opened in Shanghai. ImageIO preserves readable source EXIF capture time. Only when it is absent does the bridge inject the catalog wall clock and offset. An “Edit Capture Time” change in Lightroom can therefore change the printed Date Back while the TIFF retains its original camera EXIF.
- `virtualCopyName`, `existingTiffPath`, `revision` and both `defaultWriteMode` fields may be absent or null. Write modes are `new_version` and `overwrite`. The item overrides the session default. With neither set, Save creates a new version. Overwrite requires an existing TIFF path. Provide a new-version suggestion for every item. Existing overwrite targets must be distinct. A collision on disk for a new version receives a numbered suffix. Both TIFF target paths must end in .tif or .tiff (case-insensitive). The returned outputPath and the recipe’s output.path may use a different Unicode normalization from the requested path, such as NFD instead of NFC.
- `resultPath` must be byte-identical to the manifest argument’s directory followed by `/result.json`. Use the same Unicode normalization, single slashes, no `..` components and no trailing slash. The process can therefore report malformed requests before decoding them. The Lightroom plug-in should treat an absent result after process termination as an interrupted invocation and re-read the existing TIFF’s size and modification time before retrying an overwrite.

## Exclusive session and scratch

The bridge creates `~/Library/Application Support/SpektraLRBridge/active.lock` with mode 0600, acquires a nonblocking exclusive BSD flock, then writes UTF-8 JSON such as `{"pid":2468,"sessionId":"A70622C3-89BB-4615-BF8A-A112071697A8"}`. The PID is a JSON integer. The plug-in may use the record to give early feedback. An empty or unparsable record means there is no busy indication for the plug-in. Proceed with launch and let the kernel lock decide admission. A dead process releases its lock automatically. Under the lock, the next launch probes a previous PID and replaces the stale record. On clean exit the owner truncates the file before closing its descriptor. **Leave the inode in place.** A losing invocation writes a busy result into its own request directory.

The active scratch directory is `sessions/<uppercase session UUID>/` beneath that support root. The process holding the lock removes UUID-named scratch directories older than seven days on startup and its own scratch on exit. Requests and revisions have separate lifetimes.

## Result

```json
{
  "version": 1,
  "sessionId": "A70622C3-89BB-4615-BF8A-A112071697A8",
  "status": "completed",
  "outputs": [{
    "itemId": "selection-1",
    "recipeKey": "060A3B60-00A3-454A-80ED-A24B18EDCB10",
    "rawPath": "/Volumes/Photos/DSC_0001.NEF",
    "status": "saved",
    "writeMode": "overwrite",
    "outputPath": "/Volumes/Photos/DSC_0001-spektra.tif",
    "revision": "1A73EE19-EA16-41BF-8ED4-E7381D215D49",
    "decoder": "system",
    "summary": {"film":"kodak_portra_400","paper":"kodak_supra_endura","filmEdgeFormat":"135"}
  }]
}
```

`completed` means every item saved. `partial` means some saved. `failed` means validation failed or no item saved. `cancelled` and `busy` also terminate the invocation. The executable exits 0 for completed, partial or cancelled and 1 for failed or busy. A bridge launch without a manifest argument exits 64. Lua consumes the JSON regardless of the exit code reported by `open -W`. Check the integer `version` and compare the returned `sessionId` with the request before accepting any rows. A malformed request with no decodable UUID yields a failed result with `sessionId: null`. A manifest-level failure or busy result has `outputs: []` and may carry a top-level `error`. Cancel before Save has an empty output list. A cancelled result can carry rows when the window closes during Save.

The batch reports in request order. A `failed` or `skipped` row carries `itemId`, `recipeKey`, `rawPath`, and a human-readable `error`. Unavailable or unreadable inputs and incompatible recipes are skipped. A failed row means the bridge did not publish a TIFF for that item. On overwrite the previous TIFF remains in place or is restored. Once the TIFF and immutable revision have been published, the row is `saved`, including when the advisory `latest` update fails. In that case an optional human-readable `warning` explains the pointer failure. Process a saved row with a warning exactly like any other saved row. Import only saved rows, using their actual `outputPath`. The saved row’s writeMode reflects the final choice in the bridge, including a switch to new_version. Optional fields with nil values may be omitted. `decoder` records the selected source decoder after any per-file LibRaw refusal. Film and paper use stock identifiers. Film-edge format is its wire value, or `off`. The bridge serializes `recipeKey` and `revision` as uppercase UUIDs. Compare case-insensitively and store them uppercase in Lightroom. Record `spk_recipeKey`, `spk_sourceUuid` and `spk_revision` on derivatives. Stack only a new version with its source. An overwrite leaves the derivative's Lightroom catalog identity intact.

## Recipe v1

A key's store is `<recipeStoreDir>/<uppercase recipeKey UUID>/`. Each immutable document is named `<uppercase revision UUID>.json`. `latest` contains only the uppercase UUID of the last published revision, in UTF-8, without a trailing newline. A re-edit branches from the chosen TIFF's recorded revision even when `latest` points elsewhere.

| Field | JSON value |
|---|---|
| bridgeSchema | Integer 1 |
| recipeKey, revision, parentRevision | UUID strings. The parent is null for a first revision. |
| createdAt | ISO 8601 UTC timestamp |
| source | Object containing lrPhotoUuid, absolute rawPath, rawSize in bytes, rawMTime in ISO 8601 UTC, nullable virtualCopyName, lrCaptureTime from the manifest |
| app | Object containing version, gitCommit and engineProfileRevision (engine effect versions and build revision) |
| globals | Object containing rawDecoder (system or libraw), integer bodySeed, Boolean cropRemapsFrame and edr (false) |
| frameEditSchema | Integer matching frameEdit.schemaVersion, currently 5 |
| frameEdit | Complete upstream FrameEdit JSON object, including crop, gate framing, film edge, date back, adjustments and inline repair geometry |
| frameEditSHA256 | Lowercase hex SHA-256 of Foundation JSONSerialization of the frameEdit object with sortedKeys and withoutEscapingSlashes, UTF-8, no whitespace or newline |
| assets | Array of objects with kind (lut), name, encoding, sha256 and relative path |
| output | Object containing absolute path, integer width and height, compression (8) and colour (ProPhoto) |

A LUT is stored as canonical .cube text at `assets/<sha256>.cube` relative to the key's folder. The hash names the UTF-8 file bytes. The managed LUT ID in FrameEdit separately identifies the normalized numeric table. Restore verifies both identities, imports into the session's LUT library and restores the encoding. Schema checks precede typed FrameEdit decoding. A newer schema, content loss, checksum failure or asset failure blocks saving the affected item. When recipes disagree on RAW decoder, the session uses the first item's choice and displays a warning.

## Publication and recovery

Save snapshots each edit, renders the original at full resolution and refuses a capped or preview plan. The staged overwrite must match the registered TIFF's dimensions. The bridge stages one TIFF from the rendered scan’s pixels, metadata and EXIF properties, adding the existing TIFF’s non-camera XMP tags, including nested Camera Raw masks. Before replacement it checks the staged image's dimensions, orientation, ZIP compression, component depth, ROMM RGB profile and EXIF capture time and preservation of its offset. The old TIFF stays in place during rendering. On filesystems refusing the replacement rename with EXDEV or ENOTSUP, the bridge parks the old file beside the target and restores it if placing the new file fails. An unsuccessful restoration reports the backup path.

A TIFF, recipe directory and request directory may live on three volumes. Each individual publication is atomic on supported filesystems. A power loss between publications can leave an unreferenced revision or a TIFF whose Lightroom metadata has yet to advance. A failed row has published nothing and carries no output path or revision. If Lightroom cannot import or update a saved row, the plug-in reports that row's outputPath and revision. Only update Lightroom metadata for a saved row.
