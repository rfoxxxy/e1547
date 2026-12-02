import Foundation
import SwiftData

@Model final class SavedExpressionRecord {
    @Attribute(.unique) var key: String
    var id: UUID
    var identityID: UUID
    var expression: String
    var title: String?
    var alias: String?
    var kind: String
    var latestPostID: Int64?
    var unseenCount: Int?
    var thumbnail: String?
    var updatedAt: Date?
    var createdAt: Date
    init(identityID: UUID, expression: String, kind: SavedExpression.Kind) {
        id = UUID(); self.identityID = identityID; self.expression = expression
        key = identityID.uuidString + "/" + expression; self.kind = kind.rawValue; createdAt = .now
    }
}
struct SavedExpression: Identifiable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable { case update, notify, bookmark }
    let id: UUID
    let identityID: UUID
    let expression: String
    let title: String?
    let alias: String?
    let kind: Kind
    let latestPostID: Int64?
    let unseenCount: Int?
    let thumbnail: String?
    let updatedAt: Date?
    var thumbnailPostID: Int64? = nil
}
extension SavedExpression {
    /// Follow lookups by tag text ignore case. An exact match still wins over a
    /// case variant saved before lookups ignored case.
    static func sameText(_ lhs: String, _ rhs: String) -> Bool { lhs.lowercased() == rhs.lowercased() }
    static func lookup<Value>(_ expression: String, in values: [Value], text: (Value) -> String) -> Value? {
        values.first { text($0) == expression } ?? values.first { sameText(text($0), expression) }
    }
}

enum NativeSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(2, 0, 0) }
    static var models: [any PersistentModel.Type] { NativeSchema.models + [SavedExpressionRecord.self] }
}
enum NativeMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [NativeSchema.self, NativeSchemaV2.self, NativeSchemaV3.self, NativeSchemaV4.self, NativeSchemaV5.self, NativeSchemaV6.self, NativeSchemaV7.self, NativeSchemaV8.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: NativeSchema.self, toVersion: NativeSchemaV2.self),
         .lightweight(fromVersion: NativeSchemaV2.self, toVersion: NativeSchemaV3.self),
         .lightweight(fromVersion: NativeSchemaV3.self, toVersion: NativeSchemaV4.self),
         .lightweight(fromVersion: NativeSchemaV4.self, toVersion: NativeSchemaV5.self),
         .lightweight(fromVersion: NativeSchemaV5.self, toVersion: NativeSchemaV6.self),
         .lightweight(fromVersion: NativeSchemaV6.self, toVersion: NativeSchemaV7.self),
         .lightweight(fromVersion: NativeSchemaV7.self, toVersion: NativeSchemaV8.self)]
    }
}
