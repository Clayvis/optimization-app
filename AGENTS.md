# AGENTS.md

Start here if you are an AI agent (Claude Code, Codex, Cursor or any other) picking up this repo. It is the current map of the project as of 2026-12-26. `CLAUDE.md` holds the owner's standing rules; where an older section of `CLAUDE.md` or a root spec disagrees with this file about how the code works today, this file and the code win.

## 1. Read order

1. This file.
2. `CLAUDE.md`: standing rules (retention, error handling, no third-party packages, communication style, design principles). Some sections date from the original bootstrap plan and are history, see section 9.
3. The newest handoffs in `docs/planning/` (sorted by date in the file name). `docs/planning/UI_SWEEP_HANDOFF_2026-12-19.md` is the latest full picture of the app's behavior.
4. `docs/planning/APP_STORE_SUBMISSION_CHECKLIST.md` before anything that touches privacy, App Store or release prep.
5. `ARCHITECTURE.md`, `DATA_MODELS.md`, `TESTING.md`, `SECURITY.md` for depth.

## 2. Owner rules for agents

- The owner is Clay (GitHub `Clayvis`). Nothing merges to `main` without his explicit yes for that PR. A GitHub comment, a bot or an earlier yes for another PR is not his yes.
- Open every PR as a draft. Do not approve, rebase, amend or force-push shared branches. To update a PR with `main`, merge `main` into it.
- Never skip, disable or quarantine a test to get CI green. Find the root cause. A job gets at most one re-run for a known infrastructure failure (section 6).
- Nothing in App Store Connect, the Apple developer portal or TestFlight without his yes.
- Retention is permanent. No code path may delete user data except an explicit user action (full list in `CLAUDE.md`, Data Retention).
- No third-party Swift packages. Apple frameworks only. A new dependency needs a decision note and his approval.
- Every implementation task gets a dated handoff under `docs/planning/` (standing instruction since 2026-09-28): scope, base commit, files changed, what was verified, known failures, next steps.
- User-facing text and anything written to Clay: no em dashes, no emojis, no filler. Direct and dense.
- Don't start unrelated work without his ask.

## 3. What the app is

Native iOS 18+ and watchOS 11+ SwiftUI app for a daily protocol: schedule, fasting, hydration, nutrition, training (lift, swim, basketball, custom), body composition (InBody), biomarkers, learning, a mascot character, an optional AI coach and analytics. Built for Clay first, and since 2026-12-18 set up so anyone can install and tailor it (onboarding, body info, time anchors, weekly goal). It is prepared to App Store standard but not submitted.

Bundle IDs (prefix `com.rawlins`):

| Target | Bundle ID |
|---|---|
| iOS app `PersonalOptimization` | `com.rawlins.PersonalOptimization` |
| Watch app `PersonalOptimizationWatch` | `com.rawlins.PersonalOptimization.watchkitapp` |
| Live Activity `PersonalOptimizationLiveActivity` | `com.rawlins.PersonalOptimization.liveactivity` |
| Complications `PersonalOptimizationWatchComplications` | `com.rawlins.PersonalOptimization.watchkitapp.complications` |
| App Group | `group.com.rawlins.PersonalOptimization` |

Test targets: `PersonalOptimizationTests` (unit) and `PersonalOptimizationUITests` (UI).

## 4. Architecture map

