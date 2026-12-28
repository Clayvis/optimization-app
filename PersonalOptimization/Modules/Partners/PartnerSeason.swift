import Foundation

/// Local civil days, independent of the offset on the other phone. Day zero is a Monday.
enum PartnerCalendar {
    static func day(_ date: Date = Date(), in calendar: Calendar = UserCalendar.deviceCalendar()) -> Int {
        guard let origin = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1)) else { return 0 }
        return calendar.dateComponents([.day], from: origin, to: calendar.startOfDay(for: date)).day ?? 0
    }

    static func date(_ day: Int, in calendar: Calendar = UserCalendar.deviceCalendar()) -> Date {
        let origin = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1)) ?? .distantPast
        return calendar.date(byAdding: .day, value: day, to: origin) ?? origin
    }

    static func monday(_ day: Int) -> Int { day - (day % 7 + 7) % 7 }
    static func month(_ monday: Int) -> Int {
        let parts = UserCalendar.deviceCalendar().dateComponents([.year, .month], from: date(monday + 6))
        return (parts.year ?? 0) * 100 + (parts.month ?? 0)
    }
}

enum PartnerStatus: String, Codable, CaseIterable {
    case ready = "Ready", training = "Training", rest = "Resting", recovery = "Recovering", done = "Finished"
}

enum MatchMode: String, Codable, CaseIterable {
    case training = "Training goals", consistency = "Active days", improvement = "Personal best"
}

struct PartnerPost: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable {
        case five = "High five", cheer = "Cheer", record = "Personal record", note = "Note"
        case check = "Check-in", request = "Accountability", invitation = "Train together"
        case challenge = "Challenge", accept = "Accepted", decline = "Declined"
    }
    var id = UUID()
    var date = Date()
    var kind: Kind
    var text = ""
    var when: Date?
    var replyTo: UUID?
    var mode: MatchMode?
    var week: Int?

    var needsReply: Bool { kind == .challenge || kind == .invitation || kind == .request }
}

/// The only automatically shared workout data. Never send a health record or a session identifier.
struct PartnerWeek: Codable, Equatable, Sendable {
    var target: Int
    var mask = 0
    var sessions = 0
    var minutes: Int?
    var awards: Int?
    var protected = false
    var closed = false

    var days: Int { mask.nonzeroBitCount }
    var score: Int { min(100, Int((Double(days * 100) / Double(max(1, target))).rounded())) }
    var valid: Bool {
        (1...7).contains(target) && (0...127).contains(mask) && (days...10000).contains(sessions)
            && (0...10080).contains(minutes ?? 0) && (0...10000).contains(awards ?? 0)
    }
}

struct PartnerPage: Codable, Equatable, Sendable {
    var name: String
    var since: Int
    var revision = 0
    var updated = Date()
    var today: Int?
    var progress: Int?
    var status: PartnerStatus?
    var schedule: [Int] = []
    var weeks: [Int: PartnerWeek] = [:]
    var posts: [PartnerPost] = []

    var valid: Bool {
        (1...28).contains(name.count) && (0...100000).contains(since) && revision > 0
            && (0...100).contains(progress ?? 0) && (0...100000).contains(today ?? 0)
            && schedule.count <= 7 && schedule.allSatisfy { (1...7).contains($0) }
            && weeks.allSatisfy { (0...100000).contains($0.key) && $0.key % 7 == 0 && $0.value.valid }
            && Set(posts.map(\.id)).count == posts.count
            && posts.allSatisfy { $0.text.count <= 180 && (0...100000).contains($0.week ?? 0) }
    }
}

struct PartnerMatch: Identifiable {
    let id: Int
    let mine: PartnerWeek
    let theirs: PartnerWeek
    let challenge: PartnerPost?
    let myBest: Int
    let theirBest: Int

    var mode: MatchMode { challenge?.mode ?? .training }
    var final: Bool { mine.closed && theirs.closed }
    var protected: Bool { mine.protected || theirs.protected }
    var played: Bool { final && !protected && mine.days + theirs.days > 0 }
    var boss: Int { min(100, (mine.score + theirs.score) * 100 / 160) }
    var chest: Bool { !protected && mine.score == 100 && theirs.score == 100 }
    var combined: Int { mine.sessions + theirs.sessions }
    var together: Int { (mine.mask & theirs.mask).nonzeroBitCount }
    var quest: Bool { !protected && mine.days > 0 && theirs.days > 0 && combined >= mine.target + theirs.target }
    var xp: Int { mine.score + theirs.score + (chest ? 50 : 0) }
    var myPoints: Int { points(mine, best: myBest) }
    var theirPoints: Int { points(theirs, best: theirBest) }
    var difference: Int { myPoints - theirPoints }

    private func points(_ side: PartnerWeek, best: Int) -> Int {
        switch mode {
        case .training: side.score
        case .consistency: side.days
        case .improvement: side.score - best
        }
    }
}

struct PartnerMedal: Identifiable {
    let id: String
    let title: String
    let detail: String
    let value: Int
    let target: Int
    var earned: Bool { value >= target }
}

struct PartnerSeason {
    let mine: PartnerPage
    let theirs: PartnerPage
    let week: Int
    let matches: [PartnerMatch]
    let current: PartnerMatch?
    let xp: Int
    let streak: Int
    let longest: Int
    let wins: Int
    let losses: Int
    let draws: Int
    let run: Int
    let months: [Int: Int]
    let medals: [PartnerMedal]
    let seasonalWins: [Int: Int]

    static func quarter(_ week: Int) -> Int {
        let month = PartnerCalendar.month(week)
        return (month / 100) * 4 + (month % 100 - 1) / 3
    }

