# DATA_MODELS.md

Complete SwiftData model definitions. Locked. Claude Code implements these exactly. Adding fields, removing fields, or changing types requires a decision record.

Place each `@Model` in its own file under `PersonalOptimization/Models/`.

---

## UserProfile.swift

```swift
import Foundation
import SwiftData

@Model
final class UserProfile {
    var name: String
    var dob: Date
    var sex: String                  // "male" | "female"
    var heightInches: Double
    var weightLbs: Double
    var timezone: String             // IANA, e.g. "Asia/Tokyo"
    var fastWindowStartHour: Int     // 22 = 22:00
    var fastWindowEndHour: Int       // 10 = 10:00
    var bottleSizeOz: Double         // default 32
    var anthropicModel: String       // a ClaudeModel id: "claude-sonnet-5-6" | "claude-opus-5-6" | "claude-haiku-5-5", or an earlier one a profile stored
    var rolloutPhase: Int            // 1 = weeks 1-2 fast schedule, 2 = weeks 3+
    var notificationBundling: Bool   // false = individual alerts, true = morning summary
    var mascotEnabled: Bool          // M6.5: hide mascot if user prefers
    var reducedMotion: Bool          // App-level override of system reduced-motion

    init(name: String = "", dob: Date = .distantPast, sex: String = "male") {
        self.name = name
        self.dob = dob
        self.sex = sex
        self.heightInches = 74
        self.weightLbs = 205
        self.timezone = "Asia/Tokyo"
        self.fastWindowStartHour = 22
        self.fastWindowEndHour = 10
        self.bottleSizeOz = 32
        self.anthropicModel = "claude-sonnet-4-6"
        self.rolloutPhase = 1
        self.notificationBundling = false
        self.mascotEnabled = true
        self.reducedMotion = false
    }
}
```

---

## ScheduleBlock.swift

```swift
import Foundation
import SwiftData

@Model
final class ScheduleBlock {
    var dayOfWeek: Int               // 1=Mon ... 7=Sun (ISO 8601)
    var startTime: String            // "HH:mm" 24h JST
    var endTime: String              // "HH:mm"
    var activity: String
    var typeRaw: String              // BlockType.rawValue
    var module: String?              // "lift_a", "basketball", "japanese", etc.
    var isOverride: Bool             // true if user customized for this date
    var overrideDate: Date?          // populated when isOverride == true

    var type: BlockType { BlockType(rawValue: typeRaw) ?? .other }

    init(dayOfWeek: Int, startTime: String, endTime: String, activity: String, type: BlockType, module: String? = nil) {
        self.dayOfWeek = dayOfWeek
        self.startTime = startTime
        self.endTime = endTime
        self.activity = activity
        self.typeRaw = type.rawValue
        self.module = module
        self.isOverride = false
        self.overrideDate = nil
    }
}

enum BlockType: String, Codable {
    case transit, training, study, learning, admin, recovery, other
}
```

---

## DailyLog.swift

```swift
import Foundation
import SwiftData

@Model
final class DailyLog {
    @Attribute(.unique) var date: Date     // midnight in user's local TZ
    var fastStart: Date?
    var fastEnd: Date?
    var fastBrokeEarly: Bool
    var fastBreakReason: String?
    var waterOz: Double
    var electrolyteSessions: Int
    var japaneseMinutes: Int
    var guitarMinutes: Int
    var courseworkMinutes: Int
    var subjectiveEnergy: Int?       // 1-10
    var achillesPain: Int?           // 1-10
    var sleepHours: Double?          // from HealthKit
    var restingHR: Int?              // from HealthKit
    var hrvRmssd: Double?            // from HealthKit
    var weightLbs: Double?           // from HealthKit or manual
    var notes: String?

    init(date: Date) {
        self.date = Calendar.current.startOfDay(for: date)
        self.fastBrokeEarly = false
        self.waterOz = 0
        self.electrolyteSessions = 0
        self.japaneseMinutes = 0
        self.guitarMinutes = 0
        self.courseworkMinutes = 0
    }
}
```

---

## LiftSession.swift

