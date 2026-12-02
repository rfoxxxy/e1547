import SwiftUI

/// SwiftUI retains native AppStorage observation and bindings. Every portable
/// write commits its durable projection before publishing through UserDefaults.
@propertyWrapper @MainActor struct NativePreferenceStorage<Value>: DynamicProperty {
    private let key: String
    private var storage: AppStorage<Value>
    private let mutation: (Value) -> PortablePreferenceValue
    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set {
            if AppServices.shared.writePreference(mutation(newValue), key: key) { storage.wrappedValue = newValue }
        }
    }
    var projectedValue: Binding<Value> { Binding(get: { wrappedValue }, set: { wrappedValue = $0 }) }
    init(wrappedValue: Bool, _ key: String) where Value == Bool {
        self.key = key; storage = AppStorage(wrappedValue: wrappedValue, key, store: AppServices.shared.defaults); mutation = PortablePreferenceValue.boolean
    }
    init(wrappedValue: String, _ key: String) where Value == String {
        self.key = key; storage = AppStorage(wrappedValue: wrappedValue, key, store: AppServices.shared.defaults); mutation = PortablePreferenceValue.string
    }
    init(wrappedValue: Int, _ key: String) where Value == Int {
        self.key = key; storage = AppStorage(wrappedValue: wrappedValue, key, store: AppServices.shared.defaults); mutation = PortablePreferenceValue.integer
    }
    init(wrappedValue: Double, _ key: String) where Value == Double {
        self.key = key; storage = AppStorage(wrappedValue: wrappedValue, key, store: AppServices.shared.defaults); mutation = PortablePreferenceValue.decimal
    }
}
enum PortablePreferenceValue: Sendable {
    case boolean(Bool), string(String), integer(Int), decimal(Double)
    @MainActor func apply(key: String, defaults: UserDefaults) {
        switch self {
        case .boolean(let value): defaults.set(value, forKey: key)
        case .string(let value): defaults.set(value, forKey: key)
        case .integer(let value): defaults.set(value, forKey: key)
        case .decimal(let value): defaults.set(value, forKey: key)
        }
    }
}
extension PortablePreferences {
    mutating func set(_ value: PortablePreferenceValue, for key: String) throws {
        switch (key, value) {
        case ("appearance.theme", .string(let value)): theme = value
        case ("search.bottomBar", .boolean(let value)): bottomSearchBar = value
        case ("posts.layout", .string(let value)): layout = value
        case ("posts.tileWidth", .decimal(let value)): tileWidth = value
        case ("posts.showInfo", .boolean(let value)): showPostInfo = value
        case ("posts.upvoteFavorites", .boolean(let value)): upvoteFavorites = value
        case ("follows.unseenOnly", .boolean(let value)): unseenFollows = value
        case ("media.muted", .boolean(let value)): muted = value
        case ("media.quality.height", .integer(let value)): qualityHeight = value
        case ("updates.beta", .boolean(let value)): betaReleases = value
        case ("diagnostics.verbose", .boolean(let value)): verboseLogs = value
        case ("developer.enabled", .boolean(let value)): developerOptions = value
        default: throw NativeAPIError.validation
        }
        guard valid else { throw NativeAPIError.validation }
    }
}
