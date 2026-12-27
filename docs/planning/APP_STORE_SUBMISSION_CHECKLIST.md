# App Store submission checklist

Status: open. Written 2026-12-18 with the APP_STORE_PRIVACY pass (branch `claude/app-store-privacy`). Guideline numbers are from Apple's App Review Guidelines as checked on 2026-12-17.

The code side of the privacy audit is in that branch: AI consent gate, doctor reminders, privacy manifests for every target, the dev key kept out of Release, the privacy policy (bundled and in `docs/PRIVACY_POLICY.md`), and one constants file for links. Everything below is work in App Store Connect, the developer portal or a decision only the owner can make.

## 1. Owner decisions (block submission)

### (a) May health-derived data sync through iCloud? Resolved 2026-12-18

Guideline 5.1.3(ii): apps "may not store personal health information in iCloud". The owner chose to keep health data on the user's devices (option 3 below, turn iCloud off, with a direct iPhone and Watch sync in its place). Done on the `claude/local-only-sync-*` branches and `claude/local-only-docs`; see `LOCAL_ONLY_SYNC_SWITCH_HANDOFF_2026-12-18.md` and `LOCAL_ONLY_DOCS_HANDOFF_2026-12-18.md`.

- The store opens with `cloudKitDatabase: .none`; the iCloud entitlements and the `remote-notification` background mode are gone.
- The iPhone and the Watch sync directly over WatchConnectivity (`PhoneSyncCoordinator`, `WatchSyncCoordinator`).
- `docs/PRIVACY_POLICY.md`, the Settings > Data and about footer and `AboutView` say the data stays on the iPhone and Watch, and the policy tells users how to delete the copy earlier versions left in iCloud.
- Still to do by the owner: build and test on a paired iPhone and Watch (device checks in the switch handoff), and turn the iCloud capability off in the developer portal (section 3).

The options considered were: 1. keep iCloud sync and accept the review risk; 2. split the store into a synced non-health configuration and a local health configuration; 3. turn iCloud sync off entirely (chosen).

### (b) May the coach send health data to Anthropic at all?

Guideline 5.1.2(i) allows sharing with third-party AI only with clear disclosure and explicit permission, which the consent sheet now provides (it names Anthropic and lists what is sent, and nothing is sent before Allow). Guideline 5.1.3(i) limits health data use to "improving health management, or for the purpose of health research, and then only with permission". The coach's purpose fits health management, but the owner should decide whether to ship it with health data at all, ship it without the HealthKit-derived lines, or ship v1 with AI features hidden. The gate lives in `ClaudeAPIClient`, so hiding the features is a UI change only.

## 2. App Store Connect

