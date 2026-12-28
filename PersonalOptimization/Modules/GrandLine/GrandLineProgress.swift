import Foundation

/// What the Grand Line skin reads from your history.
struct GrandLineInputs: Equatable, Sendable {
    /// Distinct days with anything logged: water, a finished fast, learning
    /// minutes or a finished workout.
    var daysAtSea: Int = 0
    var currentStreak: Int = 0
    var longestStreak: Int = 0
    var workoutsCompleted: Int = 0
    var learningMinutes: Int = 0
    var fastsCompleted: Int = 0
    var achievementsEarned: Int = 0
}

/// The three kinds of Haki, each trained by one part of the app.
enum HakiKind: String, CaseIterable, Sendable, Identifiable {
    /// Trained by finished workouts.
    case armament
    /// Trained by learning time.
    case observation
    /// Trained by finished fasts and the longest protocol streak (willpower).
    case conqueror

    var id: String { rawValue }

    var title: String {
        switch self {
        case .armament: return String(localized: "Armament Haki")
        case .observation: return String(localized: "Observation Haki")
        case .conqueror: return String(localized: "Conqueror's Haki")
        }
    }

    /// How it is trained, in the app's terms.
    var trainedBy: String {
        switch self {
        case .armament: return String(localized: "Finish workouts")
        case .observation: return String(localized: "Log learning time")
        case .conqueror: return String(localized: "Finish fasts and hold your streak")
        }
    }

    var unit: String {
        switch self {
        case .armament: return String(localized: "workouts")
        case .observation: return String(localized: "hours")
        case .conqueror: return String(localized: "will")
        }
    }

    var slot: SpriteSlot {
        switch self {
        case .armament: return .hakiArmament
        case .observation: return .hakiObservation
        case .conqueror: return .hakiConqueror
        }
    }

    /// Experience needed for levels 1 to 10 (level 1 starts at 0).
    var thresholds: [Int] {
        switch self {
        case .armament: return [0, 5, 15, 30, 50, 80, 120, 170, 230, 300]
        case .observation: return [0, 2, 5, 10, 20, 35, 55, 80, 110, 150]
        case .conqueror: return [0, 3, 8, 15, 25, 40, 60, 85, 115, 150]
        }
    }

    func experience(from inputs: GrandLineInputs) -> Int {
        switch self {
        case .armament: return inputs.workoutsCompleted
        case .observation: return inputs.learningMinutes / 60
        case .conqueror: return inputs.fastsCompleted + inputs.longestStreak
        }
    }
}

/// One Haki's level and how far it is toward the next.
struct HakiLevel: Equatable, Sendable {
    let kind: HakiKind
    let experience: Int
    /// 1 to 10.
    let level: Int
    /// 0...1 toward the next level (1 at the top level).
    let progressToNext: Double
    /// Experience still needed for the next level (0 at the top level).
    let toNext: Int

    var tier: String {
        switch level {
        case ...2: return String(localized: "Untrained")
        case 3...4: return String(localized: "Awakened")
        case 5...6: return String(localized: "Trained")
        case 7...8: return String(localized: "Advanced")
        case 9: return String(localized: "Master")
        default: return kind == .conqueror ? String(localized: "Emperor") : String(localized: "Grandmaster")
        }
    }
}

/// A stop on the voyage map, reached after a number of days at sea.
struct VoyageIsland: Equatable, Sendable, Identifiable {
    let name: String
    let sea: String
    let daysNeeded: Int
    let scenery: GrandLineMedia
    var id: String { name }
}

/// Bounty, Haki, voyage and Devil Fruit, all derived from `GrandLineInputs`.
/// Pure: the same inputs always give the same result, and nothing is stored.
struct GrandLineProgress: Equatable, Sendable {
    let inputs: GrandLineInputs

    // MARK: Bounty

    static let berriesPerAchievement = 10_000_000

    /// In berries. Grows with every logged day, workout, learning hour,
    /// finished fast, achievement and streak day; never goes down while the
    /// history it reads stays.
    var bounty: Int {
        let i = inputs
        return 1_000_000 * i.daysAtSea
            + 2_500_000 * i.workoutsCompleted
            + 1_000_000 * (i.learningMinutes / 60)
            + 1_500_000 * i.fastsCompleted
            + Self.berriesPerAchievement * i.achievementsEarned
            + 5_000_000 * i.longestStreak
    }

    static func formatBounty(_ berries: Int) -> String {
        "\u{0E3F}" + berries.formatted(.number.grouping(.automatic))
    }

    // MARK: Haki

    func haki(_ kind: HakiKind) -> HakiLevel {
        let xp = kind.experience(from: inputs)
        let steps = kind.thresholds
        let index = steps.lastIndex(where: { xp >= $0 }) ?? 0
        guard index + 1 < steps.count else {
            return HakiLevel(kind: kind, experience: xp, level: steps.count, progressToNext: 1, toNext: 0)
        }
        let low = steps[index], high = steps[index + 1]
        let progress = Double(xp - low) / Double(high - low)
        return HakiLevel(kind: kind, experience: xp, level: index + 1, progressToNext: progress, toNext: high - xp)
    }

    var allHaki: [HakiLevel] { HakiKind.allCases.map(haki) }

    // MARK: Voyage

