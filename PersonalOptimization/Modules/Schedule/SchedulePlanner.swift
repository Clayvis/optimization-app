import Foundation

/// Resolves parametric template blocks against the user's anchor windows
/// into concrete ScheduleBlock rows. Pure functions; safe to unit test
/// without SwiftData or HealthKit. The planner is the single point that
/// decides what wall-clock time a "training" or "learning" block lands at.
///
/// Templates describe SHAPE (which day, which kind of block, how long).
/// Anchors come from UserProfile (wake, bedtime, kid drop/pickup, training
/// window preference, learning window). The planner combines the two.
struct SchedulePlanner {

    struct AnchorSet: Sendable, Equatable {
        let wakeHHMM: String
        let bedtimeHHMM: String
        let kidDropHHMM: String
        let kidPickupHHMM: String
        /// Resolved from UserProfile.preferredTrainingTimeOfDay.startHHMM,
        /// or the user's own `trainingWindowStartHHMM` when the preference
        /// is `.custom`.
        let trainingStartHHMM: String
        let learningStartHHMM: String

        /// Drop-off in minutes after midnight, nil without a school run.
        var schoolDropMinutes: Int? {
            guard hasSchoolRun else { return nil }
            return SchedulePlanner.parseOptionalHHMM(kidDropHHMM)
        }

        /// Pickup in minutes after midnight, nil without a school run.
        var schoolPickupMinutes: Int? {
            guard hasSchoolRun else { return nil }
            return SchedulePlanner.parseOptionalHHMM(kidPickupHHMM)
        }

        /// Both school-run anchors are valid clock times.
        var hasSchoolRun: Bool {
            SchedulePlanner.parseOptionalHHMM(kidDropHHMM) != nil
                && SchedulePlanner.parseOptionalHHMM(kidPickupHHMM) != nil
        }

        /// Start of the late-afternoon slot: pickup with a school run, else
        /// five hours before bedtime (17:00 for a 22:00 bedtime), never
        /// earlier than an hour after waking.
        var afternoonMinutes: Int {
            if let pickup = schoolPickupMinutes { return pickup }
            let wake = SchedulePlanner.parseHHMM(wakeHHMM)
            let bed = SchedulePlanner.parseHHMM(bedtimeHHMM)
            return max(wake + 60, bed - 5 * 60)
        }

        @MainActor
        static func from(profile: UserProfile) -> AnchorSet {
            let preference = profile.preferredTrainingTimeOfDay
            return AnchorSet(
                wakeHHMM: profile.wakeHHMM,
                bedtimeHHMM: profile.bedtimeHHMM,
                kidDropHHMM: profile.kidDropoffHHMM,
                kidPickupHHMM: profile.kidPickupHHMM,
                trainingStartHHMM: preference == .custom
                    ? profile.trainingWindowStartHHMM
                    : preference.startHHMM,
                learningStartHHMM: profile.learningWindowStartHHMM
            )
        }
    }

    struct PlannerError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Resolves one parametric template entry into an absolute (start, end)
    /// pair. `stackedOffsetMinutes` is added when multiple blocks share an
    /// anchor on the same day so they don't collide.
    static func resolve(
        block: ParametricBlock,
        anchors: AnchorSet,
        stackedOffsetMinutes: Int
    ) throws -> (startHHMM: String, endHHMM: String) {
        let baseMinutes: Int
        switch block.anchor {
        case .explicit:
            guard let start = block.explicitStartHHMM, let end = block.explicitEndHHMM else {
                throw PlannerError(message: "explicit anchor missing startTime/endTime")
            }
            return (start, end)
        case .training:
            baseMinutes = parseHHMM(anchors.trainingStartHHMM)
        case .learning:
            baseMinutes = parseHHMM(anchors.learningStartHHMM)
        case .morning:
            baseMinutes = parseHHMM(anchors.wakeHHMM)
        case .preKidDrop:
            // Without a school run the block becomes a morning block an hour
            // after waking.
            if let drop = anchors.schoolDropMinutes {
                baseMinutes = drop - block.durationMinutes
            } else {
                baseMinutes = parseHHMM(anchors.wakeHHMM) + 60
            }
        case .postKidPickup:
            baseMinutes = anchors.afternoonMinutes
        case .evening:
            // Evening slot: midpoint between the afternoon slot (pickup, when
            // there is a school run) and bedtime. Gives a sensible
            // "after-dinner" slot for admin/reflection blocks when no
            // specific anchor fits.
            let bed = parseHHMM(anchors.bedtimeHHMM)
            baseMinutes = (anchors.afternoonMinutes + bed) / 2
        }
        let startMinutes = baseMinutes + (block.offsetMinutes ?? 0) + stackedOffsetMinutes
        let endMinutes = startMinutes + block.durationMinutes

        // Defensive clamps: never start before 00:00, never end after 23:59.
        let safeStart = max(0, min(startMinutes, 23 * 60 + 59))
        let safeEnd = max(safeStart + 1, min(endMinutes, 23 * 60 + 59))
        return (formatHHMM(safeStart), formatHHMM(safeEnd))
    }

