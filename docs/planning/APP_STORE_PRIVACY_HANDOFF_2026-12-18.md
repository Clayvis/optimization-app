# APP_STORE_PRIVACY handoff (2026-12-18)

Branch: `claude/app-store-privacy`. Base commit: `6c08420` (origin/main, merge of PR #39).

## Scope

Code-side fixes from the App Store readiness audit (App Review Guidelines checked 2026-12-17) that need no owner decision:

1. AI consent (5.1.2(i), 5.1.3(i)): one-time consent sheet naming Anthropic and listing the data sent; a central gate in `ClaudeAPIClient`; Coach card shows a calm prompt instead of auto-calling; Settings > AI switch to withdraw.
2. Medical reminders (1.4.1): lab prompt no longer forbids a doctor note; doctor reminders on the Labs screen, under the AI lab read and in the Coach detail sheet; PhenoAge labelled as an estimate (Levine 2018).
3. Privacy manifests (ITMS-91053) for every bundle, with only the reasons the code needs.
4. Dev Anthropic key kept out of Release.
5. Widget uses `BuildConfig.appGroupID`.
6. Removed the invalid `NSUserNotificationUsageDescription` Info.plist key.
7. Privacy policy (`docs/PRIVACY_POLICY.md`), bundled and shown in Settings > About.
8. Feedback email routed through `AppLinks.supportEmail`.
9. `docs/planning/APP_STORE_SUBMISSION_CHECKLIST.md` for the non-code items and the two owner decisions.
10. Unit tests for the consent gate and the policy.

## Files changed

New:
- `PersonalOptimization/Services/AIConsent.swift`: consent store (UserDefaults, versioned: `ai.consent.grantedVersion`, `ai.consent.grantedAt`).
- `PersonalOptimization/Views/AIConsentSheet.swift`: `AIConsentSheet` and `AIConsentSettingsRow`.
- `PersonalOptimization/Services/AppLinks.swift`: `privacyPolicy` (empty), `supportEmail` (owner's Gmail, unchanged), `url(from:)` (https only).
- `PersonalOptimization/Views/PrivacyPolicyView.swift`: renders the bundled policy (title, headings, bullets, paragraphs).
- `PersonalOptimizationWatch/PrivacyInfo.xcprivacy` (UserDefaults CA92.1), `PersonalOptimizationLiveActivity/PrivacyInfo.xcprivacy` (UserDefaults 1C8F.1), `PersonalOptimizationWatchComplications/PrivacyInfo.xcprivacy` (UserDefaults CA92.1).
- `docs/PRIVACY_POLICY.md` (also the bundled resource `PRIVACY_POLICY.md`), `docs/planning/APP_STORE_SUBMISSION_CHECKLIST.md`, this handoff.
- `PersonalOptimizationTests/Services/AIConsentGateTests.swift`, `PersonalOptimizationTests/Services/PrivacyPolicyTests.swift`.

Modified:
- `Services/ClaudeAPIClient.swift`: `ClaudeAPIError.consentRequired`; `init(session:consentGranted:apiKeyProvider:)` seams; consent checked at the top of `complete(model: ClaudeModel ...)` and again in `singleCall` (the only place a URLRequest is built). The String overload and `LiveCoachAPI` go through the same path.
- `Modules/Engagement/Views/CoachInsightCard.swift`: no auto-call without consent, consent prompt, refresh asks first, doctor note in the detail sheet. The no-key message (line ~165) is untouched.
- `Modules/Engagement/Views/WeeklyProgramCard.swift`, `Views/Schedule/AI/ScheduleGenerationView.swift`: Generate shows the consent sheet first when needed.
- `Modules/Engagement/CoachService+WorkoutPlan.swift`: `consentRequired` saves the local plan with no "Coach offline" note (same as no key). The automatic daily plan therefore no longer sends health data until consent.
- `Views/TodayView+Insights.swift`: AI quote only with consent.
- `Modules/Biomarkers/Views/BiomarkersView.swift`: consent before Interpret, accurate "what is sent" copy (was "Values stay on device"), doctor notes, "est. bio age" and "PhenoAge estimate" with the Levine 2018 line.
- `Modules/Biomarkers/LabInterpretationService.swift`: prompt now ends with a doctor reminder; doc comment lists what is sent. The error message at line 12 is untouched.
- `Views/Settings/SettingsAISection.swift`: `AIConsentSettingsRow` at the top of the AI section.
- `Views/AboutView.swift`: Privacy policy row (hosted link when `AppLinks.privacyPolicy` is set, bundled copy otherwise); footer changed from "Nothing is shared with anyone" (inaccurate once the coach or barcode lookups run) to an accurate line.
- `Views/Settings/SettingsCoachingSections.swift`: mailto path from `AppLinks.supportEmail`.
- `PersonalOptimizationLiveActivity/MascotHomeWidget.swift`: `BuildConfig.appGroupID`. `BuildConfig.swift` is now compiled into the Live Activity target, and its Info.plist carries `TeamBundlePrefix`.
- `PersonalOptimization/PrivacyInfo.xcprivacy`: collected types are now `Health`, `Fitness`, `OtherUserContent` (the old `NSPrivacyCollectedDataTypeHealthFitness` is not an Apple value, so Xcode's privacy report could not read it); UserDefaults reasons CA92.1 and 1C8F.1; removed FileTimestamp, SystemBootTime and DiskSpace after grepping every target for `systemUptime`, `mach_absolute_time`, `volumeAvailableCapacity`, `NSFileSystemFreeSize`, `statfs`, `stat(`, `creationDate`, `modificationDate`, `attributesOfItem`, `resourceValues`, `*DateKey` and similar (no hits).
- `PersonalOptimization/Info.plist`, `project.yml`: removed `NSUserNotificationUsageDescription`.
- `project.yml` and `project.pbxproj`: new files, three new manifests in Resources phases (new Resources phases for the Live Activity and complications targets), `PRIVACY_POLICY.md` in the iOS Resources phase (new `docs` group), `BuildConfig.swift` in Live Activity Sources, `EXCLUDED_SOURCE_FILE_NAMES = anthropic_key.txt` in the iOS target's Release config.
- `Services/DevSecretsBootstrap.swift`: comment explains the Debug-only workflow.
- `PersonalOptimizationTests/Modules/CoachWorkoutPlanTests.swift`: consent-required case.

## Dev key (item 4)

The committed `project.pbxproj` never listed `.dev-secrets/anthropic_key.txt` (checked: no `anthropic_key` or `dev-secrets` string in it). `project.yml` still lists it as an optional resource so local Debug runs keep working, and its Release config now sets `EXCLUDED_SOURCE_FILE_NAMES: anthropic_key.txt`, so an XcodeGen-generated project leaves it out of Release builds and archives. CI's Release job (`.github/workflows/ios-ci.yml`) still fails if any `anthropic_key*` lands in the Release products.

Local dev: put the key in `.dev-secrets/anthropic_key.txt`, run `xcodegen generate`, build Debug. `DevSecretsBootstrap` (DEBUG only) seeds the Keychain on launch. Do not commit the regenerated project while the file exists. Then turn on Settings > AI > Share data with Anthropic, since the gate applies in Debug too.

## Why consent lives in UserDefaults

The gate runs inside `ClaudeAPIClient`, a nonisolated `Sendable` struct with no ModelContext. The key it guards lives outside SwiftData (Keychain), and `HabitReminderSettings` already keeps per-device switches in UserDefaults. No schema change, and `UserProfile` (being edited by `claude/any-user-setup`) is untouched. Consent is per device; Settings > Data > Reset clears it (covered by a test).

## Verified here

- `bash scripts/check_schema_parity.sh`: passed. `bash scripts/check_assets.sh`: passed. `git diff --check origin/main`: clean.
- `balance.py` on every changed Swift file: three reports, all false positives from the script stripping `//` comments before strings (URLs such as `"https://..."`). `ClaudeAPIClient.swift` and `MascotHomeWidget.swift` report the same counts on origin/main; `PrivacyPolicyTests.swift` has `"http://..."` literals.
- All four privacy manifests and the edited Info.plists parse with `plistlib`; `project.yml` parses as YAML; pbxproj braces and parentheses balance and every new ID is referenced where expected.
- Privacy manifest data type identifiers checked against usage (Health, Fitness, OtherUserContent are the documented values).

## Not verified (no Swift toolchain here)

- Compile, zero warnings and unit tests. Run:
  - `xcodebuild -scheme PersonalOptimization -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build`
  - `xcodebuild test -scheme PersonalOptimization -destination 'platform=iOS Simulator,name=iPhone 16 Pro' -only-testing:PersonalOptimizationTests/AIConsentGateTests -only-testing:PersonalOptimizationTests/PrivacyPolicyTests -only-testing:PersonalOptimizationTests/CoachWorkoutPlanTests`
  - `xcodebuild -scheme PersonalOptimizationWatch build` (watch, complications and Live Activity targets got manifests; Live Activity got `BuildConfig.swift`).
- Swift 6 points to watch in the build: `nonisolated static` members on `PrivacyPolicyView`; default `@Sendable` closures in `ClaudeAPIClient.init`; multi-pattern `catch ClaudeAPIError.missingAPIKey, ClaudeAPIError.consentRequired`.

## Device-only checks

1. Fresh install with a key set: Today's Coach card shows the consent prompt and makes no request (Console: `AI request blocked` only if something tried). Tap it, read the sheet, Allow: the insight loads.
2. Settings > AI > Share data with Anthropic off: Coach refresh, Weekly program Generate, Schedule Generate and Labs Interpret each show the sheet; "Not now" sends nothing.
3. Daily workout card with no consent: local plan, no "Coach offline" note.
4. Labs: "est. bio age", "PhenoAge estimate" and the Levine line fit in the card; doctor note under the summary chips.
5. Settings > About > Privacy policy opens the bundled text.
6. Settings > Send feedback opens Mail to the same address as before.
7. Home Screen widget still shows mascot state (App Group read through `BuildConfig.appGroupID`).
8. Archive > Generate Privacy Report: Health, Fitness, Other User Content; four manifests found; no `anthropic_key.txt` in the archive.

## Overlap with `claude/any-user-setup`

That branch was not on origin when this was written, so overlap is from the brief:
- `CoachInsightCard.swift` (line numbers on origin/main): this branch edits the tap action (~30), `onAppear` and the visibility handler (~39-53), adds a consent sheet (~68), changes the refresh button action (~152, thirteen lines above the no-key message), adds a branch after the error message (~186), adds `consentPrompt` and a detail-sheet note. The no-key message at ~165 is untouched; a conflict is likely only if that branch rewrites the refresh button or the `if apiKeyMissing` chain.
- `LabInterpretationService.swift`: this branch edits the doc comment (~23-25) and the prompt (~76-77); line 12 is untouched.
- Not touched: onboarding, `ProfileService`, `UserProfile`, `HealthKitSyncService`, `TodayView+Health`, `BodyInfoForm`, hydration and schedule files, `ImplementationIntentionService`, `TrainingHubView`, `ScheduleAIService`.
- Both branches add files to `project.pbxproj`; expect a textual conflict there and resolve by keeping both sides' entries.

## Next steps

1. Build and run the tests above; fix any compile issue.
2. Owner decisions (a) iCloud health sync and (b) coach health data to Anthropic, per the checklist.
3. Host the privacy policy, fill `[support email]`, set `AppLinks.privacyPolicy` and possibly `AppLinks.supportEmail`.
4. Push capability (`aps-environment`) after the portal change; CloudKit schema to Production.