```swift
import Foundation
import SwiftData

@Model
final class LiftSession {
    var date: Date
    var template: String             // "Lift A" | "Lift B"
    @Relationship(deleteRule: .cascade, inverse: \LiftExercise.session)
    var exercises: [LiftExercise]
    var totalVolumeLbs: Double
    var durationMinutes: Int
    var avgHR: Int?
    var notes: String?

    init(date: Date, template: String) {
        self.date = date
        self.template = template
        self.exercises = []
        self.totalVolumeLbs = 0
        self.durationMinutes = 0
    }
}

@Model
final class LiftExercise {
    var name: String
    var orderIndex: Int
    @Relationship(deleteRule: .cascade, inverse: \LiftSet.exercise)
    var sets: [LiftSet]
    var rpe: Int?                    // 1-10 perceived exertion
    var session: LiftSession?

    init(name: String, orderIndex: Int) {
        self.name = name
        self.orderIndex = orderIndex
        self.sets = []
    }
}

@Model
final class LiftSet {
    var weightLbs: Double
    var reps: Int
    var restSeconds: Int?
    var orderIndex: Int
    var exercise: LiftExercise?

    init(weightLbs: Double, reps: Int, orderIndex: Int) {
        self.weightLbs = weightLbs
        self.reps = reps
        self.orderIndex = orderIndex
    }
}
```

---

## BasketballSession.swift

```swift
import Foundation
import SwiftData

@Model
final class BasketballSession {
    var date: Date
    var startTime: Date
    var endTime: Date
    var avgHR: Int?
    var maxHR: Int?
    var hrZoneMinutes: [String: Int] // "zone1": 12, "zone2": 45, ...
    var hydrationOz: Double
    var achillesPostScore: Int?      // 1-10 logged after session
    var notes: String?

    init(date: Date, startTime: Date, endTime: Date) {
        self.date = date
        self.startTime = startTime
        self.endTime = endTime
        self.hrZoneMinutes = [:]
        self.hydrationOz = 0
    }
}
```

---

## SwimSession.swift

```swift
import Foundation
import SwiftData

@Model
final class SwimSession {
    var date: Date
    var poolLengthMeters: Double     // configurable, default 25
    var laps: Int
    var totalMeters: Double
    var durationMinutes: Int
    var avgHR: Int?
    var location: String?            // "McTureous" | "Hansen"

    init(date: Date, poolLengthMeters: Double = 25) {
        self.date = date
        self.poolLengthMeters = poolLengthMeters
        self.laps = 0
        self.totalMeters = 0
        self.durationMinutes = 0
    }
}
```

---

## LabDraw.swift

```swift
import Foundation
import SwiftData

@Model
final class LabDraw {
    @Attribute(.unique) var date: Date
    var notes: String?
    var values: [String: Double]     // key from BiomarkerCatalog
    var sourcePdfFilename: String?   // for re-parsing if alias dictionary updates

    init(date: Date, values: [String: Double] = [:]) {
        self.date = date
        self.values = values
    }
}
```

---

## WearableEntry.swift

```swift
import Foundation
import SwiftData

@Model
final class WearableEntry {
    var date: Date
    var source: String               // "oura" | "whoop" | "garmin" | "apple" | "manual"
    var metrics: [String: Double]    // hrv_rmssd, resting_hr, sleep_score, etc.
    var notes: String?

    init(date: Date, source: String) {
        self.date = date
        self.source = source
        self.metrics = [:]
    }
}
```

---

## ProtocolEntry.swift

```swift
import Foundation
import SwiftData

@Model
final class ProtocolEntry {
    var date: Date
    var category: String             // "supplement", "lifestyle", "retest"
    var title: String
    var notes: String?
    var dose: String?
    var retestDate: Date?
    var completed: Bool
    var completedAt: Date?

    init(date: Date, category: String, title: String) {
        self.date = date
        self.category = category
        self.title = title
        self.completed = false
    }
}
```

---

## PomodoroSession.swift

```swift
import Foundation
import SwiftData

@Model
final class PomodoroSession {
    var date: Date
    var courseTag: String            // "PMGT 325"
    var workMinutes: Int             // 25 or 50
    var breakMinutes: Int            // 5 or 10
    var completedCycles: Int
    var notes: String?

    init(date: Date, courseTag: String, workMinutes: Int = 50, breakMinutes: Int = 10) {
        self.date = date
        self.courseTag = courseTag
        self.workMinutes = workMinutes
        self.breakMinutes = breakMinutes
        self.completedCycles = 0
    }
}
```

