import Foundation

struct TaskFileStorage: Sendable {
    let root: URL
    init(root: URL = URL.applicationSupportDirectory.appending(path: "QueuedOriginals", directoryHint: .isDirectory)) { self.root = root }
    func destination(task: NativeQueuedTask) throws -> URL {
        guard let attempt = task.attempt else { throw NativeTaskError.storage }
        let directory = root.appending(path: task.owner.id.uuidString, directoryHint: .isDirectory)
            .appending(path: task.id.uuidString, directoryHint: .isDirectory).appending(path: attempt.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        var folder = directory; try folder.setResourceValues(values)
        return directory.appending(path: Self.safeName(task.filename), directoryHint: .notDirectory)
    }
    func contains(_ file: URL) -> Bool {
        file.isFileURL && file.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(root.standardizedFileURL.resolvingSymlinksInPath().path + "/")
    }
    func existing(_ file: URL?, identityID: UUID? = nil) -> URL? {
        guard let file, contains(file), FileManager.default.fileExists(atPath: file.path) else { return nil }
        if let identityID, !file.standardizedFileURL.path.hasPrefix(root.appending(path: identityID.uuidString).standardizedFileURL.path + "/") { return nil }
        guard let values = try? FileManager.default.attributesOfItem(atPath: file.path), values[.type] as? FileAttributeType == .typeRegular,
              (values[.size] as? NSNumber)?.int64Value ?? 0 > 0 else { return nil }
        return file
    }
    func remove(_ file: URL) { if contains(file) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
    func removeIdentity(_ id: UUID) { try? FileManager.default.removeItem(at: root.appending(path: id.uuidString, directoryHint: .isDirectory)) }
    func pruneUnreferenced(keeping: Set<URL>) {
        let kept = Set(keeping.map { $0.standardizedFileURL.path })
        for identity in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where UUID(uuidString: identity.lastPathComponent) != nil {
            for directory in (try? FileManager.default.contentsOfDirectory(at: identity, includingPropertiesForKeys: nil)) ?? [] where UUID(uuidString: directory.lastPathComponent) != nil {
                guard contains(directory) else { continue }
                let children = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
                for attempt in children where UUID(uuidString: attempt.lastPathComponent) != nil && contains(attempt) {
                    if !kept.contains(where: { $0.hasPrefix(attempt.standardizedFileURL.path + "/") }) { try? FileManager.default.removeItem(at: attempt) }
                }
                if ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).isEmpty { try? FileManager.default.removeItem(at: directory) }
            }
        }
    }
    static func safeName(_ name: String) -> String { name.replacing(/[\\\/:*?"<>|\x00-\x1F]/.matchingSemantics(.unicodeScalar), with: "_") }
}
