import Foundation

enum FileNamer {
    static func slug(from text: String) -> String {
        let line = text.components(separatedBy: .newlines).first ?? text
        let folded = line
            .lowercased()
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
        let separated = folded.replacingOccurrences(
            of: #"[^a-z0-9]+"#,
            with: "-",
            options: .regularExpression
        )
        let words = separated
            .split(separator: "-")
            .filter { !$0.isEmpty }
            .prefix(10)

        let slug = words.joined(separator: "-")
        return slug.isEmpty ? "screenshot" : slug
    }

    static func uniqueURL(for slug: String, fileExtension: String, in directory: URL) -> URL {
        let ext = fileExtension.isEmpty ? "png" : fileExtension.lowercased()
        let fileManager = FileManager.default
        var index = 1

        while true {
            let suffix = index == 1 ? "" : "-\(index)"
            let candidate = directory.appendingPathComponent("\(slug)\(suffix).\(ext)")
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }
}