---

## AdminTask.swift

```swift
import Foundation
import SwiftData

@Model
final class AdminTask {
    var title: String
    var category: String             // "ssdi" | "vre" | "saas" | "other"
    var dueDate: Date?
    var completed: Bool
    var completedAt: Date?
    var notes: String?
    var createdAt: Date

    init(title: String, category: String) {
        self.title = title
        self.category = category
        self.completed = false
        self.createdAt = Date()
    }
}
```

---

## LearningStreak.swift

```swift
import Foundation
import SwiftData

@Model
final class LearningStreak {
    @Attribute(.unique) var module: String   // "japanese" | "guitar"
    var currentStreak: Int
    var longestStreak: Int
    var lastCompletedDate: Date?
    var totalMinutesAllTime: Int

    init(module: String) {
        self.module = module
        self.currentStreak = 0
        self.longestStreak = 0
        self.totalMinutesAllTime = 0
    }
}
```

---

## CharacterStateLog.swift (added at M6.5)

```swift
import Foundation
import SwiftData

@Model
final class CharacterStateLog {
    var timestamp: Date
    var stateRaw: String                 // CharacterState.rawValue
    var triggerReason: String            // human-readable why this state fired
    var durationSeconds: Int?            // populated when state ends

    init(timestamp: Date, state: CharacterState, triggerReason: String) {
        self.timestamp = timestamp
        self.stateRaw = state.rawValue
        self.triggerReason = triggerReason
    }
}

/// 8 character states. Each maps to one PNG asset in Assets.xcassets/Mascot/.
enum CharacterState: String, Codable, CaseIterable {
    case neutral       // default
    case thirsty       // hydration low (intensity scales urgency)
    case fasting       // in fast window
    case urgent        // block starting/late
    case proud         // streak hit milestone
    case disappointed  // streak broken / behind on goals
    case tired         // sleep/recovery low
    case achievement   // PR / weekly review hit all targets

    /// Asset Catalog image name for this state.
    var assetName: String {
        switch self {
        case .neutral: return "MascotNeutral"
        case .thirsty: return "MascotThirsty"
        case .fasting: return "MascotFasting"
        case .urgent: return "MascotUrgent"
        case .proud: return "MascotProud"
        case .disappointed: return "MascotDisappointed"
        case .tired: return "MascotTired"
        case .achievement: return "MascotAchievement"
        }
    }

    /// Precedence order. Earlier index wins when multiple states match.
    static let precedenceOrder: [CharacterState] = [
        .urgent, .achievement, .proud, .disappointed,
        .tired, .thirsty, .fasting, .neutral
    ]
}
```

---

## CharacterStateService.swift (added at M6.5)

`@Observable` service. Recomputes character state from all data sources every 30 seconds and on relevant SwiftData writes. Outputs current state to `currentState` property consumed by `CharacterView`.

