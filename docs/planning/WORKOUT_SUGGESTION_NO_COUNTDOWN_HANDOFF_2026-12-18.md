# Handoff: a suggested workout is never counted down to

## Why
Clay's Lock Screen on Fri Dec 18 at 16:50 read "Next: Lift A at 18:00" and
"Lift A starts in 1:09:01". He had not committed to a workout. His rule: a
suggested workout is only a suggestion for that day, with no countdown and no
set hour.

## What changed
- `StatusBlock.isWorkout` (from `ScheduleBlock.type == .training`).
- `ActiveStatusService.compose` never makes a workout block "Now" or "Next",
  so it is never the Live Activity's focus block, never gets a countdown in
  the Lock Screen or Dynamic Island, and never sets the freshness deadline.
  While today's Train track is open it shows by name only: "Suggested: Lift A".
  Other blocks (deep work, practice) keep their countdown.
- `CharacterStateService` no longer raises the "Your next session starts in N
  minutes" urgent state for a training block.

## Tests
- `ActiveStatusServiceTests`: four new cases for the rule.
- `CharacterStateServiceTests`: the urgent and travel-mode cases now use a
  Japanese study block; a new case checks a workout never turns urgent.

## Left as is
- The Watch's schedule list still shows each block's hours as a plan.
- The morning workout review reminder fires at wake plus an offset, not at the
  workout's hour, so it already fits the rule.
