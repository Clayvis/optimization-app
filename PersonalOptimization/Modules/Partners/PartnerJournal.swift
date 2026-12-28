import Foundation
import CryptoKit
import SwiftData

enum PartnerError: LocalizedError {
    case invitation, update, paused, size, missing, connection, duplicate
    var errorDescription: String? {
        switch self {
        case .invitation: "Use the other phone’s full invitation and compare the matching numbers."
        case .update: "This update could not be verified for this partnership."
        case .paused: "Resume sharing before exchanging updates."
        case .size: "This update is too large. Open both apps nearby to catch up."
        case .missing: "Confirm your partner on both phones first."
        case .connection: "Nearby sync is unavailable. Check Local Network access or exchange an update."
        case .duplicate: "You already have this update or a newer one."
        }
    }
}

struct PartnerOptions: Codable, Equatable {
    var daily = false
    var minutes = false
    var schedule = false
    var awards = false
    var status = false
    var nearby = true
    var watch = false
    var widget = false
    var alerts = false
    var workoutAlerts = false
    var quietStart = 21
    var quietEnd = 8

    func quiet(_ hour: Int) -> Bool {
        if quietStart == quietEnd { return false }
        if quietStart < quietEnd { return (quietStart..<quietEnd).contains(hour) }
        return hour >= quietStart || hour < quietEnd
    }
}

/// A separate, device-local journal. Only the deliberately small PartnerPage can cross to another phone.
struct PartnerJournal: Codable {
    var mine: PartnerPage
    var other: PartnerPage?
    var settings = PartnerOptions()
    var peer: Data?
    var paused = false
    var resumeDay: Int
    var retained: PartnerWeek?
    var recovery = false
    var manualStatus: PartnerStatus?
    var statusDay: Int?
    var medals: Set<String> = []
    var alerted: [String: Int] = [:]
    var received: Date?
    var lastFive: Date?
    var watchEvents: Set<UUID> = []
    let localID: UUID
    var appearance = 0
    var confirmed: Bool { peer != nil }
    private let secret: Data

    init(name: String, day: Int = PartnerCalendar.day()) {
        localID = UUID()
        mine = PartnerPage(name: name, since: day)
        resumeDay = day
        secret = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
    }

