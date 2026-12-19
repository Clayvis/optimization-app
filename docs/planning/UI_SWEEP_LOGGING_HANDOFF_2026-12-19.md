# UI sweep: logging screens (Fasting, Water, Nutrition, Learning, Labs, InBody)

Branch `claude/ui-sweep-logging`, based on main `88134e5`. Part of the parallel UI sweep (other branches own RootView, Settings, Onboarding and Watch). `.work/state.json` is left alone here so the parallel branches don't conflict; point it at this file when merging.

## Scope and status

Verified by reading only (Linux, no Xcode). Nothing below has been compiled or run on a device.

| # | Finding | Status |
|---|---------|--------|
| 1 | Second fast on one day erased the first / scheduled fast hidden | Fixed in FastingService: a scheduled window counts as ended only when the day's `fastEnd` is at or after its start; a day's finished fast is never overwritten (`FastingError.alreadyLoggedToday`, shown in the tab). Tests added. |
| 2 | Manual fast across two midnights vanished | Fixed: `openFastLog` fetches the newest open, non-superseded row on or before the day, up to 7 days back (an older open row is ignored). Tests added. |
| 3 | Water tab showed yesterday after midnight | Fixed: HydrationView rolls the day on `scenePhase == .active` and `UIApplication.significantTimeChangeNotification` and rebuilds the day view (and its queries) with `.id(day)`. |
| 4 | Nutrition from the Dojo logged to a stale day | Fixed: `NutritionDayView(initialDate: Date? = nil)` resolves today on first appear; RootView call updated. |
| 5 | Lab values with a decimal comma dropped | Fixed: `LocaleDecimal.parse` (Components/DecimalField.swift), non-numbers outlined and named on Save. Tests added. |
| 6 | Parse lab PDF did nothing | Fixed: one `.fileImporter` with an import-kind enum. |
| 7 | Number fields did not commit before actions | Fixed: `DecimalField` writes each keystroke to its binding and adds a keyboard Done button; used in Water, Nutrition and InBody. |
| 8 | Labs card said "Needs 0 more markers" | Fixed: separate text for no date of birth and for an out-of-range score. |
| 9 | Pin to Lock Screen stacked activities | Fixed: `FastingLiveActivityController.pin` reuses or replaces; button shows Pinned; message when Live Activities are off. Tests added. |
| 10 | Learning timer lost on Back or app close | Fixed: start time in `@AppStorage` per module; Discard button added. |
| 11 | Only 8 drinks editable | Fixed: Show all / Show fewer toggle. |
| 12 | Pace dot outside the chart | Fixed: clamped x and y, y domain grows with intake, plot clipped. |
| 13 | InBody Compare with picker blank | Fixed: selection binding shows the default previous scan. |
| 14 | Macro target 0 showed "35 g over" | Fixed in NutritionDayView and NutritionTodayCard (views only). |
| 15 | Lab AI read stale after a new draw | Fixed: cleared when the latest draw or its values change. No delete control added. |
| 16 | Custom fasting length snapped to a preset | Fixed: `@State isCustom`. |
| 17 | Onboarding fasting step gave no hint | Fixed in FastingPlanEditor: footer says an answer is needed while it is nil. |
| 18 | Smaller items | Fixed: past-day meal time follows the chosen meal; clock text follows the 12/24-hour setting (coach line stays 12-hour); save errors shown instead of confirmations in Water and Fasting sheets. |

## Device-only checks

- Fasting: log a manual fast in the morning, confirm tonight's fast shows; Start again shows the one-fast-per-day message.
- Water: leave the tab open past midnight; reopen the app the next morning.
- Number fields: type a value and tap Save / Log / + without Done; try a decimal comma (Region: Germany).
- Labs: Parse lab PDF opens the PDF picker and the editor.
- Pin to Lock Screen twice; turn Live Activities off in Settings and tap it.

## Commands

```
bash scripts/check_schema_parity.sh
bash scripts/check_assets.sh
xcodebuild test -scheme PersonalOptimization -only-testing:PersonalOptimizationTests/FastingServiceTests \
  -only-testing:PersonalOptimizationTests/FastingLiveActivityControllerTests \
  -only-testing:PersonalOptimizationTests/LocaleDecimalTests
```
