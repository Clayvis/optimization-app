# Local-only sync, step 4 of 4: docs and privacy policy (handoff, 2026-12-18)

Branch: `claude/local-only-docs`, based on `claude/local-only-sync-switch` at `6c02df3`.
Steps 1 to 3 are in `LOCAL_ONLY_SYNC_CORE_HANDOFF_2026-12-18.md`,
`LOCAL_ONLY_SYNC_TRANSPORT_HANDOFF_2026-12-18.md` and `LOCAL_ONLY_SYNC_SWITCH_HANDOFF_2026-12-18.md`.

This step makes the living docs and the privacy policy match the code after the switch: the
store is local only, the iPhone and the Watch sync directly over WatchConnectivity, and the app
neither reads nor writes the copy earlier versions put in iCloud. Nothing is pushed. No Swift
compiler here, so the two small Swift edits were checked by reading only.

## What changed

### Privacy policy (`docs/PRIVACY_POLICY.md`, also the copy bundled in the app)

Settings > About shows this file (`PrivacyPolicyView` renders the bundled resource while
`AppLinks.privacyPolicy` is empty), so one edit covers the in-app text.

- "What the app stores and where": data is stored only on the iPhone and Apple Watch (the
  Watch keeps what its app needs), passed directly between them over Apple's encrypted Watch
  connection, never on a server or in iCloud. Deleting the app deletes the data; the export is
  the way to keep a copy. iOS device backups (iCloud Backup or a computer) include the app's
  data like any app's (the store is not excluded from backup).
- New section "Earlier versions and iCloud": earlier versions kept a copy in the user's private
  iCloud database; this version no longer reads or writes it; how to delete it in iOS Settings.
- "Delete your data": Reset erases the iPhone's data and the Watch replaces its copy the next
  time they connect (no longer "through iCloud sync"); deleting the app removes the data except
  the API key, which iOS keeps in the Keychain; Reset does not touch the old iCloud copy.
- AI coach list: added daylight minutes (`CoachContext.timeInDaylightMinutesToday` is in every
  coach prompt; it was missing from the list). Same change in `AIConsentSheet.sentItems`.
- Unchanged and checked against the code: API key in the Keychain with the iCloud Keychain
  choice in Settings > AI, Anthropic as the only AI recipient (`ClaudeAPIClient`, endpoint
  `api.anthropic.com`, consent gate), Open Food Facts gets only the barcode
  (`OpenFoodFactsProvider`), local notifications only. Date stays December 18, 2026.

### Swift

- `Services/Logger+Categories.swift`: removed `Logger.cloudkit` (a repo-wide grep, tests
  included, found no use).
- `Views/AIConsentSheet.swift`: "exercise, mindful and daylight minutes" in the first item.
  `AIConsent.currentVersion` was not bumped (see Open questions).
- `PersonalOptimizationTests/Services/PrivacyPolicyTests.swift`: new
  `test_policySaysDataStaysOnTheDevices`.
- No other user-facing string claims iCloud storage: step 3 already fixed the Settings > Data
  footer, About footer, reset, restore and recovery texts. The iCloud Keychain texts for the API
  key are still true and stay.

### Living docs

- `CLAUDE.md`: stack table (Persistence local only; Sync is the direct WatchConnectivity sync),
  retention paragraph (local store, no iCloud copy) plus a note that the Watch's snapshot
  replacement is the one sync-driven delete, logger example, file tree, bundle ID list (no
  CloudKit container), quality gate 7.
- `ARCHITECTURE.md`: platforms line, Persistence (local only, schema-parity reason without
  CloudKit, why uniqueness stays application-side), Sync section rewritten for the direct sync,
  Secrets line corrected to the code (iCloud Keychain by default, switchable).
- `DATA_MODELS.md`: M1 sample container uses `.none` with a note on `PersistenceBootstrap`;
  effort record and hydration notes say the Watch's rows reach the phone through the direct
  sync, that only the phone dedupes and repairs, and that the old CloudKit Rest day window is
  gone; relationship note rephrased.
- `SECURITY.md`: threat model, data classification (sync column), persistence guarantees
  (uninstall now removes app data), the CloudKit container section replaced by the iPhone and
  Watch sync rules, pre-release checklist item.
- `TESTING.md`, `PERFORMANCE.md`, `PROJECT_BRIEF.md`, `README.md`,
  `docs/product/PROJECT_OVERVIEW.md`: CloudKit statements replaced.
- `docs/planning/APP_STORE_SUBMISSION_CHECKLIST.md`: decision (a) marked resolved; CloudKit
  schema deploy and push capability items marked obsolete; new owner step to turn off the iCloud
  capability; privacy label and hosted policy notes.
- `PrivacyInfo.xcprivacy` files: checked, unchanged. WatchConnectivity sends data only to the
  user's own Watch, which is not collection, and the sync code adds no required-reason API
  beyond `UserDefaults` (already declared).

Left as they were: `docs/audits/*`, dated `docs/planning/*` handoffs, `.work/` records,
`MILESTONES.md` (plan history, not current behavior), `docs/product/V1_OPPORTUNITIES.md`
(point-in-time audit) and `docs/roadmap/index.html` (future partner feature on CloudKit).

## Owner's manual steps

1. Developer portal: turn off the iCloud capability for the App IDs (iPhone app, Watch app,
   Watch complications), then refresh the provisioning profiles. The iCloud Keychain option for
   the API key needs no capability. Do not delete the CloudKit container: users' old copies are
   there until they delete them.
2. App Store Connect privacy label: the drafted answers (Health, Fitness, Other User Content;
   not linked; App Functionality) do not depend on iCloud. If any saved answer or description
   says data is stored in or linked to iCloud, change it.
3. Host the updated `docs/PRIVACY_POLICY.md` at the URL entered in App Store Connect and set
   `AppLinks.privacyPolicy` to it (still empty, so the app shows the bundled copy). Replace
   `[support email]` first.
4. Optional: delete your own old iCloud copy in iOS Settings > your name > iCloud > Manage
   Storage > Optimization.
5. Build and run the tests (no Xcode here), including `PrivacyPolicyTests` and
   `AIConsentGateTests`.

## Open questions

- AI consent version: daylight minutes were always sent but not listed. The sheet now lists
  them. Bump `AIConsent.currentVersion` to 2 if existing testers should see the sheet again.
- Reset and the Watch: after a reset the Watch replaces the synced tables and its sessions, but
  rows of models the sync never carries (for example food entries, lab draws, InBody scans)
  that CloudKit had copied to the Watch before the switch stay on the Watch. The policy says to
  delete the Watch app to remove everything there. A wipe of those models on a new epoch would
  close the gap.
- "Passed directly to each other": WatchConnectivity may route traffic through Apple's
  encrypted relay when the two devices are not near each other. The policy says "Apple's
  encrypted Watch connection" and does not claim Bluetooth only.
- A decision record for local-only sync and an update to decision 012 (recovery ladder) were
  listed for step 4 in the switch handoff; not written here.