```swift
import Foundation
import SwiftData
import Observation
import os

@Observable
@MainActor
final class CharacterStateService {
    static let shared = CharacterStateService()

    private(set) var currentState: CharacterState = .neutral
    private(set) var triggerReason: String = "default"

    private var modelContext: ModelContext?
    private var timer: Timer?
    private let logger = Logger.character

    private init() {}

    func start(modelContext: ModelContext) {
        self.modelContext = modelContext
        recompute()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.recompute() }
        }
    }

    func recompute() {
        guard let ctx = modelContext else { return }
        let candidates = evaluateAllStates(context: ctx)
        let resolved = resolvePrecedence(candidates)
        if resolved.state != currentState {
            logger.info("State transition: \(self.currentState.rawValue) -> \(resolved.state.rawValue) reason=\(resolved.reason, privacy: .public)")
            logTransition(to: resolved.state, reason: resolved.reason, context: ctx)
            currentState = resolved.state
            triggerReason = resolved.reason
        }
    }

    /// Evaluate all 8 states. Return all that match; resolvePrecedence picks winner.
    private func evaluateAllStates(context: ModelContext) -> [(state: CharacterState, reason: String)] {
        var results: [(CharacterState, String)] = []
        let now = Date()

        // Implementation queries SwiftData for:
        // - Today's DailyLog (water, fast times, sleep, HRV)
        // - Active ScheduleBlock (current block, next block timing)
        // - LearningStreak (Japanese, Guitar) for proud/disappointed
        // - LiftSession + SwimSession latest for achievement
        // - BasketballSession for Achilles concern (rolled into disappointed)
        // - UserProfile for fast window times
        //
        // Rules:
        // - urgent: nextBlock.start - now < 5 min AND nextBlock.module != nil
        //          OR currentBlock.end < now AND currentBlock not logged complete
        // - achievement: lift volume PR OR swim distance PR set today
        //                OR weekly review hit all 7 targets
        // - proud: any streak hit 7/30/100 milestone today
        // - disappointed: any streak broken in last 24h
        //                 OR Achilles pain >= 6 logged in last 48h
        //                 OR <50% hydration past 18:00
        // - tired: sleep_hours < 6 OR hrv down 20% from 7-day rolling avg
        // - thirsty: water_oz / expected_oz_for_time < 0.6
        //            (intensity: <0.3 increases visual urgency via state.intensity property)
        // - fasting: now in fast window
        // - neutral: fallback

        return results
    }

    private func resolvePrecedence(_ candidates: [(CharacterState, String)]) -> (state: CharacterState, reason: String) {
        for state in CharacterState.precedenceOrder {
            if let match = candidates.first(where: { $0.0 == state }) {
                return (state, match.1)
            }
        }
        return (.neutral, "default")
    }

    private func logTransition(to new: CharacterState, reason: String, context: ModelContext) {
        let log = CharacterStateLog(timestamp: Date(), state: new, triggerReason: reason)
        context.insert(log)
        try? context.save()
    }
}
```

---

## ModelContainer Setup

In `PersonalOptimizationApp.swift`:

```swift
import SwiftUI
import SwiftData

@main
struct PersonalOptimizationApp: App {
    let container: ModelContainer = {
        let schema = Schema([
            UserProfile.self,
            ScheduleBlock.self,
            DailyLog.self,
            LiftSession.self, LiftExercise.self, LiftSet.self,
            BasketballSession.self,
            SwimSession.self,
            LabDraw.self,
            WearableEntry.self,
            ProtocolEntry.self,
            PomodoroSession.self,
            AdminTask.self,
            LearningStreak.self,
            CharacterStateLog.self,
        ])
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .none
        )
        return try! ModelContainer(for: schema, configurations: [config])
    }()

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}
```

Replace `<YOUR-TEAM>` with Apple Developer reverse-domain identifier on first build.

As built, the container comes from `PersistenceBootstrap` (App Group store, `cloudKitDatabase: .none`, in-memory recovery if it cannot open). The store is local only; the iPhone and Watch sync directly over WatchConnectivity (see ARCHITECTURE.md, Sync). The M1 sample above originally mirrored to a CloudKit private database; that was removed on 2026-12-18.

## SchemaV2 (M3.5)

VersionedSchema migration. All changes are additive; no deletions, no field renames. Migration plan: lightweight, no custom migration logic required.

