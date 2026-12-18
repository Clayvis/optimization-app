# Optimization Privacy Policy

Last updated: December 18, 2026

Optimization is a personal health and habit tracker for iPhone and Apple Watch. It has no accounts, no sign-in and no server of its own. This policy explains what the app stores, where it goes and how to remove it.

## What the app stores and where

- Everything you log (schedule, workouts, meals, water, fasts, lab results, body scans, notes and settings) is stored on your device.
- If iCloud is on, the same data is copied to your own private iCloud database so your iPhone and Apple Watch stay in sync. Only your Apple ID can read that database. The developer cannot see it.
- Your Anthropic API key, if you add one, is kept in the iOS Keychain. You choose in Settings > AI whether iCloud Keychain syncs it to your other Apple devices.
- Photos of InBody result sheets are read on your iPhone and not saved.

## Apple Health

With your permission, the app reads from Apple Health: workouts, heart rate, resting heart rate, heart rate variability, heart rate recovery, steps, energy burned, exercise and stand time, distance, VO2 max, sleep, respiratory rate, blood oxygen, wrist temperature, time in daylight, mindful minutes, audio exposure, weight, height, body fat and lean mass, date of birth, sex, and calories, macros and caffeine you logged.

It uses them to set daily targets, show trends, plan workouts and fill in your daily log. With your permission it writes to Apple Health: workouts and their energy, effort ratings, water, body weight, and the calories and macros of meals you log.

Data from Apple Health is never used for advertising or sold, and never shared with anyone except as described under the AI coach below.

## The AI coach (optional)

The AI features (daily coach insight, weekly program, workout plans, schedule builder, lab read and AI quotes) are off until you turn them on. They need your own Anthropic API key, and the app asks your permission before anything is sent. You can turn sharing off at any time in Settings > AI, and nothing more is sent after that.

When they are on, the app sends these to Anthropic, the company that makes Claude, to write each reply:

- Health readings: sleep, resting heart rate, HRV, heart rate recovery, respiratory rate, steps, exercise and mindful minutes, body fat percentage.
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
- No selling or sharing of your data with data brokers or anyone else.
- Notifications are scheduled on your device. No push server is involved.

## Export your data

Settings > Data > Prepare export creates a JSON file of everything the app stores. You can share it to Files or anywhere you choose, and restore it later with Restore from export.

## Delete your data

- Settings > Data > Reset app and start fresh erases all app data on this device and, through iCloud sync, the copy in your private iCloud database and on your Apple Watch. Before erasing, it saves one backup file in the app's folder in the Files app (On My iPhone), under Backups, which you can delete there.
- Reset keeps what is in Apple Health and your API key. Remove the key in Settings > AI > Remove API key, and manage Health data in the Health app.
- Deleting the app removes its data from the device. To remove the iCloud copy too, use Reset app and start fresh first, or go to Settings > your name > iCloud > Manage Storage.

## Children

The app is not directed at children under 13 and does not knowingly collect their data.

## Changes

If this policy changes, the new version will be posted here with a new date. If the AI coach starts sending a new kind of data, the app will ask your permission again first.

## Contact

Questions about privacy: [support email]
