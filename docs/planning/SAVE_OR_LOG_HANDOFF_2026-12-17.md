# Save-or-log handoff (2026-12-17)

Branch `claude/save-or-log`, base commit d52f722. Draft PR "Report failed saves instead of hiding them".

## Scope

Replace every `try? <context>.save()` in app and watch code with a fail-soft helper that logs the failure. No behavior change otherwise: no new throws, no UI change, no @Model change.

## Changed

1. `PersonalOptimization/Services/SwiftDataHelpers.swift`: new `ModelContext.saveOrLog(file:line:) -> Bool`, `@discardableResult`. It calls `try save()` and on failure logs through `Logger.persistence` with `#fileID` and `#line`, then returns false. Same shape and isolation as `fetchOrEmpty` (a plain, nonisolated `ModelContext` extension method, same `file: String` / `line: Int` defaults, same log format).
2. 41 call sites in 25 files now call `<context>.saveOrLog()`. Context names covered: `modelContext`, `context`, `ctx`, `container.mainContext`, `modelContainer.mainContext`. The trailing `// MARK: try? ...` justification comments on those lines were dropped since no `try?` remains there. The block comment above the save in `CharacterStateService.recompute` was reworded to match.
3. One unit test, `SwiftDataHelpersTests.test_saveOrLog_persistsAndReturnsTrue` (happy path; os.Logger output is not asserted, same as the fetch helper tests).
4. `project.yml`: removed the stale `LearningReminderInstaller.swift` exclude from the watch target's SharedLearning source (the file was deleted in 9ce5333). The committed pbxproj had no reference to that file, so no pbxproj change.

## Target membership

`SwiftDataHelpers.swift` and `Logger+Categories.swift` are already compiled into the iOS app, the watch app and the watch complications extension (project.yml and pbxproj agree: three `SwiftDataHelpers.swift in Sources` build files). Every changed file is in one or more of those targets:

- iOS only: everything under `PersonalOptimization/` except the three below.
- iOS + watch + complications: `CharacterStateService.swift`, `AdaptiveNotificationTiming.swift`.
- iOS + watch: `SessionLifecycleService.swift`.
- Watch: `PersonalOptimizationWatch/Views/LearningWatchView.swift`.

The Live Activity extension does not compile any changed file, so no target membership change was needed.

## Left as is

- `try? context.save()` in `PersonalOptimizationTests` (10 sites). Test code, out of scope.
- There is no `Shared/` directory in the repo; shared code lives under `PersonalOptimization/` and is pulled into other targets by project.yml.

## Verified here (guards only, no compiler)

`check_schema_parity.sh`, `check_assets.sh`, `git diff --check origin/main` and `balance.py` on every changed Swift file. `check_warnings.sh` needs xcodebuild logs and was not run. CI pending.

## Known risks

- No Swift toolchain here. The helper is a synchronous, nonisolated method on `ModelContext`, like the existing fetch helpers, so it is callable from @MainActor code and from the background contexts that already called `save()`.
- `test_saveOrLog_persistsAndReturnsTrue` asserts `ctx.hasChanges == false` after the save. If CI shows SwiftData reporting otherwise for an in-memory store, drop that one assertion.

## Next steps

Wait for CI on the draft PR. Optional follow-up: move test-code `try? context.save()` to `try context.save()` so test setup failures fail loudly.
