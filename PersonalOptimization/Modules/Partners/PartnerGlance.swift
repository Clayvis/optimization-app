import Foundation

/// Glanceable opt-in projection only. No keys, notes, timeline, settings or logs.
struct PartnerGlance: Codable, Equatable, Sendable {
    static let key = "partners.glance.v1"
    static let fiveKey = "partners.five.v1"
    var stamp = Date()
    var pair = ""
    var name = ""
    var mine = 0
    var theirs = 0
    var level = 1
    var sea = false
    var updated: Date?
    var awaitingWeek = false
    var lastFive: Date?
    var enabled: Bool { !pair.isEmpty }

    static func decode(_ data: Data?) -> Self? {
        guard let data, !data.isEmpty else { return nil }
        do { return try JSONDecoder().decode(Self.self, from: data) }
        catch { return nil }
    }
}

struct PartnerFive: Codable, Sendable {
    let id: UUID
    let pair: String
}
