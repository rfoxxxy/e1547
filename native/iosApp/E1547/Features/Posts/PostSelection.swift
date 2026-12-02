import Foundation

/// Selection belongs to the loaded list, independently of the viewer's page.
struct PostSelection {
    private(set) var isActive = false
    private(set) var ids: Set<Int64> = []

    mutating func begin(with id: Int64? = nil) {
        isActive = true
        if let id { ids.insert(id) }
    }
    mutating func toggle(_ id: Int64) {
        isActive = true
        if !ids.insert(id).inserted { ids.remove(id) }
    }
    mutating func selectAll(_ posts: [Post]) {
        isActive = true
        ids = Set(posts.map(\.id))
    }
    func allSelected(in posts: [Post]) -> Bool {
        !posts.isEmpty && posts.allSatisfy { ids.contains($0.id) }
    }
    mutating func toggleAll(_ posts: [Post]) {
        if allSelected(in: posts) { ids = []; isActive = true }
        else { selectAll(posts) }
    }
    mutating func retainVisible(_ posts: [Post]) {
        ids.formIntersection(posts.map(\.id))
    }
    mutating func clear() { ids = []; isActive = false }
    func posts(from visible: [Post]) -> [Post] { visible.filter { ids.contains($0.id) } }

    /// A mixed batch only adds missing favorites. An entirely favorited batch
    /// removes them; never invert each post independently.
    func favoriteBatch(from visible: [Post]) -> (remove: Bool, posts: [Post]) {
        let selected = posts(from: visible)
        let remove = !selected.isEmpty && selected.allSatisfy(\.favorited)
        return (remove, remove ? selected : selected.filter { !$0.favorited })
    }
}