    var publicID: Data {
        get throws { try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secret).publicKey.rawRepresentation }
    }

    var invitation: String {
        get throws { "dojo1." + (try publicID).base64EncodedString() }
    }

    func candidate(_ invitation: String) throws -> Data {
        let value = invitation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("dojo1."), let data = Data(base64Encoded: String(value.dropFirst(6))),
              data.count == 32, data != (try publicID) else { throw PartnerError.invitation }
        _ = try key(with: data, label: "check")
        return data
    }

    private func key(with peer: Data, label: String) throws -> SymmetricKey {
        let local = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secret)
        let remote = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peer)
        let shared = try local.sharedSecretFromKeyAgreement(with: remote)
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("training-partners-v1".utf8),
                                             sharedInfo: Data(label.utf8), outputByteCount: 32)
    }

    func verification(_ candidate: Data) throws -> String {
        try key(with: candidate, label: "compare").withUnsafeBytes {
            $0.prefix(4).map { String(format: "%02X", $0) }.joined()
        }
    }

    var service: (String, Bool) {
        get throws {
            guard let peer else { throw PartnerError.missing }
            let name = try key(with: peer, label: "nearby").withUnsafeBytes {
                $0.prefix(12).map { String(format: "%02x", $0) }.joined()
            }
            return (name, try publicID.lexicographicallyPrecedes(peer))
        }
    }

    func packet() throws -> Data {
        guard let peer else { throw PartnerError.missing }
        guard !paused else { throw PartnerError.paused }
        var page = mine
        if !settings.status { page.status = nil }
        if !settings.schedule { page.schedule = [] }
        if !settings.daily { page.progress = nil }
        for id in page.weeks.keys {
            if !settings.minutes { page.weeks[id]?.minutes = nil }
            if !settings.awards { page.weeks[id]?.awards = nil }
        }
        guard page.valid else { throw PartnerError.update }
        let key = try key(with: peer, label: publicID.base64EncodedString())
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try AES.GCM.seal(encoder.encode(page), using: key).combined,
              data.count <= PartnerNearby.limit else { throw PartnerError.size }
        return data
    }

    mutating func receive(_ data: Data, at now: Date = Date()) throws {
        guard let peer else { throw PartnerError.missing }
        guard !paused else { throw PartnerError.paused }
        guard data.count <= PartnerNearby.limit else { throw PartnerError.size }
        let page: PartnerPage
        do {
            let key = try key(with: peer, label: peer.base64EncodedString())
            let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
            page = try PropertyListDecoder().decode(PartnerPage.self, from: plain)
        } catch { throw PartnerError.update }
        guard page.valid else { throw PartnerError.update }
        guard page.revision > (other?.revision ?? 0) else { throw PartnerError.duplicate }
        if let old = other {
            guard page.since == old.since, Set(old.posts.map(\.id)).isSubset(of: Set(page.posts.map(\.id))),
                  Set(old.weeks.keys).isSubset(of: Set(page.weeks.keys)) else { throw PartnerError.update }
        }
        other = page
        received = now
    }

    mutating func pause(_ value: Bool, day: Int) {
        paused = value
        let key = PartnerCalendar.monday(day)
        if value {
            mine.weeks[key]?.protected = true
            mine.status = nil
            mine.progress = nil
            manualStatus = nil
        } else {
            // Keep pre-pause totals. Start collecting again tomorrow so workouts
            // during the pause, including today's, cannot leak on a later refresh.
            for old in mine.weeks.keys where old < key { mine.weeks[old]?.closed = true }
            retained = mine.weeks[key]
            resumeDay = day + 1
            if retained == nil {
                let lastTarget = mine.weeks.keys.max().flatMap { mine.weeks[$0]?.target }
                mine.weeks[key] = PartnerWeek(target: lastTarget ?? 3, protected: true)
            }
            mine.today = day
        }
    }

    @MainActor
    mutating func update(context: ModelContext, now: Date = Date()) throws {
        guard confirmed, !paused else { return }
        let cal = UserCalendar.current(modelContext: context)
        let day = PartnerCalendar.day(now, in: cal)
        let monday = PartnerCalendar.monday(day)
        let profile = try context.fetch(FetchDescriptor<UserProfile>()).first
        let goal = profile.map { WeeklyWorkoutGoal.current(profile: $0) } ?? 3
        let grace = (profile?.sickDayActiveUntil ?? .distantPast) >= now
            || (profile?.travelModeActiveUntil ?? .distantPast) >= now
        let start = max(resumeDay, PartnerCalendar.monday(mine.today ?? day))
        let from = PartnerCalendar.date(start, in: cal)
        let events = try context.fetch(FetchDescriptor<WorkoutEvent>(
            predicate: #Predicate { $0.date >= from && $0.date <= now && $0.completed }))
        var activity: [Int: PartnerWeek] = [:]
        guard start <= day else {
            if resumeDay > day, retained == nil { mine.weeks[monday]?.target = goal }
            return
        }
        for key in stride(from: PartnerCalendar.monday(start), through: monday, by: 7) {
            guard mine.weeks[key]?.closed != true else { continue }
            activity[key] = PartnerWeek(target: mine.weeks[key]?.target ?? goal,
                                        minutes: settings.minutes ? 0 : nil, awards: settings.awards ? 0 : nil,
                                        protected: mine.weeks[key]?.protected == true, closed: key < monday)
        }
        var ids: Set<UUID> = []
        for event in events {
            let local = PartnerCalendar.day(event.date, in: cal)
            let key = PartnerCalendar.monday(local)
            if [WorkoutEventSource.sickDay, .freeze, .travel].contains(where: { $0.rawValue == event.source }) {
                activity[key]?.protected = true
            }
            guard DailyWorkoutProgress.earnsWorkoutCredit(source: event.source) else { continue }
            if let id = event.sourceID, !ids.insert(id).inserted { continue }
            activity[key]?.mask |= 1 << (local - key)
            activity[key]?.sessions += 1
        }
        if settings.minutes {
            let records = try context.fetch(FetchDescriptor<WorkoutEffortRecord>(
                predicate: #Predicate { $0.startDate >= from && $0.endDate <= now && $0.supersededAt == nil }))
            for record in WorkoutEffortRecord.collapsingDuplicates(records) where record.minutes.isFinite {
                let key = PartnerCalendar.monday(PartnerCalendar.day(record.startDate, in: cal))
                activity[key]?.minutes? += Int(min(240, max(0, record.minutes.rounded())))
            }
        }
        if settings.awards {
            let badges = try context.fetch(FetchDescriptor<Achievement>(
                predicate: #Predicate { $0.unlockedAt >= from && $0.unlockedAt <= now }))
            for badge in badges {
                let key = PartnerCalendar.monday(PartnerCalendar.day(badge.unlockedAt, in: cal))
                activity[key]?.awards? += 1
            }
        }
        let resuming = PartnerCalendar.monday(resumeDay)
        if let retained, resuming == PartnerCalendar.monday(resumeDay - 1), var rest = activity[resuming] {
            rest.mask |= retained.mask
            rest.sessions += retained.sessions
            rest.minutes? += retained.minutes ?? 0
            rest.awards? += retained.awards ?? 0
            activity[resuming] = rest
        }
        if grace || recovery { activity[monday]?.protected = true }
        mine.weeks.merge(activity) { _, latest in latest }
        mine.today = day
        mine.progress = settings.daily ? Int((ProtocolGoalSnapshot.make(modelContext: context, asOf: now).progress * 100).rounded()) : nil
        let finished = (mine.weeks[monday]?.mask ?? 0) & (1 << (day - monday)) != 0
        let live = settings.status && WorkoutLiveActivityController.hasSessionUnderWay(modelContext: context, now: now, onFailure: false)
        let auto: PartnerStatus = live ? .training : (recovery || grace ? .recovery : (finished ? .done : .ready))
        mine.status = settings.status ? (live ? .training : (statusDay == day ? manualStatus ?? auto : auto)) : nil
        if settings.schedule {
            let blocks = try context.fetch(FetchDescriptor<ScheduleBlock>())
            mine.schedule = Set(blocks.filter { $0.type == .training && !$0.isOverride && $0.module != nil }
                .map(\.dayOfWeek)).sorted()
        } else { mine.schedule = [] }
    }
}
