// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

@main
struct ManifestCheck {
    static func main() {
        // M2 intentionally groups item-level validation failures under one error.
        let itemError = "Invalid source, revision, date or write mode for 1"
        let rejections = [
            "wrong-result": "Invalid session manifest",
            "duplicate-key": "Invalid session manifest",
            "missing-revision": itemError,
            "bad-date": itemError,
            "missing-overwrite": itemError,
            "bad-extension": "Conflicting TIFF paths",
        ]
        for argument in CommandLine.arguments.dropFirst() {
            let url = URL(fileURLWithPath: argument)
            let directory = url.deletingLastPathComponent()
            let reedit = directory.lastPathComponent == "valid-reedit"
            let develop = directory.deletingLastPathComponent().lastPathComponent == "valid"
            let name = develop ? "valid-develop" : directory.lastPathComponent
            var id: UUID?
            do {
                let manifest = try LightroomSessionManifest.read(url, sessionId: &id)
                guard develop || reedit, id == manifest.sessionId, manifest.items.count == 1,
                      let item = manifest.items.first, item.dateTimeOriginal == "2020-03-04T05:06:07+05:30",
                      manifest.mode == (reedit ? "re_edit" : "develop"),
                      item.defaultWriteMode == (reedit ? .overwrite : .newVersion),
                      (item.revision != nil) == reedit else {
                    fputs("Unexpected successful decode in " + name + "\n", stderr)
                    exit(1)
                }
            } catch {
                guard let expected = rejections[name], error.localizedDescription.contains(expected) else {
                    fputs("Unexpected Swift rejection in " + name + ": " + error.localizedDescription + "\n", stderr)
                    exit(1)
                }
            }
            print("Swift manifest check passed: " + name)
        }
    }
}
