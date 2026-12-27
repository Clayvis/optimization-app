# Daily flow review • 2026-12-27
Base 860de5289416160e9402a203b3484da0390d9e0d, PR #57 on #55.
Scope is the loop from Today's goals to a successful entry and back, including logging failures, units and refresh behavior.

## Changes
- TodayView+Insights, ProtocolDetailView, GrandLineView and GrandLineHubCard connect outstanding goals to the four logging flows. Keep the selected destination independent of changes to the remaining list. Clock ticks refresh the daily snapshot. Full history loads on appearance, foreground and coalesced data notifications.
- HydrationView, HydrationRules and DailySummaryService use the chosen units for edits and totals, preserve the stored amount on beverage-only edits and show a full bar at the minimum goal. The pace clock updates without reloading history. FastingView and HydrationView support an enclosing navigation stack.
- LearningHubView and ProtocolRules show the combined daily goal, including coursework, separately from module targets. LearningTimerView, LearningService and QuickLogIntents distinguish failed saves from a committed entry followed by a failed streak update.
- Added cases to GrandLineSkinTests, DailySummaryServiceTests, HydrationRulesTests, LearningServiceTests and GrandLineSkinUITests. No schema or target membership changes.

## Verification
Local schema parity, app icon opacity, Swift syntax parse and staged whitespace checks passed. Linux has no Xcode. macOS CI still needs to compile and run the unit and screen walks on both devices and check Release. No on-device or Watch testing here.
Check the last remaining goal with a Watch update while the editor is open, Back navigation, travel and sick mode, and midnight rollover. Confirm a single victory playback with the private pack and silence under reduced motion. Keep the draft stacked until #55 settles and review its final diff before integration.