    static let islands: [VoyageIsland] = [
        VoyageIsland(name: "Dawn Island", sea: "East Blue", daysNeeded: 0, scenery: .harbor),
        VoyageIsland(name: "Shells Town", sea: "East Blue", daysNeeded: 3, scenery: .sunset),
        VoyageIsland(name: "Baratie", sea: "East Blue", daysNeeded: 7, scenery: .harbor),
        VoyageIsland(name: "Loguetown", sea: "East Blue", daysNeeded: 10, scenery: .moon),
        VoyageIsland(name: "Reverse Mountain", sea: "Grand Line", daysNeeded: 14, scenery: .squall),
        VoyageIsland(name: "Whisky Peak", sea: "Grand Line", daysNeeded: 18, scenery: .desert),
        VoyageIsland(name: "Little Garden", sea: "Grand Line", daysNeeded: 22, scenery: .lagoon),
        VoyageIsland(name: "Drum Island", sea: "Grand Line", daysNeeded: 26, scenery: .winter),
        VoyageIsland(name: "Alabasta", sea: "Grand Line", daysNeeded: 30, scenery: .desert),
        VoyageIsland(name: "Jaya", sea: "Grand Line", daysNeeded: 40, scenery: .harbor),
        VoyageIsland(name: "Skypiea", sea: "Grand Line", daysNeeded: 50, scenery: .sky),
        VoyageIsland(name: "Water 7", sea: "Grand Line", daysNeeded: 65, scenery: .harbor),
        VoyageIsland(name: "Enies Lobby", sea: "Grand Line", daysNeeded: 80, scenery: .squall),
        VoyageIsland(name: "Thriller Bark", sea: "Grand Line", daysNeeded: 100, scenery: .moon),
        VoyageIsland(name: "Sabaody Archipelago", sea: "Grand Line", daysNeeded: 120, scenery: .sky),
        VoyageIsland(name: "Fish-Man Island", sea: "New World", daysNeeded: 140, scenery: .lagoon),
        VoyageIsland(name: "Punk Hazard", sea: "New World", daysNeeded: 160, scenery: .winter),
        VoyageIsland(name: "Dressrosa", sea: "New World", daysNeeded: 180, scenery: .sunset),
        VoyageIsland(name: "Zou", sea: "New World", daysNeeded: 210, scenery: .sky),
        VoyageIsland(name: "Whole Cake Island", sea: "New World", daysNeeded: 240, scenery: .sunset),
        VoyageIsland(name: "Wano", sea: "New World", daysNeeded: 270, scenery: .moon),
        VoyageIsland(name: "Egghead", sea: "New World", daysNeeded: 300, scenery: .sky),
        VoyageIsland(name: "Elbaph", sea: "New World", daysNeeded: 330, scenery: .winter),
        VoyageIsland(name: "Laugh Tale", sea: "New World", daysNeeded: 365, scenery: .harbor)
    ]

    /// Index into `islands` of the last island reached.
    var islandIndex: Int {
        Self.islands.lastIndex(where: { inputs.daysAtSea >= $0.daysNeeded }) ?? 0
    }

    var currentIsland: VoyageIsland { Self.islands[islandIndex] }

    var nextIsland: VoyageIsland? {
        islandIndex + 1 < Self.islands.count ? Self.islands[islandIndex + 1] : nil
    }

    var nextPortLabel: String {
        guard let next = nextIsland else { return String(localized: "Final island reached") }
        let days = next.daysNeeded - inputs.daysAtSea
        return days == 1 ? String(localized: "1 day to \(next.name)")
                         : String(localized: "\(days) days to \(next.name)")
    }

    /// 0...1 along the leg to the next island.
    var legProgress: Double {
        guard let next = nextIsland else { return 1 }
        let from = currentIsland.daysNeeded
        return Double(inputs.daysAtSea - from) / Double(next.daysNeeded - from)
    }

    // MARK: Crew rank

    private static let ranks: [(minimum: Int, title: String)] = [
        (0, String(localized: "Cabin Boy")),
        (10_000_000, String(localized: "Rookie Pirate")),
        (50_000_000, String(localized: "Pirate Captain")),
        (100_000_000, String(localized: "Supernova")),
        (300_000_000, String(localized: "Worst Generation")),
        (1_000_000_000, String(localized: "Emperor of the Sea")),
        (3_000_000_000, String(localized: "King of the Pirates"))
    ]

    var rank: String {
        Self.ranks.last { bounty >= $0.minimum }?.title ?? Self.ranks[0].title
    }

    var nextRank: (title: String, remaining: Int, fraction: Double)? {
        guard let index = Self.ranks.firstIndex(where: { $0.minimum > bounty }), index > 0 else { return nil }
        let previous = Self.ranks[index - 1].minimum
        let next = Self.ranks[index]
        return (next.title, next.minimum - bounty, Double(bounty - previous) / Double(next.minimum - previous))
    }

    // MARK: Devil Fruit

    /// Bounty at which a Devil Fruit is eaten.
    static let devilFruitBounty = 100_000_000

    /// The fruit's name, after the Haki you train most. Nil until the bounty
    /// reaches `devilFruitBounty`.
    var devilFruit: (name: String, power: String)? {
        guard bounty >= Self.devilFruitBounty else { return nil }
        let strongest = allHaki.max { a, b in
            a.level == b.level ? a.progressToNext < b.progressToNext : a.level < b.level
        }?.kind ?? .armament
        switch strongest {
        case .armament:
            return (String(localized: "Kinniku Kinniku no Mi"),
                    String(localized: "Muscle-Muscle Fruit: every lift hits harder"))
        case .observation:
            return (String(localized: "Chishiki Chishiki no Mi"),
                    String(localized: "Knowledge-Knowledge Fruit: every lesson sticks"))
        case .conqueror:
            return (String(localized: "Ketsui Ketsui no Mi"),
                    String(localized: "Resolve-Resolve Fruit: hunger bends to your will"))
        }
    }
}