    static func event(_ quarter: Int, sea: Bool) -> String {
        let land = ["Snow lanterns", "Blossom festival", "Firefly night", "Autumn summit"]
        let water = ["Northern lights", "Coral bloom", "Sun chase", "Harvest moon"]
        return (sea ? water : land)[quarter % 4]
    }

    var level: Int { 1 + xp / 200 }
    var stage: Int { level >= 8 ? 2 : level >= 3 ? 1 : 0 }
    var belt: Int { matches.last(where: { $0.played && $0.difference != 0 })?.difference ?? 0 }
    var title: String { ["Trail partners", "Guardians", "Legends"][stage] }
    var bounty: Int { xp * 10_000 }
    var expedition: Int { xp / 100 }

    init(mine: PartnerPage, theirs: PartnerPage, day: Int = PartnerCalendar.day()) {
        self.mine = mine
        self.theirs = theirs
        let monday = PartnerCalendar.monday(day)
        week = monday
        let all = mine.posts + theirs.posts
        let accepted = Set(all.filter { $0.kind == .accept }.compactMap(\.replyTo))
        // Both people may propose a match while offline. The same accepted proposal wins on both phones.
        var offers: [Int: PartnerPost] = [:]
        for post in all.sorted(by: { $0.id.uuidString < $1.id.uuidString })
        where post.kind == .challenge && accepted.contains(post.id) {
            if let key = post.week, offers[key] == nil { offers[key] = post }
        }
        var entries: [PartnerMatch] = []
        var bestA = 0, bestB = 0, win = 0, loss = 0, tie = 0, consecutive = 0, maxRun = 0
        var chain = 0, longestChain = 0, comebacks = 0, close = 0, previous: PartnerMatch?
        var monthly: [Int: Int] = [:]
        var events: [Int: Int] = [:]
        var bosses = 0, boxes = 0, volume = 0, sameDay = 0, challenges = 0, quests = 0
        let common = Set(mine.weeks.keys).intersection(theirs.weeks.keys)
        for key in common.sorted() where key <= monday {
            guard let a = mine.weeks[key], let b = theirs.weeks[key] else { continue }
            let match = PartnerMatch(id: key, mine: a, theirs: b, challenge: offers[key], myBest: bestA, theirBest: bestB)
            entries.append(match)
            volume += match.combined
            sameDay += match.together
            if match.chest { boxes += 1 }
            if match.quest { quests += 1 }
            if match.boss == 100 {
                bosses += 1
                events[Self.quarter(key), default: 0] += 1
            }
            guard match.final else { continue }
            if match.protected { continue }
            chain = match.chest ? chain + 1 : 0
            longestChain = max(chain, longestChain)
            guard match.played else { consecutive = 0; continue }
            let month = PartnerCalendar.month(key)
            monthly[month, default: 0] += a.score - b.score
            bestA = max(bestA, a.score)
            bestB = max(bestB, b.score)
            if match.difference > 0 { win += 1 }
            else if match.difference < 0 { loss += 1 }
            else { tie += 1 }
            consecutive = match.difference > 0 ? consecutive + 1 : 0
            maxRun = max(consecutive, maxRun)
            if match.challenge != nil { challenges += 1 }
            if abs(match.difference) <= 1 { close += 1 }
            if let last = previous, a.score > last.mine.score, b.score > last.theirs.score { comebacks += 1 }
            previous = match
        }
        seasonalWins = events
        matches = entries
        current = entries.last(where: { $0.id == monday })
        xp = entries.reduce(0) { $0 + $1.xp }
        wins = win
        losses = loss
        draws = tie
        run = maxRun
        streak = chain
        longest = longestChain
        let now = PartnerCalendar.month(monday)
        months = monthly.filter { $0.key < now }
        let earnedXP = xp
        let specs: [(String, String, Int, [Int])] = [
            ("Better Together", "accepted challenges finished", challenges, [1, 3, 5, 10, 20]),
            ("Team Players", "team quests completed", quests, [1, 4, 12, 26, 52]),
            ("Festival Lights", "seasonal trophies", events.values.filter { $0 >= 3 }.count, [1, 2, 4, 8]),
            ("Power Couple", "joint reward chests", boxes, [1, 4, 12, 26, 52]),
            ("In Sync", "days both trained", sameDay, [1, 10, 25, 50, 100, 250]),
            ("Dynamic Duo", "combined workouts", volume, [5, 25, 50, 100, 250, 500, 1000]),
            ("Unstoppable", "straight weeks both hit target", longestChain, [2, 4, 8, 12, 26, 52]),
            ("Friendly Rivalry", "weekly showdowns", win + loss + tie, [1, 5, 10, 25, 52, 104]),
            ("Photo Finish", "close finishes within one point", close, [1, 3, 5, 10]),
            ("Second Wind", "weeks both improved", comebacks, [1, 3, 5, 10]),
            ("Giant Slayers", "bosses beaten", bosses, [1, 5, 10, 25, 50]),
            ("Side by Side", "high fives", all.filter { $0.kind == .five }.count, [1, 10, 50, 100, 250]),
            ("Trailblazers", "team XP", earnedXP, [100, 500, 1000, 2500, 5000, 10000]),
            ("Through the Seasons", "months competed", monthly.count, [1, 3, 6, 12, 24])
        ]
        medals = specs.flatMap { title, detail, value, targets in
            targets.enumerated().map { index, goal in
                let name = goal == 1000 && title == "Dynamic Duo" ? "Legendary Duo" : title
                return PartnerMedal(id: "\(title).\(goal)", title: "\(name) \(index + 1)", detail: detail, value: value, target: goal)
            }
        }
    }
}
