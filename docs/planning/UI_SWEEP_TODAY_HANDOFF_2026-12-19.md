# UI sweep: Today, Engagement, Character (2026-12-19)

Branch `claude/ui-sweep-today`, base `88134e5` (main). Linux worktree, no Xcode: everything below was checked by reading, not built or run.

## Scope
Findings 1 to 13 from the read-only UI review of Today and the Engagement cards.

## Changes
- Weekly reflection: Regenerate updates the existing row in place and keeps the user's note (`WeeklyReflectionService.regenerate`). Detail sheet opens with `.sheet(item:)`.
- Weekly question card: Today decides once per day in `loadInsights` (stored in `TodayInsightsContent.weeklyQuestion`); the card takes the question and callbacks and no longer reads the throttle in `body`. The questionnaire destination lives on Today's scroll view.
- Schedule: training blocks are left out of NextBlockCard current/next (`NextBlockCard.timedBlocks`) and show "Suggested" instead of a time in the schedule list.
- Achievements: `AchievementRegistry.unlockDates` (duplicates keep the earliest) and `earnedCount` (distinct registry identifiers). AchievementsView uses both. RootView's chip still counts raw rows (`achievements.count`); its owner should switch it to `AchievementRegistry.earnedCount(achievements)`.
- VoiceOver: PrescribedWorkoutCard, CoachInsightCard and WeeklyProgramCard are containers with a tap gesture instead of a Button, so inner buttons are reachable; the title or hint line carries an accessibility action that opens the details.
- WeeklyProgramCard: checks the API key on appear; Generate stays under an error; the plan shows as day rows (raw JSON only in DEBUG when it cannot be read).
- Milestone celebration defers while another sheet is up and presents after Today's own sheets close or on the next minute tick.
- PrescribedWorkoutCard keeps Generate under a failed request.
- Protocol ring shows a dash when nothing is scheduled.
- Dynamic Type: streak headline and chips, readiness chips use ViewThatFits with a vertical fallback; the workout time picker is a menu at accessibility sizes.
- DailyProgressBars takes Today's `now`, reloads on day change and after `.dailyLogsRecomputed`.

## Tests
- `WeeklyReflectionServiceTests`: regenerate keeps the row and note (replaces the old test that asserted a new row), regenerate with no row inserts one.
- `AchievementServiceTests`: duplicate rows, earned count.
- New `TodayCardLogicTests`: `NextBlockCard.timedBlocks`, `WeeklyProgramDayRow.rows`.

## Device-only checks
- VoiceOver on Today: reach Review/Modify/Skip/Refresh, Coach refresh and thumbs, weekly Generate.
- Weekly question card stays visible while scrolling past it; Answer opens the questionnaire.
- Unlock a milestone with the Coach memory sheet open; the celebration shows after closing it.
- AX5 text size: streak chips, readiness chips and the time picker are readable.
- Leave Today open across midnight: progress bars reset.

## Next steps
Build and run unit tests in Xcode: `xcodebuild test -scheme PersonalOptimization -destination 'platform=iOS Simulator,name=iPhone 16'`.
