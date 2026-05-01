import Foundation
import ImageIO
import UniformTypeIdentifiers

enum MetadataWriter {
    static func write(description: String, title: String, to url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw SnapNameError.unreadableImage(url)
        }

        let type = CGImageSourceGetType(source) ?? UTType.png.identifier as CFString
        let count = CGImageSourceGetCount(source)
        let temporaryURL = url
            .deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).snapname-\(UUID().uuidString)")

        defer {
            try? FileManager.default.removeItem(at: temporaryURL)
        }

        guard let destination = CGImageDestinationCreateWithURL(temporaryURL as CFURL, type, count, nil) else {
            throw SnapNameError.metadataWriteFailed(url)
        }

        for index in 0..<count {
            let original = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] ?? [:]
            let properties = index == 0
                ? mergedProperties(original, description: description, title: title)
                : original
            CGImageDestinationAddImageFromSource(destination, source, index, properties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw SnapNameError.metadataWriteFailed(url)
        }

        _ = try FileManager.default.replaceItemAt(
            url,
            withItemAt: temporaryURL,
            backupItemName: nil,
            options: []
        )
    }

    private static func mergedProperties(_ original: [String: Any], description: String, title: String) -> [String: Any] {
        var updated = original

        var png = updated[kCGImagePropertyPNGDictionary as String] as? [String: Any] ?? [:]
        png[kCGImagePropertyPNGDescription as String] = description
        png[kCGImagePropertyPNGComment as String] = description
        updated[kCGImagePropertyPNGDictionary as String] = png

        var tiff = updated[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        tiff[kCGImagePropertyTIFFImageDescription as String] = description
        tiff[kCGImagePropertyTIFFDocumentName as String] = title
        updated[kCGImagePropertyTIFFDictionary as String] = tiff

        var exif = updated[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        exif[kCGImagePropertyExifUserComment as String] = description
        updated[kCGImagePropertyExifDictionary as String] = exif

        var iptc = updated[kCGImagePropertyIPTCDictionary as String] as? [String: Any] ?? [:]
        iptc[kCGImagePropertyIPTCCaptionAbstract as String] = description
        iptc[kCGImagePropertyIPTCObjectName as String] = title
        updated[kCGImagePropertyIPTCDictionary as String] = iptc

        return updated
    }
}
