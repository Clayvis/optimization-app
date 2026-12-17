# CI speed and guards handoff (2026-12-17)

Branch `claude/ci-speed`, base commit 62ced5d. No Swift source changed.

## Scope

Shorten the iOS CI run, make the local guards actually run, and correct stale
target docs.

## Files changed

- `.github/workflows/ios-ci.yml`
  - The Release build of the checked-in project moved out of the iPhone 18 Pro
    leg into its own job, `Release build (checked-in project)`, which runs
    beside the matrix. Same runner image and Xcode select step, own warning
    gate over its log, own log artifact. It plants a placeholder
    `.dev-secrets/anthropic_key.txt` before building and then fails if any
    `anthropic_key*` file is in the Release products.
  - Matrix legs: `xcodebuild build-for-testing` (every target, both legs,
    coverage off), then `xcodebuild test-without-building` into the same
    result bundle, appending to the same log. The Duo leg adds
    `-skip-testing:PersonalOptimizationTests` through `matrix.include`, so it
    runs only the UI tests. Check names are unchanged:
    `Build and test (iPhone 18 Pro)` and `Build and test (iPhone Duo)`.
  - `-enableCodeCoverage NO` on both commands (project.yml unchanged).
  - The warning gate now calls `scripts/check_warnings.sh` (same exceptions).
  - Boot simulator and failure-details steps are byte-identical to main.
- `scripts/check_warnings.sh` (new, mode 755): the shared zero-warning filter.
- `scripts/pre_push_test_gate.sh`: guards called with `bash` unconditionally,
  `-only-testing:PersonalOptimizationTests`, coverage off, warning filter via
  `check_warnings.sh` (it only matched the Xcode 26 wording before), unused
  `PIPESTATUS` line removed.
- `scripts/check_schema_parity.sh`: mode 644 to 755; the DailyLog,
  Asia/Tokyo and Timer scans now include `PersonalOptimizationWatchComplications`
  and `PersonalOptimizationLiveActivity` (CT-1 already did).
- `ARCHITECTURE.md`: removed the nonexistent Widgets target and scheme, listed
  the real six targets and two shared schemes, fixed the unit-test command.

## Verified here (no macOS)

- YAML parses; actionlint reports only the custom `xcode-27` runner label.
- `check_schema_parity.sh` passes with the two new directories, and a probe
  file in the complications folder tripped all three widened scans.
- `check_warnings.sh` tested on sample logs (both App Intents wordings and the
  Invalid frame line pass, a real warning fails, missing logs are skipped).
- CI itself is pending.

## Known risks

- The Release job is a new check name. Unless it is added to the required
  checks on main, a Release build failure no longer blocks a merge (before,
  it failed `Build and test (iPhone 18 Pro)`).
- `build-for-testing` then `test-without-building` is new here; if the
  xctestrun lookup misbehaves on Xcode 27.2 the test step fails fast.
- The iPhone 18 Pro leg's Debug build may lose a little time that it used to
  gain from caches warmed by the Release build on the same machine.

## Next steps

- Add `Release build (checked-in project)` to the required checks.
- Consider the xcodegen drift check and the duplicate push plus pull_request
  runs described in the PR.
