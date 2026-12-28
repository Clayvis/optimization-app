import Foundation
import CryptoKit
import Observation
import SwiftData
import UserNotifications
import WidgetKit

@Observable @MainActor
final class PartnerStore {
    static let shared = PartnerStore()
    private(set) var journal: PartnerJournal?
    private(set) var season: PartnerSeason?
    private(set) var connection = "Offline"
    private(set) var blocked = false
    var error: String?
    var notice: String?
    var reaction = 0
    @ObservationIgnored private let nearby = PartnerNearby()
    @ObservationIgnored private var active = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var demo: Bool
    @ObservationIgnored private let url: URL?
    @ObservationIgnored private var published = false

    init(file: URL? = nil) {
        let args = ProcessInfo.processInfo.arguments
        let testing = args.contains("--ui-testing") || NSClassFromString("XCTestCase") != nil
        demo = testing && args.contains("--ui-testing-partners")
        url = file ?? (testing ? nil : URL.applicationSupportDirectory
            .appending(path: "Partners", directoryHint: .isDirectory).appending(path: "partnership.plist"))
        nearby.receive = { [weak self] in self?.receive($0, manual: false) ?? false }
        nearby.changed = { [weak self] in self?.connection = $0 }
        #if DEBUG
        if demo { journal = Self.sample() }
        #else
        demo = false
        #endif
        if let url, FileManager.default.fileExists(atPath: url.path) {
            do {
                journal = try PropertyListDecoder().decode(PartnerJournal.self, from: Data(contentsOf: url))
            } catch {
                blocked = true
                self.error = "Partner history is unavailable. Unlock your phone and reopen the app."
            }
        }
        if let journal { season = Self.season(journal) }
    }

    private static func season(_ value: PartnerJournal) -> PartnerSeason? {
        guard let other = value.other else { return nil }
        return PartnerSeason(mine: value.mine, theirs: other)
    }

    func start(_ modelContext: ModelContext) {
        active = true
        context = modelContext
        refresh()
    }

    func stop() {
        task?.cancel()
        active = false
        nearby.stop()
        published = false
        connection = "Offline"
    }

