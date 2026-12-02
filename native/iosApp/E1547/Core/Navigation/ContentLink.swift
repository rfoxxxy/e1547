import Foundation

struct RouteQuery: Hashable, Sendable {
    var values: [String: String] = [:]
    func hash(into hasher: inout Hasher) {
        for key in values.keys.sorted() { hasher.combine(key); hasher.combine(values[key]) }
    }
}
struct ContentLink: Equatable, Sendable {
    enum Kind: String, Sendable { case post, pool, user, wiki, topic, reply }
    enum Identifier: Equatable, Sendable { case number(Int64), name(String) }
    let kind: Kind
    let identifier: Identifier?
    let query: [String: String]?

    init?(_ value: String) {
        guard let components = URLComponents(string: value) else { return nil }
        var path = components.path
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.first == "", parts.count > 1 else { return nil }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] { query[item.name] = item.value ?? "" }
        let section = parts[1].lowercased()
        let tail = Array(parts.dropFirst(2))
        var kind: Kind?, identifier: Identifier?
        switch section {
        case "posts":
            if tail.isEmpty { kind = .post }
            else if tail.count == 1, let id = Self.number(tail[0]) { kind = .post; identifier = .number(id) }
        case "post":
            if tail.isEmpty { kind = .post }
            else if tail.count >= 2, ["show", "view", "flag"].contains(tail[0].lowercased()),
                    let id = Self.number(tail[1]), tail.count == 2 || (tail.count == 3 && tail[0].lowercased() != "flag") {
                kind = .post; identifier = .number(id)
            }
        case "pools", "pool":
            if tail.isEmpty { kind = .pool }
            else if section == "pools", tail.count == 1, let id = Self.number(tail[0]) { kind = .pool; identifier = .number(id) }
            else if section == "pool", tail.count == 2, tail[0].lowercased() == "show", let id = Self.number(tail[1]) { kind = .pool; identifier = .number(id) }
        case "users", "user":
            if section == "user", tail.isEmpty { kind = .user }
            else if section == "users", tail.count == 1 { kind = .user; identifier = Self.name(tail[0]) }
            else if section == "user", tail.count == 2, tail[0].lowercased() == "show" { kind = .user; identifier = Self.name(tail[1]) }
        case "wiki_pages":
            if tail.isEmpty { kind = .wiki }
            else if tail.count == 1 {
                kind = .wiki
                switch tail[0].lowercased() {
                case "show_or_new": identifier = query["title"].map(Identifier.name)
                case "search": break
                default: identifier = Self.name(tail[0]); query = [:] // reference direct wiki path ignores query
                }
            }
        case "forum_topics", "forum_posts":
            let type: Kind = section == "forum_topics" ? .topic : .reply
            if tail.isEmpty { kind = type }
            else if tail.count == 1, let id = Self.number(tail[0]) { kind = type; identifier = .number(id) }
        default: break
        }
        guard let kind else { return nil }
        self.kind = kind; self.identifier = identifier; self.query = query.isEmpty ? nil : query
    }
    private static func number(_ value: String) -> Int64? { value.allSatisfy(\.isNumber) ? Int64(value) : nil }
    private static func name(_ value: String) -> Identifier { number(value).map(Identifier.number) ?? .name(value) }
    var route: AppRoute? {
        switch (kind, identifier) {
        case (.post, .number(let id)): .post(id)
        case (.post, nil): .search(query?["tags"] ?? "")
        case (.pool, .number(let id)): .pool(id)
        case (.pool, nil): query.map { .poolSearch(RouteQuery(values: $0)) } ?? .pools
        case (.user, .number(let id)): .profile(String(id))
        case (.user, .name(let name)): .profile(name)
        case (.wiki, .number(let id)): .wiki(String(id))
        case (.wiki, .name(let name)): .wiki(name)
        case (.topic, .number(let id)): .topic(id)
        case (.topic, nil), (.reply, nil): query.map { .forumSearch(RouteQuery(values: $0)) } ?? .forum
        case (.reply, .number(let id)): .reply(id)
        default: nil
        }
    }
}