- **Privacy policy URL**: host `docs/PRIVACY_POLICY.md` (GitHub Pages or any static host; its contact is clayvis27@gmail.com, the owner's choice on 2026-12-23), then put the URL in App Store Connect and in `AppLinks.privacyPolicy` (`PersonalOptimization/Services/AppLinks.swift`). While that constant is empty, Settings > Data and about > About shows the bundled copy. If a copy was already hosted, update it to the 2026-12-18 text (local-only storage, the old iCloud copy and how to delete it).
- **Support URL**: required. A simple page with the support email works.
- **Support email**: clayvis27@gmail.com, the owner's choice. `AppLinks.supportEmail` (Settings > Data and about > Send feedback) and the privacy policy both use it.
- **App Privacy label** ("Data Used to Track You": none):
  - Health & Fitness > Health: collected, not linked to identity, purpose App Functionality, no tracking.
  - Health & Fitness > Fitness: same answers.
  - User Content > Other User Content: same answers (goals, notes and schedule text sent to the AI coach).
  - None of these answers depends on iCloud, so turning iCloud off changes nothing here. If an earlier draft in App Store Connect described iCloud storage or data linked to the user's iCloud account, remove that.
  - These match `PersonalOptimization/PrivacyInfo.xcprivacy`. Generate the Xcode privacy report from an archive (Organizer > Generate Privacy Report) and compare before submitting.
  - Barcode lookups send only the barcode number to Open Food Facts; that is not personal data. Revisit if the label reviewer asks.
- **Age rating questionnaire**: Medical/Treatment Information: Infrequent. Everything else: None.
- **Export compliance**: `ITSAppUsesNonExemptEncryption` is already `false` in both Info.plists (HTTPS only). Answer "No" to non-exempt encryption.
- **Description (2.5.1)**: name Apple Health / HealthKit plainly in the description (what is read, what is written, why), and say the AI coach is optional and uses the user's own Anthropic key.
- **Screenshots**: 6.9-inch iPhone set at minimum; Apple Watch set because the Watch app ships. No real personal health data in them.
- **Review notes**:
  - The AI coach is optional and needs the user's own Anthropic API key (Settings > Coach and AI). Without it the app works fully on local rules. Offer a test key in the notes if the reviewer should see the coach, or say it is optional.
  - Before any AI request the app shows a consent sheet naming Anthropic and the data sent; it can be withdrawn in Settings > Coach and AI.
  - The Apple Watch app is optional.
  - HealthKit purpose: daily targets, trends, workout planning and logging workouts, water and meals back to Health.
  - Lab interpretation and PhenoAge are labelled as estimates, with a reminder to check with a doctor.

## 3. Developer portal and Xcode

- **iCloud capability (owner step)**: the app no longer uses iCloud for data, and the iCloud entitlements are gone from every target. In the developer portal, turn the iCloud capability off for the App IDs (iPhone app, Watch app, Watch complications), then refresh the provisioning profiles (or let Xcode automatic signing regenerate them) so they match the entitlements. The iCloud Keychain option for the API key needs no capability. Leave the existing CloudKit container itself alone: users' old copies live there until they delete them.
- ~~**CloudKit schema**: deploy the Development schema to Production.~~ Obsolete: the app no longer uses CloudKit.
- ~~**Push capability** for CloudKit's silent pushes.~~ Obsolete: `remote-notification` was removed with CloudKit. Notifications are local, Live Activities update locally, and nothing registers for remote pushes, so no `aps-environment` entitlement is needed.
- **Developer identity (5.1.1(ix))**: apps in highly regulated fields, including healthcare, should be submitted by a legal entity, not an individual. If the account is an individual one, enroll as an organization (needs a D-U-N-S number) or confirm with App Review that this wellness app is acceptable from an individual.
- **Archive check**: confirm no `anthropic_key*` file is in the archive (CI's Release job already fails if it is; Release also sets `EXCLUDED_SOURCE_FILE_NAMES = anthropic_key.txt`).
- **Privacy manifests**: each bundle now has one (app, Watch app, Live Activity/widget extension, complications extension). ITMS-91053 warnings should be gone; check the upload email.

## 4. Known gaps outside this pass

- `NSHealthUpdateUsageDescription` says the app writes "workouts, water intake, and logged meals"; it also writes body weight, active energy and effort ratings. Consider naming them.
- The committed `project.pbxproj` and `project.yml` already disagreed before this pass on some watch and extension resources (for example `MascotAssets.xcassets` and `Resources` in the watch and complications targets). Regenerating with XcodeGen will change those targets; build and test after any regeneration.
- `LabInterpretationService.interpretLatest` passes the budget to `ClaudeAPIClient.complete` (which records usage) and then records usage again, so lab reads count double against the daily token budget.
- After a reset, the Watch keeps rows of models the direct sync never carries (food entries, lab draws, InBody scans and similar) that iCloud had copied there before the switch. The policy tells users to delete the app from the Watch to remove everything. See `LOCAL_ONLY_DOCS_HANDOFF_2026-12-18.md`.
- The AI consent sheet now also lists daylight minutes, which the coach always sent. Bump `AIConsent.currentVersion` if existing testers should consent again.