    func scheduleRefresh() {
        guard active, journal?.confirmed == true, journal?.paused == false else { return }
        task?.cancel()
        task = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) }
            catch { return }
            self?.refresh()
        }
    }

    func refresh() {
        guard let entry = journal, entry.confirmed, !entry.paused else { return }
        do {
            var next = entry
            if let context, !demo { try next.update(context: context) }
            if next.mine != entry.mine || season?.week != PartnerCalendar.monday(PartnerCalendar.day()) {
                try save(next, outgoing: next.mine != entry.mine)
            } else if !published {
                project(entry)
                try publish(entry)
            }
        } catch { self.error = error.localizedDescription }
    }

    func begin(_ name: String) {
        guard journal == nil, !blocked else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...28).contains(name.count) else { error = "Enter a nickname up to 28 characters."; return }
        do { try save(PartnerJournal(name: name), outgoing: false) }
        catch { self.error = error.localizedDescription }
    }

    func confirm(_ candidate: Data) {
        guard var value = journal, !value.confirmed else { return }
        do {
            _ = try value.verification(candidate)
            value.peer = candidate
            value.mine.since = PartnerCalendar.day()
            value.resumeDay = value.mine.since
            if let context { try value.update(context: context) }
            try save(value, outgoing: true)
        } catch { self.error = error.localizedDescription }
    }

    func change(_ mutate: (inout PartnerJournal) -> Void) {
        guard var value = journal else { return }
        let previous = value
        mutate(&value)
        do {
            if let context, !demo, value.confirmed && !value.paused { try value.update(context: context) }
            if value.paused || !value.settings.nearby {
                nearby.stop()
                published = false
                connection = value.paused ? "Paused" : "Manual exchange"
            }
            try save(value, outgoing: value.confirmed && !value.paused &&
                (value.mine != previous.mine || value.settings != previous.settings || previous.paused))
        } catch { self.error = error.localizedDescription }
    }

    func post(_ item: PartnerPost) {
        guard let journal, journal.confirmed, !journal.paused else {
            error = PartnerError.paused.localizedDescription
            return
        }
        if item.kind == .accept, let original = journal.other?.posts.first(where: { $0.id == item.replyTo }),
           let week = original.week, original.kind == .challenge {
            let all = journal.mine.posts + (journal.other?.posts ?? [])
            let confirmed = Set(all.filter { $0.kind == .accept }.compactMap(\.replyTo))
            if all.contains(where: { $0.week == week && $0.kind == .challenge && confirmed.contains($0.id) }) {
                error = "You already agreed on a challenge for this week."
                return
            }
        }
        guard !journal.mine.posts.contains(where: { $0.id == item.id || (item.replyTo != nil && $0.replyTo == item.replyTo) })
            else { return }
        if item.text.count > 180 { error = "Keep your message to 180 characters."; return }
        change { $0.mine.posts.append(item) }
        if self.journal?.mine.posts.last?.id == item.id {
            notice = connection == "Connected nearby" ? "Added to your feed" : "Saved for the next exchange"
            reaction += 1
        }
    }

    func updateString() throws -> String {
        guard let journal else { throw PartnerError.missing }
        return "pair1." + (try journal.packet()).base64EncodedString()
    }

    func importString(_ string: String) {
        error = nil
        notice = nil
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("pair1."), text.utf8.count < PartnerNearby.limit * 2,
              let data = Data(base64Encoded: String(text.dropFirst(6))) else {
            error = PartnerError.update.localizedDescription
            return
        }
        receive(data, manual: true)
    }

    @discardableResult
    private func receive(_ data: Data, manual: Bool) -> Bool {
        guard var value = journal else { return false }
        let previous = value.other
        do {
            let now = Date()
            try value.receive(data, at: now)
            let last = value.other?.posts.last(where: { $0.kind == .five })?.date
            let celebrate = last != nil && last != value.lastFive
            value.lastFive = last
            let alert = Self.alert(&value, previous: previous, now: now)
            try save(value, outgoing: false)
            if let alert { notify(alert) }
            if celebrate { reaction += 1 }
            if manual { notice = "Partner update received" }
        } catch PartnerError.duplicate {
            if manual { notice = "Already up to date" }
        } catch {
            self.error = error.localizedDescription
            return false
        }
        return true
    }

    /// Persist before showing or delivering anything. Receiving never advances our own revision.
    private func save(_ incoming: PartnerJournal, outgoing: Bool) throws {
        var next = incoming
        if outgoing {
            next.mine.revision += 1
            next.mine.updated = Date()
        }
        let result = Self.season(next)
        if let result { next.medals.formUnion(result.medals.filter(\.earned).map(\.id)) }
        if let url {
            var folder = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try PropertyListEncoder().encode(next).write(to: url, options: [.atomic, .completeFileProtection])
        }
        let closed = result?.matches.last(where: { $0.final && $0.id < (result?.week ?? 0) })
        let previous = season?.matches.last(where: { $0.final })
        journal = next
        season = result
        if let closed, closed.id > (previous?.id ?? -1), previous != nil,
           next.settings.alerts && !next.paused && !next.settings.quiet(UserCalendar.deviceCalendar().component(.hour, from: Date())) {
            notify("Your Sunday recap is ready in Rivals.")
        }
        if next.confirmed {
            project(next)
            if outgoing || !published { try publish(next) }
        }
    }

    private func publish(_ value: PartnerJournal) throws {
        guard value.confirmed, !value.paused, active, !demo, url != nil else { return }
        guard value.settings.nearby else { published = true; return }
        let (name, host) = try value.service
        do {
            try nearby.publish(value.packet(), to: name, host: host)
            published = true
        } catch {
            nearby.stop()
            published = false
            throw error
        }
    }

    func reconnect() {
        nearby.stop()
        published = false
        refresh()
    }

    /// User-confirmed disconnect or Reset app only. The other phone controls its own copy.
    func erase() throws {
        if let url, FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        nearby.stop()
        task?.cancel()
        journal = nil
        season = nil
        notice = nil
        error = nil
        published = false
        connection = "Offline"
        project(nil)
    }

    private func glance(_ value: PartnerJournal?) -> PartnerGlance {
        guard let value, !value.paused, let other = value.other, let season else { return PartnerGlance() }
        return PartnerGlance(pair: value.localID.uuidString, name: other.name,
                             mine: value.mine.weeks[season.week]?.score ?? 0, theirs: other.weeks[season.week]?.score ?? 0,
                             level: season.level, sea: GrandLineSkin.isActive, updated: other.updated,
                             awaitingWeek: other.weeks[season.week] == nil, lastFive: value.lastFive)
    }

    private func project(_ value: PartnerJournal?) {
        guard url != nil, self === PartnerStore.shared else { return }
        do {
            let defaults = UserDefaults(suiteName: BuildConfig.appGroupID)
            let snapshot = glance(value)
            if value?.settings.widget == true && snapshot.enabled {
                defaults?.set(try JSONEncoder().encode(snapshot), forKey: PartnerGlance.key)
            } else { defaults?.removeObject(forKey: PartnerGlance.key) }
            WidgetCenter.shared.reloadTimelines(ofKind: "TrainingPartners")
            resendWatch()
        } catch { self.error = error.localizedDescription }
    }

    func resendWatch() {
        guard url != nil, self === PartnerStore.shared else { return }
        do {
            let snapshot = journal?.settings.watch == true ? glance(journal) : PartnerGlance()
            let data = try JSONEncoder().encode(snapshot)
            WatchConnectivityService.shared.sendPartner(data, key: PartnerGlance.key)
        } catch { self.error = error.localizedDescription }
    }

    func receiveFive(_ data: Data) {
        do {
            let five = try JSONDecoder().decode(PartnerFive.self, from: data)
            guard let value = journal, value.settings.watch, !value.paused,
                  value.localID.uuidString == five.pair, !value.watchEvents.contains(five.id) else { return }
            change {
                $0.watchEvents.insert(five.id)
                $0.mine.posts.append(PartnerPost(id: five.id, kind: .five))
            }
        } catch { self.error = error.localizedDescription }
    }

    static func alert(_ value: inout PartnerJournal, previous: PartnerPage?, now: Date) -> String? {
        let calendar = UserCalendar.deviceCalendar()
        guard let latest = value.other, !value.settings.quiet(calendar.component(.hour, from: now)) else { return nil }
        let day = PartnerCalendar.day(now)
        let week = PartnerCalendar.monday(day)
        let category: String
        let text: String
        if value.settings.alerts && latest.posts.count > (previous?.posts.count ?? 0) {
            category = "social"
            text = "You have a new update from your training partner."
        } else if value.settings.workoutAlerts, let previous,
                  (latest.weeks[week]?.sessions ?? 0) > (previous.weeks[week]?.sessions ?? 0) {
            category = "done"
            text = "Your partner finished a workout."
        } else if value.settings.workoutAlerts, latest.today == day, latest.status == .training,
                  previous?.status != .training {
            category = "start"
            text = "Your partner started training."
        } else { return nil }
        guard value.alerted[category] != day else { return nil }
        value.alerted[category] = day
        return text
    }

    private func notify(_ text: String) {
        Task {
            let content = UNMutableNotificationContent()
            content.title = "Training partners"
            content.body = text
            content.userInfo = [NotificationIdentifier.routeKey: "partners"]
            do {
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "partners.update", content: content, trigger: nil))
            } catch { self.error = error.localizedDescription }
        }
    }

    #if DEBUG
    static func sample() -> PartnerJournal {
        let day = PartnerCalendar.day()
        let monday = PartnerCalendar.monday(day)
        var result = PartnerJournal(name: "River", day: monday - 56)
        result.peer = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        var guest = PartnerPage(name: "Sky", since: monday - 56)
        result.settings.status = true
        result.settings.daily = true
        result.settings.nearby = false
        result.mine.today = day
        guest.today = day
        result.mine.progress = 75
        guest.progress = 50
        result.mine.status = .done
        guest.status = .training
        for i in 0...8 {
            let week = monday - 7 * i
            result.mine.weeks[week] = PartnerWeek(target: 4, mask: i == 0 ? 1 : 43, sessions: i == 0 ? 1 : 4,
                                                  minutes: i == 0 ? 40 : 144, closed: i != 0)
            guest.weeks[week] = PartnerWeek(target: 3, mask: i == 0 ? 1 : 21, sessions: i == 0 ? 1 : 3,
                                            minutes: i == 0 ? 33 : 132, closed: i != 0)
        }
        guest.posts = [PartnerPost(kind: .invitation, text: "Saturday walk", when: PartnerCalendar.date(monday + 5))]
        result.other = guest
        result.received = Date()
        result.mine.revision = 1
        result.medals = Set(Self.season(result)?.medals.filter(\.earned).map(\.id) ?? [])
        return result
    }
    #endif
}
