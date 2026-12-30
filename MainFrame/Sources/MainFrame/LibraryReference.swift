import Foundation

/// The file name a clip kept as a reference to the photo library is cached under:
/// `<id, base64url>.<part>.<extension>`. It holds everything needed to fetch the file
/// again from Photos, on any device, so nothing else has to be stored or synced.
public struct LibraryReferenceName: Equatable, Sendable {
    /// Which of the library item's resources the file holds.
    public enum Part: String, Sendable {
        case still, movie, video
    }

    /// The item's ID, prefixed with what kind of ID it is ("c" for a cross-device ID).
    public let id: String
    public let part: Part
    public let fileExtension: String

    public init(id: String, part: Part, fileExtension: String) {
        self.id = id
        self.part = part
        self.fileExtension = fileExtension.lowercased()
    }

    /// Base64url, so any character in an ID is safe in a file name.
    public var fileName: String {
        let encoded = Data(id.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return fileExtension.isEmpty ? "\(encoded).\(part.rawValue)" : "\(encoded).\(part.rawValue).\(fileExtension)"
    }

    public init?(fileName: String) {
        let pieces = fileName.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count >= 2, let part = Part(rawValue: String(pieces[1])) else { return nil }
        var base64 = String(pieces[0])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64), let id = String(data: data, encoding: .utf8), !id.isEmpty else { return nil }
        self.init(id: id, part: part, fileExtension: pieces.count > 2 ? pieces[2...].joined(separator: ".") : "")
    }
}
