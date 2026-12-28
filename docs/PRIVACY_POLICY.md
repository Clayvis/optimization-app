# Optimization Privacy Policy

Last updated: December 28, 2026

Optimization is a personal health and habit tracker for iPhone and Apple Watch. It has no accounts, no sign-in and no server of its own. This policy explains what the app stores, where it goes and how to remove it.

## What the app stores and where

- Your personal logs (schedule, workouts, meals, water, fasts, lab results, body scans, notes and settings) are stored only on your iPhone and Apple Watch by default. Optional sharing is explained below. The iPhone holds all of it. The Watch keeps what the Watch app needs, such as your profile, schedule, streaks and recent days.
- Your iPhone and Apple Watch pass this data directly to each other over Apple's encrypted Watch connection. The app does not store your data on a server or in iCloud.
- Deleting the app deletes the data you logged. To keep a copy, for example to move to a new iPhone, use the export described below.
- If you back up your iPhone with iCloud Backup or to a computer, iOS includes the app's data in that backup, as it does for most apps. You control backups in iOS Settings.
- Your Anthropic API key, if you add one, is kept in the iOS Keychain. You choose in Settings > Coach and AI whether iCloud Keychain syncs it to your other Apple devices.
- Photos of InBody result sheets are read on your iPhone and not saved.

## Earlier versions and iCloud

Earlier versions of the app also kept a copy of your data in your private iCloud database. This version no longer reads or writes that copy. The developer cannot see it. To delete it, open Settings on your iPhone, tap your name, then iCloud, then Manage Storage (Manage Account Storage on some iOS versions), choose Optimization and delete its data.

## Apple Health

With your permission, the app reads from Apple Health: workouts, heart rate, resting heart rate, heart rate variability, heart rate recovery, steps, energy burned, exercise and stand time, distance, VO2 max, sleep, respiratory rate, blood oxygen, wrist temperature, time in daylight, mindful minutes, audio exposure, weight, height, body fat and lean mass, date of birth, sex, and calories, macros and caffeine you logged.

It uses them to set daily targets, show trends, plan workouts and fill in your daily log. With your permission it writes to Apple Health: workouts and their energy, effort ratings, water, body weight, and the calories and macros of meals you log.

Data from Apple Health is never used for advertising or sold, and never shared with anyone except as described under Training partners and the AI coach below.

## Training partners (optional)

You can pair with one other person. Exchange public invitations and compare the same verification code on both iPhones before confirming. Scanning an invitation processes the camera image on your phone. Partner sharing starts only after you confirm.

- Your partner receives your nickname, weekly training target, days trained, workout counts, whether a week is protected, and any posts, challenges, responses and workout invitations you send. Totals start on the pairing day and can include workouts imported from Apple Health. You can also share daily completion percentages, status, weekly training minutes, training weekdays and achievement counts. Each is optional. Records such as weight, biomarker readings, meals, personal notes, heart rate and individual Health samples are outside the partner update. Only type information you want your partner to keep.
- Nearby sync uses your local network while both apps are open. A pair-specific service identifier is visible on the network. The app encrypts partner updates for the other phone. You can also send an encrypted update using a sharing app of your choice. That app handles delivery under its own policy. An illustrated weekly recap is an ordinary image. Check the preview before sharing it.
- Both people keep a local copy of shared history. The partner file and pairing keys are separate from the health export and excluded from iCloud Backup. Optional widgets and Watch cards can show the latest nickname, score, level, update time and high fives. Your Watch can send high fives through your iPhone. Optional notifications arrive when updates are received.
- Use Training partners > Sharing to pause, change permissions, or disconnect and erase your local partnership. Pausing stops updates. Restoring a health export pauses an active partnership. Resetting the app also removes the partnership on this phone. Neither phone can take back copies already shared with the other person or third-party apps.

## The AI coach (optional)

The AI features (daily coach insight, weekly program, workout plans, schedule builder, lab read and AI quotes) are off until you turn them on. They need your own Anthropic API key, and the app asks your permission before anything is sent. You can turn sharing off at any time in Settings > Coach and AI, and nothing more is sent after that.

When they are on, the app sends these to Anthropic, the company that makes Claude, to write each reply:

- Health readings: sleep, resting heart rate, HRV, heart rate recovery, respiratory rate, steps, exercise, mindful and daylight minutes, body fat percentage.
- Your training, fasting, hydration, calorie and caffeine logs, and your streaks.
- Your goals, injuries and restrictions, equipment, schedule preferences, and anything you type into the coach or the schedule builder.
- Lab results, only when you tap Interpret: marker values, trends, units, ranges and flags, your PhenoAge estimate, sex and age.

Your name, email, Apple ID, location, photos and lab PDFs are not sent. Requests go over an encrypted connection straight from your device to Anthropic under your API key, and Anthropic handles them under its own API terms and privacy policy.

AI replies, lab flags and the PhenoAge estimate are general wellness information, not medical advice or a diagnosis. Check with your doctor before making medical decisions.

## Barcode lookups

When you scan a food barcode, the app sends only the barcode number to Open Food Facts (world.openfoodfacts.org), a public food database, to look up the product. Nothing else about you goes with it.

## What the app does not do

- No tracking and no advertising.
- No analytics, no crash-reporting services and no third-party SDKs.
- No selling or sharing with data brokers.
- Notifications are scheduled on your device. No push server is involved.

## Export your data

Settings > Data and about > Prepare export creates a JSON file of your personal tracking data. It excludes partner history and keys. You can share it to Files or anywhere you choose, and restore it later with Restore from export.

## Delete your data

- Settings > Data and about > Reset app and start fresh erases all app data on this iPhone. The next time your Apple Watch connects, it replaces its copy with the iPhone's fresh start. Before erasing, the iPhone saves one backup file in the app's folder in the Files app (On My iPhone), under Backups, which you can delete there.
- Reset keeps what is in Apple Health and your API key. Remove the key in Settings > Coach and AI > Remove API key, and manage Health data in the Health app.
- Deleting the app from your iPhone and your Apple Watch removes its data from both, except your API key, which iOS keeps in the Keychain. Remove the key in Settings > Coach and AI first if you want it gone, and export first if you want to keep a copy of your data.
- Reset does not touch the copy that earlier versions kept in iCloud. See "Earlier versions and iCloud" above to delete it.

## Children

The app is not directed at children under 13 and does not knowingly collect their data.

## Changes

If this policy changes, the new version will be posted here with a new date. If the AI coach starts sending a new kind of data, the app will ask your permission again first.

## Contact

Questions about privacy: clayvis27@gmail.com
