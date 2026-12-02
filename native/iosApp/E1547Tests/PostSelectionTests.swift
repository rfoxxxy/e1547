import XCTest
@testable import E1547

final class PostSelectionTests: XCTestCase {
    func testSelectionKeepsLoadedOrderAndDropsHiddenOrRemovedPosts() {
        let posts = [post(30), post(10), post(20)]
        var selection = PostSelection()
        selection.begin(with: 10); selection.toggle(30)
        XCTAssertEqual(selection.posts(from: posts).map(\.id), [30, 10])
        selection.retainVisible([posts[1], posts[2]])
        XCTAssertEqual(selection.ids, [10])
    }
    func testSelectAllOnlyUsesProvidedVisibleLoadedPosts() {
        var selection = PostSelection()
        selection.begin(with: 999)
        selection.selectAll([post(2), post(4)])
        XCTAssertEqual(selection.ids, [2, 4])
        selection.toggle(2); selection.toggle(4)
        XCTAssertTrue(selection.isActive)
        XCTAssertTrue(selection.ids.isEmpty)
        selection.clear()
        XCTAssertFalse(selection.isActive)
    }
    func testMixedFavoritesOnlyAddsMissingAndAllFavoritesRemoves() {
        var first = post(1), second = post(2)
        first.favorited = true
        var selection = PostSelection()
        selection.selectAll([first, second])
        let mixed = selection.favoriteBatch(from: [first, second])
        XCTAssertFalse(mixed.remove)
        XCTAssertEqual(mixed.posts.map(\.id), [2])
        second.favorited = true
        let all = selection.favoriteBatch(from: [first, second])
        XCTAssertTrue(all.remove)
        XCTAssertEqual(all.posts.map(\.id), [1, 2])
    }
    func testRemovedSelectionCannotProduceAStaleFavoriteMutation() {
        var selection = PostSelection()
        selection.begin(with: 9)
        let batch = selection.favoriteBatch(from: [post(10)])
        XCTAssertFalse(batch.remove)
        XCTAssertTrue(batch.posts.isEmpty)
        selection.clear()
        XCTAssertTrue(selection.posts(from: [post(9)]).isEmpty)
    }
    func testToggleAllDeselectsTheCurrentSetAndKeepsSelectionModeActive() {
        let visible = [post(2), post(4)]
        var selection = PostSelection()
        selection.begin(with: 2)
        XCTAssertFalse(selection.allSelected(in: visible))
        selection.toggleAll(visible)
        XCTAssertEqual(selection.ids, [2, 4])
        XCTAssertTrue(selection.allSelected(in: visible))
        selection.toggleAll(visible)
        XCTAssertTrue(selection.ids.isEmpty)
        XCTAssertTrue(selection.isActive)
        XCTAssertFalse(selection.allSelected(in: visible))
        XCTAssertFalse(selection.allSelected(in: []))
    }
    func testToggleAllUsesNewlyAvailablePostsAndDropsStaleSelection() {
        var selection = PostSelection()
        selection.selectAll([post(2), post(4)])
        let expanded = [post(2), post(4), post(6)]
        XCTAssertFalse(selection.allSelected(in: expanded))
        selection.toggleAll(expanded)
        XCTAssertEqual(selection.ids, [2, 4, 6])
        selection.retainVisible([post(4), post(6)])
        XCTAssertTrue(selection.allSelected(in: [post(4), post(6)]))
        selection.toggleAll([post(4), post(6)])
        XCTAssertTrue(selection.ids.isEmpty)
        selection.begin(with: 999)
        selection.toggleAll([post(2)])
        XCTAssertEqual(selection.ids, [2])
    }
    private func post(_ id: Int64) -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }

}
