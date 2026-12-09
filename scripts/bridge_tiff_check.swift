// Standalone ImageIO witness. "mark" embeds a Camera Raw property in a test TIFF.
import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
// This witness builds alongside the production TIFF and manifest modules.
struct PixelSize: Equatable { let width: Int, height: Int }

@main
struct BridgeTIFFCheck {
    static func main() throws {
        let args = CommandLine.arguments
        let url = URL(fileURLWithPath: args[2])
        if args[1] == "fallback" {
            let stage = url.appendingPathComponent("stage"), target = url.appendingPathComponent("target")
            for code in [EXDEV, ENOTSUP] {
                for fail in [false, true] {
                    try Data("old".utf8).write(to: target)
                    try Data("new".utf8).write(to: stage)
                    var failed = false
                    do {
                        try LightroomTIFF.publish(stage, to: target, replace: { _, _ in errno = code; return -1 }, move: { from, to in
                            if fail && from == stage { throw POSIXError(.EIO) }
                            try FileManager.default.moveItem(at: from, to: to)
                        })
                    } catch { failed = true }
                    let bytes = try Data(contentsOf: target)
                    precondition(failed == fail && bytes == Data((fail ? "old" : "new").utf8))
                }
            }
            print("EXDEV and ENOTSUP fallback publication and injected EIO rollback passed")
            return
        }
        if args[1] == "rehash" {
            var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
            let bytes = try JSONSerialization.data(withJSONObject: obj["frameEdit"]!, options: [.sortedKeys, .withoutEscapingSlashes])
            obj["frameEditSHA256"] = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            try JSONSerialization.data(withJSONObject: obj).write(to: url)
            exit(0)
        }
        let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
        let path = "crs:Exposure2012" as CFString
        if args[1] == "strip" {
            let out = URL(fileURLWithPath: args[3])
            let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, CGImageSourceCreateImageAtIndex(src, 0, nil)!, nil)
            precondition(CGImageDestinationFinalize(dest))
        } else if args[1] == "mark" {
            let packet = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"><crs:MaskGroupBasedCorrections><rdf:Seq><rdf:li rdf:parseType="Resource"><crs:What>Bridge mask witness</crs:What></rdf:li></rdf:Seq></crs:MaskGroupBasedCorrections></rdf:Description></rdf:RDF></x:xmpmeta>
            """
            let meta = CGImageMetadataCreateMutableCopy(CGImageMetadataCreateFromXMPData(Data(packet.utf8) as CFData)!)!
            let ns = "http://ns.adobe.com/camera-raw-settings/1.0/" as CFString
            precondition(CGImageMetadataRegisterNamespaceForPrefix(meta, ns, "crs" as CFString, nil))
            precondition(CGImageMetadataSetValueWithPath(meta, nil, path, "+0.75" as CFString))
            let marked = url.deletingLastPathComponent().appendingPathComponent("marked.tif")
            let dest = CGImageDestinationCreateWithURL(marked as CFURL, UTType.tiff.identifier as CFString, 1, nil)!
            precondition(CGImageDestinationCopyImageSource(dest, src, [kCGImageDestinationMetadata: meta, kCGImageDestinationMergeMetadata: true] as CFDictionary, nil))
            precondition(rename(marked.path, url.path) == 0)
        } else {
            let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil)! as NSDictionary
            let t = p[kCGImagePropertyTIFFDictionary] as! NSDictionary
            let e = p[kCGImagePropertyExifDictionary] as! NSDictionary
            print("width", p[kCGImagePropertyPixelWidth]!, "height", p[kCGImagePropertyPixelHeight]!, "depth", p[kCGImagePropertyDepth]!, "profile", p[kCGImagePropertyProfileName]!, "compression", t[kCGImagePropertyTIFFCompression]!, "orientation", p[kCGImagePropertyOrientation]!, "EXIF", e[kCGImagePropertyExifDateTimeOriginal]!, "offset", e[kCGImagePropertyExifOffsetTimeOriginal] ?? "absent")
            precondition(p[kCGImagePropertyDepth] as? Int == 16 && t[kCGImagePropertyTIFFCompression] as? Int == 8 && p[kCGImagePropertyOrientation] as? Int == 1)
            if args[1] == "read-day" {
                precondition(e[kCGImagePropertyExifDateTimeOriginal] as? String == "2020:03:04 00:30:00")
                precondition(e[kCGImagePropertyExifOffsetTimeOriginal] as? String == "+14:00")
            }
            if args[1] == "read-mark" || url.lastPathComponent == "image-0.tif" {
                precondition(e[kCGImagePropertyExifDateTimeOriginal] as? String == "2020:03:04 05:06:07")
                precondition(e[kCGImagePropertyExifOffsetTimeOriginal] as? String == "+05:30")
            }
            if args[1] == "read-mark" {
                let m = CGImageSourceCopyMetadataAtIndex(src, 0, nil)!
                precondition(CGImageMetadataCopyStringValueWithPath(m, nil, path) as String? == "+0.75")
                let nested = "crs:MaskGroupBasedCorrections[0].What" as CFString
                precondition(CGImageMetadataCopyStringValueWithPath(m, nil, nested) as String? == "Bridge mask witness")
                print("Camera Raw XMP exposure +0.75 and nested mask structure preserved")
            }
        }
    }
}