    /// Resolves every block in a parametric template. Stacks blocks that
    /// share the same (dayOfWeek, anchor) tuple by adding a 30-minute
    /// offset per additional block so they don't overlap.
    static func resolveAll(
        templateBlocks: [ParametricBlock],
        anchors: AnchorSet
    ) throws -> [ResolvedBlock] {
        // Preserve template ordering within each (day, anchor) bucket so
        // stacking respects the JSON author's intent.
        var stackCounters: [String: Int] = [:]
        var output: [ResolvedBlock] = []
        for block in templateBlocks {
            let key = "\(block.dayOfWeek)-\(block.anchor.rawValue)"
            let index = stackCounters[key, default: 0]
            stackCounters[key] = index + 1
            // Explicit-anchor blocks don't stack: their start times are
            // already wall-clock and should appear at the literal time.
            let stack = block.anchor == .explicit ? 0 : index * 30
            let (start, end) = try resolve(block: block, anchors: anchors, stackedOffsetMinutes: stack)
            output.append(ResolvedBlock(
                dayOfWeek: block.dayOfWeek,
                startHHMM: start,
                endHHMM: end,
                activity: block.activity,
                type: block.type,
                module: block.module
            ))
        }
        return output.sorted { lhs, rhs in
            if lhs.dayOfWeek != rhs.dayOfWeek { return lhs.dayOfWeek < rhs.dayOfWeek }
            return lhs.startHHMM < rhs.startHHMM
        }
    }

    static func parseHHMM(_ s: String) -> Int {
        let parts = s.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return 0 }
        return h * 60 + m
    }

    /// "HH:MM" as minutes after midnight, nil for an empty or invalid time.
    static func parseOptionalHHMM(_ s: String) -> Int? {
        let parts = s.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return h * 60 + m
    }

    static func formatHHMM(_ minutes: Int) -> String {
        let safe = max(0, min(minutes, 23 * 60 + 59))
        return String(format: "%02d:%02d", safe / 60, safe % 60)
    }
}

/// One entry in a v2 parametric schedule template JSON file.
struct ParametricBlock: Decodable, Sendable {
    enum Anchor: String, Decodable, Sendable {
        case explicit
        case training
        case learning
        case morning
        case preKidDrop = "pre_kid_drop"
        case postKidPickup = "post_kid_pickup"
        case evening
    }

    let dayOfWeek: Int
    let anchor: Anchor
    let durationMinutes: Int
    let offsetMinutes: Int?
    let activity: String
    let type: String
    let module: String?
    let explicitStartHHMM: String?
    let explicitEndHHMM: String?

    init(dayOfWeek: Int,
         anchor: Anchor,
         durationMinutes: Int,
         offsetMinutes: Int? = nil,
         activity: String,
         type: String,
         module: String? = nil,
         explicitStartHHMM: String? = nil,
         explicitEndHHMM: String? = nil) {
        self.dayOfWeek = dayOfWeek
        self.anchor = anchor
        self.durationMinutes = durationMinutes
        self.offsetMinutes = offsetMinutes
        self.activity = activity
        self.type = type
        self.module = module
        self.explicitStartHHMM = explicitStartHHMM
        self.explicitEndHHMM = explicitEndHHMM
    }

    enum CodingKeys: String, CodingKey {
        case dayOfWeek, anchor, durationMinutes, offsetMinutes, activity, type, module
        case explicitStartHHMM = "startTime"
        case explicitEndHHMM = "endTime"
    }
}

struct ResolvedBlock: Sendable, Equatable {
    let dayOfWeek: Int
    let startHHMM: String
    let endHHMM: String
    let activity: String
    let type: String
    let module: String?
}

struct ParametricScheduleFile: Decodable, Sendable {
    let version: Int
    let description: String?
    let blocks: [ParametricBlock]
}
