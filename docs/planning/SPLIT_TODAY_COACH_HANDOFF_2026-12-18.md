# Split TodayView and CoachService handoff (2026-12-18)

Branch `claude/split-today-coach`, base commit 2c3fa09 (main). Draft PR "Split TodayView and CoachService into smaller files".

## Scope

Behavior-preserving split of the two largest source files so each piece is easier to read and change. Code is moved verbatim. No logic, identifier, accessibilityIdentifier string, @Model property, public API or isolation change. The only edits beyond moving are: one import block and one `extension ... {` wrapper per new file, one `// MARK:` line per extension file (the old `// MARK: - Sections` line in TodayView was dropped), and the access widenings listed below.

Out of scope and untouched: SettingsView.swift, JSONImportService.swift, HealthKitObserverService.swift, RootView.swift and every other source file. project.yml needs no change (the iOS target takes the whole `PersonalOptimization` directory; the watch target lists files and none of these are in it).

## Files

`PersonalOptimization/Views/` (was TodayView.swift, 1027 lines):

| File | Lines | Holds |
|------|------:|-------|
| TodayView.swift | 343 | Stored state, init, body, service bootstrap, mascot widget refresh, lapse and milestone refresh, grace banner, daily-goal Live Activity refresh, `cardioModules`, `weekdayTitle`, #Preview |
| TodayView+Health.swift | 143 | `healthSection`, HealthKit authorization refresh, status card, last-sync text, connect and sync |
| TodayView+Schedule.swift | 148 | `planSection`, schedule blocks card, block rows, block links, cardio destinations |
| TodayView+Insights.swift | 172 | `today`, `insightsSection`, insights stack, insights loading, readiness refresh, master metric card, `isSunday`, daily quote |
| TodayView+Streaks.swift | 166 | Streak strip, protect-today freeze action, streak chips |
| DayScoped.swift | 17 | `DayScoped` and its conditional Equatable and Sendable conformances (kept in the same file, as Sendable requires) |
| TodayInsightsContent.swift | 11 | `TodayInsightsContent` |
| TodayDisclosureSection.swift | 54 | `TodayDisclosureSection` |

`PersonalOptimization/Modules/Engagement/` (was CoachService.swift, 883 lines):

| File | Lines | Holds |
|------|------:|-------|
| CoachService.swift | 161 | `CoachServiceError`, stored properties, init, daily insight (`todayInsight`, `refresh`, `cachedInsight`, `generateAndPersist`, `mostRecentInsight`), `ensureProfile`, `jstCalendar`, `systemPrompt` |
| CoachService+Context.swift | 256 | `gatherFullContext` (both), `trainingLoadLine`, recent insights, lapse and recovery notes, `minutesAvailableToday`, `isoWeekday`, `gatherContext` |
| CoachService+WorkoutPlan.swift | 260 | `offlineNote`, `restrictedNote`, plan request coalescing (`PlanRequestKey`, `planRequestWaiters`), `prescribeTodaysWorkout`, `buildTodaysWorkout`, `saveLocalPlan`, `save`, `todaysPrescription`, prescription fetch and upsert, `jsonObjectText`, `parsePrescription`, `cleanReason` |
| CoachService+WeeklyProgram.swift | 114 | `generateWeeklyProgrammingPass`, `activeWeeklyProgram`, `programWeekStart`, weekly program fetch and upsert, `ParsedWeeklyProgram`, `parseWeeklyProgram`, `stripCodeFences` |
| CoachContext.swift | 89 | `CoachContext` |
| CoachAPIInvoking.swift | 24 | `CoachAPIInvoking`, `LiveCoachAPI` |

All 12 new files are added to the iOS app target only (PBXFileReference, PBXBuildFile, group child, `PersonalOptimization` Sources phase), matching the originals, which are iOS-only. Paths with `+` are quoted in the pbxproj, as `Logger+Categories.swift` already is.

## Access changes (private to internal)

TodayView, stored properties: `modelContext`, `latestSyncedLogs`, `unresolvedWriteFailures`, `streakCounters`, `now`, `logFeedback`, `hkSyncService`, `showingProtocolDetail`, `quoteService`, `dailyQuote`, `insightsContent`, `showingMemorySheet`, `insightsExpanded`, `planExpanded`, `healthExpanded`, `healthKitAuthorization`, `showingBodyInfoSheet`, `openedSuggestion`, `durabilityHeadline`, `cardioModules`.

TodayView, computed members: `profile`, `service`, `dailySummary`, `healthSection`, `activeHealthKitError`, `refreshHealthKitAuthorization()`, `planSection`, `insightsSection`, `refreshReadiness()`, `streakStrip`.

Types: `TodayDisclosureSection` (was `private struct`).

CoachService: stored `modelContext`, `timezone`, `api`, `now`, `logger`; methods `ensureProfile()`, `jstCalendar()`, `gatherFullContext(profile:historicalRange:planning:)`.

Still private: TodayView `scenePhase`, `profiles`, `nutritionTargets`, `characterService`, `pendingCelebration`, `scheduleService`, `summaryService`, and every helper used only in its own file; CoachService `cacheTTL`, `mostRecentInsight`, `generateAndPersist`, `PlanRequestKey`, `planRequestWaiters`, `buildTodaysWorkout` and the other single-file helpers.

The widened `gatherFullContext(profile:historicalRange:planning:)` overload has no default for `planning`, so existing two-argument and one-argument calls still resolve only to the public overload.

## Verified here (no Swift toolchain)

- `bash scripts/check_schema_parity.sh`, `bash scripts/check_assets.sh`, `git diff --check origin/main`: pass.
- `balance.py` on all 14 changed or new Swift files: balanced.
- Line multiset check: every non-blank line of the two original files appears exactly once across the new files (after removing the `private ` keyword), and the only extra lines are imports, extension wrappers, closing braces and the new MARK lines. So no symbol is declared twice and none was dropped.
- Cross-file private scan: no `private` member declared in one split file is referenced from another split file of the same type.
- pbxproj: each new file has 1 file reference, 1 build file, 1 group child and 1 Sources entry, all in the `PersonalOptimization` target; no 24-hex ID occurs only once.

## Not verified (needs Xcode)

- Compilation and zero warnings. Points to watch:
  - `static let offlineNote`, `static let restrictedNote` and `private static var planRequestWaiters` now sit in an extension of the `@MainActor` class. Members of an extension of a global-actor-isolated type inherit that isolation, so this should match the original; if Swift 6 flags `planRequestWaiters` as nonisolated global mutable state, mark that extension `@MainActor` explicitly.
  - TodayView extensions rely on `View` conformance making `TodayView` main-actor isolated, which extension members inherit. Same fallback: add `@MainActor` to the extension.
  - Unused imports (for example UIKit in TodayView.swift) are not warnings in Swift, so the import blocks were left generous.
- UI tests (`today.*`, `healthkit.*` identifiers) and unit tests (`CoachServiceTests`, `CoachServiceV2Tests`, `SurpriseInsightServiceTests` using `DayScoped`). Nothing they reference was renamed.

## Next steps

1. CI or local: `xcodebuild -scheme PersonalOptimization build` and `xcodebuild test -scheme PersonalOptimizationTests`; confirm zero warnings.
2. If an isolation diagnostic appears, apply the `@MainActor` extension fallback above (no other change needed).
3. Merge after review. Rebase conflicts are most likely in project.pbxproj if a parallel branch adds files to the Views or Engagement groups; resolve by keeping both sets of entries.

## Device-only checks

None beyond a quick look at Today (expand Health, plan and insights sections, protect-today button) and a coach plan refresh; behavior should be identical.
