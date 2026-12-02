import Foundation
import SwiftData

/// A local edit remains authoritative until an explicit successful push/pull.
/// This is additive: historical identity/preferences model layouts stay intact.
@Model final class BlacklistOwnershipRecord {
    @Attribute(.unique) var identityID: UUID
    var localOverride: Bool
    init(identityID: UUID, localOverride: Bool) { self.identityID = identityID; self.localOverride = localOverride }
}

enum NativeSchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(4, 0, 0) }
    static var models: [any PersistentModel.Type] { NativeSchemaV3.models + [BlacklistOwnershipRecord.self] }
}