New @Model entities:
- StreakCounter
- WorkoutEvent
- CharacterStateLog (already spec'd; finally implemented at M3.5)
- CompletionHistory

New @Model entities (M4):
- ImplementationIntention
- WeeklyReflection

New fields on existing models:
- UserProfile: sickDayActiveUntil: Date?, travelModeActiveUntil: Date?, mascotEnabled: Bool, onboardingCompleted: Bool

Migration test: load a SchemaV1 store, open with SchemaV2 model container, verify all M1-M3 data is intact, verify new fields default correctly.

---

## SchemaV11 (Nutrition module, Phase 1)

Additive only. Spec: `docs/planning/NUTRITION_MODULE_HANDOFF.md`. Rationale for the
deviations from the spec's draft model: `.work/decisions/020-nutrition-module-data-model.md`.

New @Model entities:
- FoodItem: a loggable food (user-created, cached database hit, photo estimate). Per-serving macros; `useCount` / `lastUsed` maintained at log time.
- FoodEntry: one logged food on one day. Day-keyed (`date` = user-calendar start of day, like WorkoutEvent), macro snapshot at log time, `foodID` soft link, HealthKit sample UUIDs as CSV.
- SavedMeal / SavedMealItem: named groups of foods (cascade relationship, LiftSession pattern).
- NutritionTargets: daily targets in grams with `effectiveFrom` history.

Shared value types (`Models/NutritionMath.swift`, no SwiftData): MacroTotals, NutritionTargetValues,
NutritionDaySummary, NutritionFormat. They compile into the phone, watch, and complications targets.

No changes to existing entities. Lightweight migration from SchemaV10.

## SchemaV12 (InBody Progress Coach)

Additive only. Spec: `docs/planning/INBODY_PROGRESS_COACH.md`.

New @Model entity:
- InBodyScan: one body-composition scan (weight, skeletal muscle, lean mass, fat mass and percentage, optional visceral fat, total body water, ECW/TBW, BMR and five segmental lean masses). One scan per calendar day; re-imports by UUID are inert.

New default-valued fields:
- LiftExercise: progressionSets, progressionLowerReps, progressionUpperReps (double-progression targets).
- LiftSet: repsInReserve (optional; nil means not recorded, never assumed).

Shared value types (`Models/InBodyValues.swift`, `Models/HypertrophyRules.swift`): InBodyValues, BodyCompositionComparison, HypertrophyFocus (stored in UserProfile metadata under `inbody.focus`), training-set evidence and muscle guidance.

No personal baseline ships in the app; the user imports their own scans. Lightweight migration from SchemaV11.

## SchemaV13 (suggestion-linked workouts)

Additive only. LiftSession gains `sessionID: UUID?`: nil for rows created before V13, a new UUID for every session created after. PrescribedWorkout's existing `sessionUUIDString` stores the link, so a suggestion resumes and completes the exact workout the user logged. The released V12 workout graph (LiftSession, LiftExercise, LiftSet with the InBody progression and RIR fields) is frozen as nested classes in SchemaV12.swift; V13 uses the live classes.

Rule since the 2026-09-28 data-open failure: never change a persisted model class that a released VersionedSchema references. Freeze the released shape as nested classes in that schema first, add an independent fixture under PersonalOptimizationTests/Fixtures, and extend ReleasedStoreMigrationTests. An "old" store built from modified live classes hides real upgrade failures.

## SchemaV14 (per-workout effort and training load)

Additive only: `SchemaV14 = SchemaV13.models + [WorkoutEffortRecord]`, lightweight migration from V13. No existing model changes, so V13's live classes are its released shape (freeze them in SchemaV13.swift before any later edit). Spec: `docs/planning/DUO_WATCH_EFFORT_WOD_HANDOFF_2026-12-14.md`.

New @Model entity `WorkoutEffortRecord` (Models/WorkoutEffortRecord.swift). Every field is defaulted or optional and nothing is unique (the convention every model follows):

| Field | Type | Meaning |
|-------|------|---------|
| id | UUID | Record identity |
| startDate, endDate | Date | Workout window |
| activityRaw | String | `WorkoutEffortActivity`: lift, basketball, swim, custom, cardio, other |
| title | String | Display name |
| originRaw | String | `WorkoutEffortOrigin`: phone, watch, healthImport |
| sessionRef | String? | LiftSession.sessionID or WorkoutEvent.sourceID string for in-app sessions |
| hkWorkoutUUID | String? | HKWorkout UUID when the workout is in Health |
| durationSeconds | Double | endDate - startDate |
| activeKcal, avgHR, maxHR | Double? | Measured values; nil means not measured |
| zoneSecondsCSV | String | Seconds in zones 1-5 by % heart-rate reserve (Z1 < 60, Z2 60-70, Z3 70-80, Z4 80-90, Z5 >= 90) |
| userEffort | Double? | The user's 1-10 rating (Apple `workoutEffortScore`) |
| estimatedEffort | Double? | Apple `estimatedWorkoutEffortScore` |
| load | Double | Effort x minutes (session-RPE units), recomputed on every input change |
| loadBasisRaw | String | `WorkoutEffortLoadBasis`: userEffort, appleEffort, heartRate, default |
| supersededAt | Date? | Set when a better record of the same workout exists; queries skip it |
| createdAt | Date | Insert time |

The raw-value enums live in Models/WorkoutEffortKinds.swift (Foundation only, so the complications target and the pure engine share them).

Effort resolution (Modules/Training/TrainingLoad.swift): user rating, else Apple's estimate, else average %HRR mapped to 1 + 9 x clamp((hrr - 0.40) / 0.50), else the activity default (lift 6, basketball 7, swim 6, others 5). Max HR is the highest record max in the last 120 days when it beats Tanaka (208 - 0.7 x age, age from UserProfile.dob, else Health's date of birth), else Tanaka, default 185. Resting HR is the median of the last 7 DailyLog values, default 60.

