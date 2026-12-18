# App Store submission checklist

Status: open. Written 2026-12-18 with the APP_STORE_PRIVACY pass (branch `claude/app-store-privacy`). Guideline numbers are from Apple's App Review Guidelines as checked on 2026-12-17.

The code side of the privacy audit is in that branch: AI consent gate, doctor reminders, privacy manifests for every target, the dev key kept out of Release, the privacy policy (bundled and in `docs/PRIVACY_POLICY.md`), and one constants file for links. Everything below is work in App Store Connect, the developer portal or a decision only the owner can make.

## 1. Owner decisions (block submission)

### (a) May health-derived data sync through iCloud?

Guideline 5.1.3(ii): apps "may not store personal health information in iCloud". Today it does:

- `PersistenceBootstrap.swift:160-164` opens one `ModelConfiguration` with `cloudKitDatabase: .private(...)` for the whole schema, so every model syncs.
- `HealthKitSyncService.swift` (about lines 155-230) copies weight, lean mass, resting heart rate, HRV, heart rate recovery, wrist temperature, sleep, steps, energy, calories and macros, caffeine, daylight and mindful minutes from HealthKit into `DailyLog`.
- `LabDraw` (blood panels), `InBodyScan` (body composition) and `WearableEntry` also sync.

Options:

1. Keep sync and accept the review risk. Reviewers do reject health apps on 5.1.3(ii).
2. Smallest fix (recommended): open two `ModelConfiguration`s on the same container. One, `cloudKitDatabase: .private(...)`, holds the non-health models (schedule, habits, settings, streaks, coach text). The other, `cloudKitDatabase: .none`, holds the health-bearing models (`DailyLog`, `LabDraw`, `InBodyScan`, `InBodyValues`, `WearableEntry`, and any model that stores HealthKit-derived numbers). A model can live in only one configuration, so `DailyLog` goes local-only as a whole; the watch then reads health numbers from HealthKit or WatchConnectivity instead of the synced store. Needs a migration plan, a schema-parity update and device testing of iPhone and Watch together. Not done in this branch.
3. Turn iCloud sync off entirely for the App Store build.

Whichever is chosen, update `docs/PRIVACY_POLICY.md` ("What the app stores and where"), the Settings > Data footer and `AboutView` copy to match.

### (b) May the coach send health data to Anthropic at all?

Guideline 5.1.2(i) allows sharing with third-party AI only with clear disclosure and explicit permission, which the consent sheet now provides (it names Anthropic and lists what is sent, and nothing is sent before Allow). Guideline 5.1.3(i) limits health data use to "improving health management, or for the purpose of health research, and then only with permission". The coach's purpose fits health management, but the owner should decide whether to ship it with health data at all, ship it without the HealthKit-derived lines, or ship v1 with AI features hidden. The gate lives in `ClaudeAPIClient`, so hiding the features is a UI change only.

## 2. App Store Connect

- **Privacy policy URL**: host `docs/PRIVACY_POLICY.md` (GitHub Pages or any static host), replace `[support email]` with a real address, then put the URL in App Store Connect and in `AppLinks.privacyPolicy` (`PersonalOptimization/Services/AppLinks.swift`). While that constant is empty, Settings > About shows the bundled copy.
- **Support URL**: required. A simple page with the support email works.
- **Support email**: `AppLinks.supportEmail` still holds the owner's personal Gmail (used by Settings > Send feedback). Change it there before release if support should go elsewhere.
- **App Privacy label** ("Data Used to Track You": none):
  - Health & Fitness > Health: collected, not linked to identity, purpose App Functionality, no tracking.
  - Health & Fitness > Fitness: same answers.
  - User Content > Other User Content: same answers (goals, notes and schedule text sent to the AI coach).
  - These match `PersonalOptimization/PrivacyInfo.xcprivacy`. Generate the Xcode privacy report from an archive (Organizer > Generate Privacy Report) and compare before submitting.
  - Barcode lookups send only the barcode number to Open Food Facts; that is not personal data. Revisit if the label reviewer asks.
- **Age rating questionnaire**: Medical/Treatment Information: Infrequent. Everything else: None.
- **Export compliance**: `ITSAppUsesNonExemptEncryption` is already `false` in both Info.plists (HTTPS only). Answer "No" to non-exempt encryption.
- **Description (2.5.1)**: name Apple Health / HealthKit plainly in the description (what is read, what is written, why), and say the AI coach is optional and uses the user's own Anthropic key.
- **Screenshots**: 6.9-inch iPhone set at minimum; Apple Watch set because the Watch app ships. No real personal health data in them.
- **Review notes**:
  - The AI coach is optional and needs the user's own Anthropic API key (Settings > AI). Without it the app works fully on local rules. Offer a test key in the notes if the reviewer should see the coach, or say it is optional.
  - Before any AI request the app shows a consent sheet naming Anthropic and the data sent; it can be withdrawn in Settings > AI.
  - The Apple Watch app is optional.
  - HealthKit purpose: daily targets, trends, workout planning and logging workouts, water and meals back to Health.
  - Lab interpretation and PhenoAge are labelled as estimates, with a reminder to check with a doctor.

## 3. Developer portal and Xcode

- **CloudKit schema**: deploy the Development schema to Production in the CloudKit Console before the release build, or sync fails for every App Store user.
- **Push capability**: `UIBackgroundModes` includes `remote-notification` for CloudKit's silent pushes, but no target has the `aps-environment` entitlement. Enable Push Notifications for the App IDs in the portal, then add `aps-environment` to the entitlements (Xcode adds `development`; archives use `production`). Not added in code because it needs the portal change first.
- **Developer identity (5.1.1(ix))**: apps in highly regulated fields, including healthcare, should be submitted by a legal entity, not an individual. If the account is an individual one, enroll as an organization (needs a D-U-N-S number) or confirm with App Review that this wellness app is acceptable from an individual.
- **Archive check**: confirm no `anthropic_key*` file is in the archive (CI's Release job already fails if it is; Release also sets `EXCLUDED_SOURCE_FILE_NAMES = anthropic_key.txt`).
- **Privacy manifests**: each bundle now has one (app, Watch app, Live Activity/widget extension, complications extension). ITMS-91053 warnings should be gone; check the upload email.

## 4. Known gaps outside this pass

- `NSHealthUpdateUsageDescription` says the app writes "workouts, water intake, and logged meals"; it also writes body weight, active energy and effort ratings. Consider naming them.
- The committed `project.pbxproj` and `project.yml` already disagreed before this pass on some watch and extension resources (for example `MascotAssets.xcassets` and `Resources` in the watch and complications targets). Regenerating with XcodeGen will change those targets; build and test after any regeneration.
- `LabInterpretationService.interpretLatest` passes the budget to `ClaudeAPIClient.complete` (which records usage) and then records usage again, so lab reads count double against the daily token budget.
