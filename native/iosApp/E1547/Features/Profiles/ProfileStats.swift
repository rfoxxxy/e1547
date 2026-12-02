import Foundation

struct ProfileStat: Equatable {
    /// A catalog key.
    let label: String
    let value: String
}

/// The profile's further counts and flags with the reference's rules for which of them to show.
enum ProfileStats {
    static func rows(_ user: NativeUser) -> [ProfileStat] {
        var rows: [ProfileStat] = []
        func count(_ label: String, _ value: Int?) { if let value { rows.append(ProfileStat(label: label, value: value.formatted())) } }
        func labels(_ label: String, _ values: [String.LocalizationValue]) {
            guard !values.isEmpty else { return }
            rows.append(ProfileStat(label: label, value: values.map { String(localized: $0) }.formatted(.list(type: .and, width: .narrow))))
        }
        count("profile.poolEdits", user.poolEditCount.flatMap { $0 == 0 ? nil : $0 })
        count("profile.artistEdits", user.artistEditCount.flatMap { $0 == 0 ? nil : $0 })
        count("profile.wikiEdits", user.wikiEditCount.flatMap { $0 == 0 ? nil : $0 })
        count("profile.noteEdits", user.noteEditCount.flatMap { $0 == 0 ? nil : $0 })
        count("profile.uploadKarma", user.uploadKarma)
        count("profile.uploadSlots", user.canUploadFree ? nil : user.uploadSlots)
        let positive = user.positiveFeedback ?? 0, neutral = user.neutralFeedback ?? 0, negative = user.negativeFeedback ?? 0
        if positive + neutral + negative > 0 {
            rows.append(ProfileStat(label: "profile.feedback", value: String(localized: "profile.feedbackCounts \(positive) \(neutral) \(negative)")))
        }
        labels("profile.permissions", (user.canApprovePosts ? ["profile.permission.approve"] : [])
               + (user.canUploadFree ? ["profile.permission.unrestricted"] : []))
        labels("profile.status", (user.banned ? ["profile.status.banned"] : []) + (user.verified ? [] : ["profile.status.unactivated"]))
        return rows
    }
}