Dedupe (WorkoutEffortService.reconcile): one live record per HKWorkout UUID; a record without a UUID matches a record of the same activity starting within 2 minutes (an in-app custom activity also matches a Health workout imported as cardio or other); two different UUIDs never merge. Kept record: user effort, then watch origin, then phone, then heart-rate data, then oldest. The kept record takes missing values from the others, which are superseded, never deleted. Reads collapse unreconciled duplicates the same way, so a load is never counted twice. Train's Today card finds a session's record by its session reference, else by the same matching activities within 2 minutes (the session's own activity first, then the nearest start), so a custom session's row still shows the effort, heart rate and zones of the Health record it merged into.

Load ratio (TrainingLoad.summary): last 7 days against the 28-day weekly average. The ratio, and so the spike and detraining flags, waits until load tracking covers the whole 4-week window. Tracking start (`TrainingLoad.trackingStart`, the same rule for the recovery gate, the planner, the coach, Train's week card and the InBody training load section) is the earliest live record, counted from its start for a session logged in the app or on the watch (its record is written as the session ends) and from `createdAt` for a Health import, and never earlier than the oldest workout. So the week of Health workouts the first launch imports (whose in-app sessions were never recorded) does not start tracking early, and the ratio first appears 4 weeks after records began. A JSON restore copies `createdAt`, so restored history keeps its coverage.

Health imports (WorkoutImportService) write or refresh one record per HKWorkout (statistics, zones from heart-rate samples, both effort scores). Workouts from this app's own watch app no longer create a WorkoutEvent on import (the watch's own event reaches the phone through the direct Watch sync); their effort record dedupes by UUID.

JSON backup: `workoutEffortRecords` (superseded rows included). Older backups without the key restore and leave current records untouched.

Phone sessions (stage 2, no model change). Ending a lift, swim, basketball or custom activity on the phone (with the optional 1-10 effort rating) saves the session's WorkoutEffortRecord in the same save as the session (origin phone, `sessionRef` = LiftSession.sessionID, else the WorkoutEvent's `sourceID`). The typed services now set `WorkoutEvent.sourceID` (lift: the session's `sessionID`; swim, basketball, custom: a new UUID shared with the record). Heart rate is then read from Health for the session window: the session's `avgHR` is Health's average for the whole session (never the last sample; nil when Health has no readings), basketball also gets `maxHR` and `hrZoneMinutes` ("zone1"-"zone5", whole minutes by % heart-rate reserve, the record's zones), and the record gets average, max and zone seconds. The record's `activeKcal` is measured energy only; a MET estimate stays on the session row (`CustomActivitySession.caloriesKcal`) and the Health workout as before. The phone record keeps `hkWorkoutUUID` nil so it still merges with the same workout imported from Apple's Workout app. Watch callers pass no effort input yet and write no record (stage 3).

Watch sessions (stage 3, no model change). The watch's live workout (HKWorkoutSession + HKLiveWorkoutBuilder) measures average and max heart rate from the builder's statistics, active energy, distance, and zone seconds accumulated from live heart-rate readings (same zone rule as Health imports; paused time never counts). Ending a lift, swim, basketball or custom activity on the watch saves the typed session with those values (`LiftSession.avgHR`, `SwimSession.avgHR`, `BasketballSession.avgHR`/`maxHR`/`hrZoneMinutes`, `CustomActivitySession.avgHR`/`caloriesKcal`) and, in the same save, a WorkoutEffortRecord with origin watch, the measured average, max, zones and energy, and `hkWorkoutUUID` = the saved HKWorkout. The ledger `WorkoutEvent.hkWorkoutUUID` is set to the same UUID, so a Health import of that workout never adds a second event or record (the records dedupe by UUID). `sessionRef` is LiftSession.sessionID, else the WorkoutEvent `sourceID` the watch chose (`SessionEffortInput.eventSourceID`) so the effort screen finds the record; the user's 1-10 rating then updates `userEffort` and is saved to Health as a `workoutEffortScore` related to the HKWorkout. A workout started without Health access saves the wall-clock duration with no heart rate (load from the activity default).

