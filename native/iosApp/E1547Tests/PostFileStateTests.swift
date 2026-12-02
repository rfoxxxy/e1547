import XCTest
@testable import E1547

/// Reference `postFileIcon` (ca238f02), as the Android port pins it.
@MainActor final class PostFileStateTests: XCTestCase {
    private func post(file: String? = "https://static.invalid/1.jpg", preview: String?? = .none,
                      deleted: Bool = false, fileExtension: String = "jpg") -> Post {
        let preview = preview ?? file
        var post = Post(id: 1, previewURL: preview.flatMap(URL.init(string:)), fileURL: file.flatMap(URL.init(string:)), mediaVariants: [])
        post.sampleURL = preview.flatMap(URL.init(string:)); post.isDeleted = deleted; post.fileExtension = fileExtension
        return post
    }

    func testDeletedLockedUnavailableAndUnsupportedFilesShowAnIcon() {
        XCTAssertEqual(PostFileState.of(post(deleted: true), signedOut: false), .deleted)
        XCTAssertEqual(PostFileState.of(post(file: nil, deleted: true), signedOut: true), .deleted, "Deleted wins over a missing file")
        XCTAssertEqual(PostFileState.of(post(file: nil), signedOut: true), .locked, "Signed out, a missing file is locked behind sign-in")
        XCTAssertEqual(PostFileState.of(post(file: nil), signedOut: false), .unavailable)
        XCTAssertEqual(PostFileState.of(post(preview: .some(nil)), signedOut: false), .unavailable,
                       "A file without any displayable image is unavailable")
        XCTAssertEqual(PostFileState.of(post(fileExtension: "swf"), signedOut: false), .unsupported)
        XCTAssertEqual(PostFileState.of(post(fileExtension: "SWF"), signedOut: true), .unsupported)
    }

    func testADisplayableFileHasNoIcon() {
        XCTAssertNil(PostFileState.of(post(), signedOut: true))
        XCTAssertNil(PostFileState.of(post(fileExtension: "webm"), signedOut: false))
        XCTAssertNil(PostFileState.of(post(fileExtension: ""), signedOut: false), "An unknown extension stays displayable")
    }

    func testEachStateHasItsOwnIcon() {
        let states: [PostFileState] = [.deleted, .locked, .unavailable, .unsupported]
        XCTAssertEqual(Set(states.map(\.symbol)).count, states.count)
        XCTAssertEqual(PostFileState.locked.symbol, "lock")
        XCTAssertEqual(PostFileState.deleted.symbol, "trash")
    }
}