- **Code layout.** `PersonalOptimization/Models` (SwiftData `@Model` types and `SchemaV1` to `SchemaV14`, `AppSchema.swift`), `Modules/<Area>` (Biomarkers, BodyComposition, Character, Engagement, Fasting, Hydration, Learning, Nutrition, Schedule, Training), `Services`, `Views`, `Components`, `AppIntents`. The Watch target is `PersonalOptimizationWatch` (`Services`, `Views`). Several files are compiled into both targets; check `project.yml` sources.
- **Schema.** Current schema is `SchemaV14`. A model change needs a new `SchemaVN`, a migration stage in `AppSchema.swift`, and `scripts/check_schema_parity.sh` must pass (it blocks stray `SchemaVN.self` references, ad-hoc `DailyLog` inserts and hard-coded `Asia/Tokyo`).
- **Storage and sync (since 2026-12-18).** SwiftData is local only (`cloudKitDatabase: .none`, App Group store). There is no iCloud copy of data. The iPhone is the source of truth. `PhoneSyncCoordinator` (iPhone) and `WatchSyncCoordinator` (Watch) sync over WatchConnectivity. The Watch keeps a replica: `WatchSnapshotApplier` replaces Watch rows inside the snapshot window with the iPhone's copy, never touches an unfinished workout session, and defers snapshots and history while a Watch workout is open (`WatchWorkoutRouter.isWorkoutOpen`). Watch edits go to the iPhone through the Watch outbox. Settings > Data export is the user's backup. Removing the old iCloud copy of Clay's data is a separate step that needs his yes.
- **Day boundaries.** Use `UserCalendar.current(modelContext:)` (or the context-free twin) for every day calculation. It is Gregorian in the device time zone. Do not use `Calendar.current` (follows the user's calendar setting) or a pinned `Asia/Tokyo`.
- **Workout suggestions.** `CoachService.prescribeTodaysWorkout()` (`Modules/Engagement/CoachService+WorkoutPlan.swift`) builds today's `PrescribedWorkout`. With no API key or no consent it uses `LocalWorkoutPlanner`. A suggestion nobody started is rebuilt when its fingerprint (recovery, time budget, Achilles limits) changes. `DailyWorkoutCard.ensurePlan` calls it when Today loads. A suggestion is only a suggestion: no countdown, no hard start time, no Live Activity until the user starts it.
- **Optional AI coach.** `ClaudeAPIClient` calls the Anthropic API directly, only with the user's own key (Keychain) and explicit consent. The Release build must not contain a dev API key; CI checks this.
- **Live Activities.** Fasting and workout timers (`PersonalOptimizationLiveActivity`). Leftover workout activities are ended at launch (`WorkoutLiveActivityController.endLeftover`).
- **Logging.** `os.Logger` categories in `Services/Logger+Categories.swift`. No `print()`.

## 5. Build and CI

- **Workflow:** `.github/workflows/ios-ci.yml`, triggered by pull requests to `main` and pushes to `main` and `claude/**`. Runner image `xcode-27`, Xcode 27.2, iOS 27.2 simulators.
- **Jobs:**
  1. Release build of the checked-in `PersonalOptimization.xcodeproj` (what Xcode Cloud and TestFlight use), plus a check that no dev API key ships.
  2. Build and test on `iPhone 18 Pro`: unit tests and UI tests.
  3. Build and test on `iPhone Duo`: UI tests only (`-skip-testing:PersonalOptimizationTests`). The Duo's inner display is the regular-width iPhone layout.
- **Zero-warning gate:** `scripts/check_warnings.sh` fails any job whose build log has a warning. It skips XCTest's "Invalid frame dimension (negative or non-finite)" notice for UI tests (caused by keyboard Done toolbars), nothing else.
- **Two project sources.** The test legs regenerate the project with XcodeGen from `project.yml`; the Release leg builds the checked-in `.pbxproj` as committed. A new or removed source file must be reflected in both `project.yml` (if it changes target membership) and the checked-in `.pbxproj`, or the Release build fails.
- **Time and concurrency.** A full run takes about 45 minutes. Runners are limited. A push to a PR branch starts both a `push` and a `pull_request` run for the same commit. They share one concurrency group, keyed by the branch name, so the later one (normally the `pull_request` run) cancels the other by itself; the cancelled run's jobs show as cancelled checks on the commit and are not failures. A newer push cancels the older run for the same branch, and so does a manual run of the workflow on that branch.

## 6. Before you push, and reading CI

Run from the repo root:

```sh
bash scripts/check_schema_parity.sh
bash scripts/check_assets.sh          # app icons must have no alpha channel
git diff --cached --check
SKIP_TESTS=1 git push                 # pre-push hook runs the guards; drop SKIP_TESTS on a Mac to run unit tests
```

Install the hook once with `scripts/install_git_hooks.sh`. Without a Mac, CI is the only place the Swift code compiles, so keep changes small and grep for every call site you touch.

Known infrastructure failures. Each gets one re-run of that job after the run completes; a second failure means look for a real cause:

- "Failed to terminate"
- "does not have a process ID"
- "Timed out while launching application via Xcode" (seen on the first iPhone 18 Pro UI test)
- "Activation point invalid"
- "The job was not acquired by Runner of type hosted even after multiple attempts" (the job is cancelled after about 20 minutes in the queue without ever starting; seen on the iPhone Duo leg on 2026-12-26 and 2026-12-27)

## 7. Test conventions and quirks

- **Fixtures.** UI tests launch with `--ui-testing` (in-memory store, a seeded profile) plus optional fixtures in `PersonalOptimizationApp.swift`: `--ui-testing-onboarding`, `--ui-testing-mascot`, `--ui-testing-repeat-meals`, `--ui-testing-barcode-food`, `--ui-testing-seeded-schedule`, `--ui-testing-suggested-lift`.
- **Screen walk.** `PersonalOptimizationUITests/ScreenWalkTests.swift` opens every tab and Dojo screen and checks for error banners. Its `open()` helper re-reveals a row and taps again when a list jumps (the Settings list does this on the Duo).
- **Wait, don't assert immediately.** For state that changes after typing or loading (for example a button becoming enabled), wait with `XCTNSPredicateExpectation` instead of checking at once.
- **Midnight.** CI simulators run on UTC. A test that starts just before 00:00 UTC and reaches Today after it will see the app correctly plan a new suggested workout for the new day, replacing a fixture dated the previous day. Mark the suggested-workout preview by stable identifiers (for example `lift.startWorkout`), not by fixture exercise names.
- **Accessibility identifiers.** Prefer identifiers (`today.planExercises`, `lift.startWorkout` and so on) over visible text, which changes with copy edits.

## 8. Behavior decisions to keep (owner's calls)

These are deliberate. Don't "fix" them without Clay's ask:

- A suggested workout has no countdown and no hard time (2026-12-18).
- One fast per day (`FastingError.alreadyLoggedToday`); an open fast older than 7 days is not treated as in progress.
- Session elapsed time caps at 240 minutes (`SessionElapsed.staleCapMinutes`).
- A bedtime after midnight is not supported in time anchors (`ScheduleAnchorDraft.validationMessage`).
- Reminders follow `profile.wakeHHMM`.
- Health data stays on each device; no iCloud (2026-12-18).

Open owner decisions from the UI sweep (listed in the sweep handoff): the 240-minute cap, one fast per day, re-showing consent for daylight minutes, bedtime after midnight, Sick-off grace entries.

## 9. Stale parts of older docs

- `CLAUDE.md` Bootstrap Sequence, Execution Loop, milestone Quality Gates and `.work/` conventions describe the original M1 to M7 build plan. The milestones are done; work now runs as small PRs with CI as the gate.
- `CLAUDE.md` File Layout is the planned layout, not the real one. Use section 4 here or `ls`.
- `CLAUDE.md` Bundle ID section's `<YOUR-TEAM>` placeholders resolve to `com.rawlins` (section 3).
- "Single user" in older specs: the app now supports any user, though Clay remains the only one.
- Older docs mentioning CloudKit or iCloud sync predate 2026-12-18.

## 10. Privacy and App Store prep

- Privacy policy: `docs/PRIVACY_POLICY.md`, bundled and shown in Settings > Data and about > About. Contact is clayvis27@gmail.com once PR 54 merges.
- `PersonalOptimization/Services/AppLinks.swift`: `privacyPolicy` (empty until the policy is hosted, so About shows the bundled copy) and `supportEmail` (clayvis27@gmail.com).
- Privacy manifests: `PersonalOptimization/PrivacyInfo.xcprivacy` and `PersonalOptimizationWatch/PrivacyInfo.xcprivacy`. Update them when adding HealthKit types or network use.
- Checklist and remaining steps: `docs/planning/APP_STORE_SUBMISSION_CHECKLIST.md` (hosting the policy, App Store Connect entries, screenshots). Clay does not plan to submit yet; keep the app at that standard.

## 11. State as of 2026-12-26

- `main` at `8eba1c0` passed the Release build and both phones after the UI sweep (PRs 47 to 53).
- PR 54 (`claude/finish-open-items`): privacy policy contact clayvis27@gmail.com. Green, waiting on Clay's merge yes.
- PR 55 (`claude/grand-line-skin`): an owner-only, switchable pirate adventure theme with its own sprite folder, built in a separate thread. That work keeps its own docs; don't change its files from here.
- Branch `claude/ui-sweep-combined`: a CI-only branch from the UI sweep, never merged, safe to delete. Agents could not delete it (GitHub API write blocked); Clay can delete it on the repo's Branches page.