Explicit user deletions added in stage 3 (each confirmed or an undo): `LiftService.deleteSet` (watch Undo of a set in an unfinished workout) and `discardSession` on the four session services (watch Discard of an unfinished session; a finished session is never removed, and a lift's coach plan returns to suggested). Discard also discards the live HKWorkout, so nothing reaches Health. Discard is offered only while Health holds nothing for the workout: once End finished the HKWorkout (and the session save failed) or watchOS stopped the session and Health saved what was collected, only End is offered, because the phone imports that HKWorkout and counts its training load. An ended result not yet saved (interruption, or End followed by a failed save) is kept in the watch's UserDefaults beside the workout context (`liveWorkout.pendingResult`) and restored on the next launch, so End can still save the session with the measured summary and HKWorkout UUID; it is cleared when the session saves or is discarded. No new deletion. When that result is restored, the workout's screen reopens attached to it: no new Health workout starts, the original session and ledger IDs are kept, the clock stays at the measured active time, and End saves the session with the stored summary. A rating for a restored workout is related in Health by looking up the HKWorkout by its stored UUID; if Health does not have it, the rating stays on the watch and the screen says so. The watch refuses to start a new Health workout while a result its screen can still reach waits for End; a result whose context is gone is dropped at the next start with a log. A workout screen acts on the live Health workout only when it started that workout with Health or attached to it. A screen opened while watchOS hands back a workout, or started without Health, leaves that workout's context, recovery marker and waiting result alone, so the workout's own screen reopens when the other closes. When watchOS stops a session, End tapped during the save waits for it and saves that result; an interruption whose session End or Discard already tore down stores nothing. Discard is hidden while Health is saving the stop.

Hydration with real effort (stage 4, no model change).

- Target: `target = max(weekday-table minimum, rest minimum + training adjustment)` (Modules/Hydration/HydrationRules.swift). Adjustment = recorded minutes x rate by the record's effort (`load / minutes`, rounded to a whole step: 1-3 is 0.2 oz/min, 4-6 is 0.35, 7-10 is 0.5), rounded to whole ounces, capped at 48 oz. Inputs are the day's live WorkoutEffortRecords, duplicates of one workout counted once (`WorkoutEffortRecord.collapsingDuplicates`), and only records whose `createdAt` is before the day ended: a workout imported later never moves a past day's target. A day without records keeps its weekday target exactly, so streak (StreakService) and trend (TrendAnalyticsService) history before this change is unchanged. Every surface uses the same rule: Hydration screens (`HydrationService.targetRange`, range width kept above the raised floor), Today's progress bar, the protocol tally (DailySummaryService, ProtocolGoalSnapshot), the coach context, the watch complication.
- Day totals: `DailyLog.waterOz` stays a stored total, reconciled with the day's `HydrationEntry.effectiveOz` sum (HydrationRules.reconciledWaterOz): today follows the entry sum up or down; an older day is only raised to it; a day with no entries (logged before entries existed, or restored from a backup, which carries totals but not entries) is never rewritten. Runs after every log, edit and delete, on the watch's water hint (phone), and on the phone after it applies the watch's changes (HydrationSyncRepair, run by PhoneSyncCoordinator), together with `DailyLogStore.dedupe`, which runs there as well as once per install. The watch does neither; it takes the repaired rows from the phone's next snapshot. On a day with entries, dedupe merges water as the entry sum or the largest row, not the sum of rows (rows may already hold both devices' drinks); days without entries still add rows up. New DailyLog rows carry a random row ID in `metadataBlob` (`dailyLog.rowID`, set by `DailyLogStore.upsert`); dedupe keeps the earliest-dated row, then the smallest row ID, so the choice is stable from run to run (added when both devices deduped under CloudKit, where without it each kept its own row and both could end up as neutralized tombstones). A day whose canonical row would be picked by fetch order (the leading rows tie on date and have no row ID: older rows, restores) is merged only when `dedupe(resolvingRowsWithoutID:)` is true, which is the phone's default; the watch no longer dedupes. Merging also carries the duplicate's Rest day (`dailyWorkout.restDay` true) into the kept row before the tombstone is neutralized, unless the kept row already has a Rest day answer: an explicit off stays off. Nothing else in the duplicate's metadata moves (`activitySyncedAt` only labels the last Health refresh, which writes it again on the kept row), so dedupe rewrites the kept row's `metadataBlob` only to carry a Rest day. The earlier window in which a late CloudKit export of one device's merge could undo a Rest day change made on the other device is gone: only the phone dedupes, and the watch's rows in the snapshot window are replaced by the phone's.
- Electrolytes: an electrolyte drink is one `.electrolyte` HydrationEntry of the bottle's size, counted once, and it adds one to `electrolyteSessions` from any path (`logElectrolyte(servingOz:)`, Quick log with Electrolyte, an edit that changes the type). The phone's Electrolytes card asks for the bottle size; the watch has an Electrolytes switch for the next bottle.
- Basketball water: the phone and watch session screens log each +8 oz as its own HydrationEntry (note "basketball") at once, through HydrationService. `BasketballSession.hydrationOz` = water logged between start and end from any screen, plus any unlogged amount still passed to `endSession(hydrationOz:)` (bridged as before). Minus removes the latest entry that session's control logged (an explicit user undo through `HydrationService.deleteEntry`); water logged elsewhere is never removed.
- Apple Health water is not written: HydrationEntry has no stable identity field to tag a sample with (`HKMetadataKeyExternalUUID`) and to delete it by, and adding one needs a schema change. Open issue in the handoff.

Workout of the day (stage 5, no model change).

- `PrescribedWorkout.template` stays a JSON string. Plans written from this stage on (WorkoutPlan.Template, sorted keys) may carry: `exercises` (lifts: `name`, `muscleGroup` (MuscleGroup raw value), `sets`, `reps` (= `repsMin`, so older app versions still read it), `repsMin`, `repsMax`, `rir`, `weightLbs` (nil when there is no history), `restSec`, `note` such as "Progression: +5 lb"), `activityName` (custom plans), `intensityZone`, `durationMin`, `reason` (rest), `reasons` (2-4 "why today" lines), `estimatedMinutes`, `note` ("Coach offline, built from your history" on a fallback), `source` ("local-rules" or "coach") and `generatedWith` (`recovery`: normal, downgrade or rest; `minutes`: the time budget). Every key is optional; SuggestedLiftPlan still accepts rows with a single `reps` and ignores unknown keys. A still-suggested plan whose `generatedWith` no longer matches today's verdict or time budget is rebuilt; rows without it are left alone.
- `PrescribedWorkout.modelUsed` is "local-rules" for plans built on the phone (LocalWorkoutPlanner: no API key, or the coach failed or replied with something unusable).
- UserProfile metadata `dailyWorkout.goalMinutes` (and the matching local default) is now also the workout time budget, chosen on Today from 10/20/30/45/60 minutes; older values (5 from onboarding) keep working.
- Starting a plan (`LiftService.startSession(template:)`) writes the plan's rep range to `LiftExercise.progressionLowerReps/UpperReps` (a single target inside the exercise's own range from history keeps that range) and uses the history spelling of each exercise name, compared without case.

## Schema Versioning

From M1, all schemas use `VersionedSchema`:

```swift
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [UserProfile.self, ...] }
}
```

When a schema change is needed, create `SchemaV2`, `SchemaV3`, etc. and a `MigrationPlan`.

## Notes for Claude Code

1. All Date fields default to UTC. Convert to `UserProfile.timezone` only at display.
2. `[String: Double]` and `[String: Int]` dictionary fields require SwiftData Codable transformation. Use `@Attribute(.transformable(by: ...))` if SwiftData rejects them on first build, otherwise let SwiftData auto-handle.
3. `@Relationship(deleteRule: .cascade)` is critical for `LiftSession.exercises` and `LiftExercise.sets`. Inverse keypaths required.
4. `DailyLog.date`, `LabDraw.date`, and `LearningStreak.module` are uniqued. Inserting duplicates is a programmer error.
5. All relationships are optional or have a default (a CloudKit rule the schema was built to, kept so every schema version and migration stays the same shape). Keep new ones the same way.
6. `CharacterStateLog` is append-only. Never edit, only insert.
7. All models conform to Sendable automatically via SwiftData macros.
