import Foundation

enum SnapNameError: Error, CustomStringConvertible {
    case unreadableImage(URL)
    case metadataWriteFailed(URL)

    var description: String {
        switch self {
        case .unreadableImage(let url):
            return "unreadable image: \(url.path)"
        case .metadataWriteFailed(let url):
            return "metadata write failed: \(url.path)"
        }
    }
}
