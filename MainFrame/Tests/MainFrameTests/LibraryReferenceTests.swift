import Testing
@testable import MainFrame

@Suite struct LibraryReferenceNameTests {
    @Test func roundTripsACloudID() {
        // Real cross-device IDs have colons; base64 can produce + and /.
        let name = LibraryReferenceName(id: "c4AD4D984-E098-4E59-8788-192C801F10DD:001:AYt1Cz60AFGCymdQj+SBxqFj9guj", part: .movie, fileExtension: "MOV")
        let parsed = LibraryReferenceName(fileName: name.fileName)
        #expect(parsed == name)
        #expect(!name.fileName.contains("/") && !name.fileName.contains("+") && !name.fileName.contains("="))
        #expect(name.fileName.hasSuffix(".movie.mov"))
    }

    @Test func eachPartRoundTrips() {
        for part in [LibraryReferenceName.Part.still, .movie, .video] {
            let name = LibraryReferenceName(id: "lABC/123", part: part, fileExtension: "heic")
            #expect(LibraryReferenceName(fileName: name.fileName) == name)
        }
    }

    @Test func rejectsOtherFiles() {
        #expect(LibraryReferenceName(fileName: "6F1A.heic") == nil, "an ordinary media file")
        #expect(LibraryReferenceName(fileName: "") == nil)
    }
}
