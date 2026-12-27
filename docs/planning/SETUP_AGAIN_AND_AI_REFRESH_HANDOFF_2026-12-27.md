# Run setup again, current AI models, daily AI use, and a Coach step in setup handoff (2026-12-27)

Branch `claude/setup-again-and-ai-refresh`, cut from `main` at `96cd146`.

## Why

Owner's ask on 2026-12-27, the three items left from the Settings cleanup:

- "Run setup again" from Settings.
- The AI model list refresh and the token budget stepper replacement.
- A coach and AI step in setup.

## What changed

### 1. Run setup again

- **Settings** (`SettingsView.swift`): a "Run setup again" row under the six
  groups (`settings.runSetup`). It opens `OnboardingView(rerun: true)` as a
  full-screen cover.
- **`OnboardingView`**: `rerun` fills every step from the profile
  (`QuickProfileDraft(profile:)`, `FastingPlan.read`, the time anchors, the
  Coach choices), shows Cancel (`onboarding.cancel`), and ends on "Save".
- **`ProfileService.updateFromSetup(_:baseline:profile:modelContext:)`**: the
  second run's save. It writes an answer only when it differs from the
  loaded one, so:
  - nothing is erased and `onboardingCompleted` is never touched;
  - the water goal mode, the companion switch and the time zone keep their
    values (`completeQuickSetup` sets all three, which is right only on a
    first run);
  - a value setup does not offer survives: a goal typed in Settings, a 30,
    45 or 60 minute session, a "custom" companion;
  - height and weight keep their stored decimals unless edited. The fields
    show two decimals, so a difference inside that rounding (or a unit
    switch) is not an edit.
- The fasting plan is written only if it changed, the anchors only if wake
  time or bedtime changed.
- Turning "Add date of birth" off in a second run removes the stored date
  (`Date.distantPast`, the unset value). That is the one removal, and it is
  the person's own action on that switch.
- Applied at once, as their Settings rows are: the reminder switches,
  "Share data with Anthropic" and the API key. Cancel keeps those and
  reschedules the reminders to match the switches.
- A profile that fasts and was never asked about fasted training has to
  answer it on the fasting step, as on a first run.
- Schedule blocks are not rebuilt when wake time or bedtime change here; the
  step's footer points to Settings > Daily plan > Time anchors, which offers
  the rebuild.

### 2. Current AI models

- **`ClaudeModel`** moved to `Services/ClaudeModel.swift` with
  `ClaudeEffort` and `AIBudgetChoice`. Offered: Sonnet 5.6
  (`claude-sonnet-5-6`), Opus 5.6 (`claude-opus-5-6`), Haiku 5.5
  (`claude-haiku-5-5`). The three earlier ids stay in the enum.
- **Nobody is switched.** `UserProfile.anthropicModel` keeps its stored
  default (the schema is untouched). A profile holding an earlier model
  keeps using it, with the request that model always got, and Settings shows
  it as "Sonnet 4.6 (older)" until a current one is picked. A new profile
  gets Sonnet 5.6 in `ProfileService.currentOrCreate`.
- **Request shape for the offered models** (`ClaudeAPIClient.requestPlan`).
  They always think before they answer and thinking counts toward
  `max_tokens`, so a 64-token cap could come back with no text at all:
  - `output_config: {"effort": "low"}` for short replies (under 1,024
    tokens asked) and `"medium"` for plans; lab interpretation asks for
    `medium` by name. No `thinking` field, no sampling fields, no beta
    header. `anthropic-version` stays `2023-06-01`.
  - `max_tokens` = the caller's number + 30% (the newer tokenizer counts the
    same text as about 30% more tokens) + 1,024 (`low`) or 4,096 (`medium`)
    for thinking.
  - Timeout 60 s (`low`) or 120 s (`medium`); the earlier models keep 30 s.
    Nothing arrives until the whole reply is written, so plans on the new
    models can take longer than before.
- **Reading a reply** (`ClaudeAPIClient.parseResponse`): text blocks only
  (a reply now starts with `thinking` blocks). `stop_reason` "refusal", or a
  reply with no text, throws `ClaudeAPIError.noAnswer`, which is not retried
  on the same model and falls back down the ladder (Opus 5.6 > Sonnet 5.6 >
  Haiku 5.5; the earlier models fall back among themselves).
- **Prices** live in `ClaudeModel.centsPerMillion` (list prices, December
  2026). The schedule run's cost estimate now uses the input and output
  counts and the model that answered (`ClaudeModel.costCents`); it used one
  flat rate per model on the total.

### 3. Daily AI use (the token stepper's replacement)

- Settings > Coach and AI: `AIModelPicker` and `AIBudgetPicker`
  (`Views/Settings/AIChoiceRows.swift`). The stepper (0 to 500,000 in steps
  of 5,000) is replaced by Off, Light (25,000), Standard (50,000, the
  profile's default) and Heavy (150,000). A stored amount that matches none
  stays selected as "Custom (N tokens)". The caption says what the choice is
  for and what it can cost: every token at the chosen model's output price.
- **The allowance now applies to every AI call.** Before, only lab
  interpretation checked it: the Coach insight, workout plan, weekly
  program, schedule and quote calls went through `LiveCoachAPI`, which
  passed no budget, so the setting (and "0 disables Claude calls") did
  nothing for them. `LiveCoachAPI` now carries a `TokenBudgetService`;
  `CoachService` and `ScheduleAIService` build it from their model context,
  and Today passes one to the quote call. Diagnostics' "test key" call is
  the one call left outside it.
- Off or used up: the workout plan falls back to the local plan with no
  "Coach offline" note (the person's own setting, like no key); other AI
  surfaces show "Daily AI use is set to Off..." or "Today's AI allowance is
  used up...".
- Lab interpretation counted its tokens twice (the client recorded them and
  so did the service). The service's extra `record` is removed.

### 4. Coach and AI step in setup

- Setup has six steps: the new step 5, "Coach and AI", sits before Apple
  Health. Motivation style, then the AI rows: the sharing switch (the same
  `AIConsentSettingsRow`, so consent is still given only on its sheet), the
  API key (the same `APIKeyEntrySheet`), the model and Daily AI use.
- Skipping it changes nothing: AI needs both sharing and a key.
- The style, model and daily use are saved with the rest of setup.

## Decisions to confirm with the owner

- Refusals are handled in the app (fallback to the next model). Anthropic's
  server-side fallback is a beta behind a beta header; a beta header baked
  into a shipped build can stop working, so it was left out.
- Opus 5.6 needs 30-day data retention on the Anthropic organization; under
  zero data retention it returns a 400. The model's caption says so.
- The four Daily AI use amounts and the two effort levels are starting
  points. Nothing here was measured against the live API.

## Tests

- `ClaudeAPIClientRetryTests`: the offered ids, both fallback ladders, an
  earlier stored choice, the request plan and body for both generations,
  reading replies (thinking blocks, refusal, no text), a declined request
  end to end through a stubbed URL session (falls back to Haiku 5.5; with
  fallback off, throws), prices, and the Daily AI use choices.
- `ProfileServiceTests`: the second run's prefill (imperial and metric), an
  untouched save changing nothing, saving only what changed, a unit switch
  keeping the stored body, removing the date of birth, a refused save
  writing nothing, and the new profile's model.
- `CoachWorkoutPlanTests`: no allowance saves the local plan with no note.
- UI: both first-launch walks pass through "Coach and AI";
  `testRunSetupAgainWalksTheStepsAndReturnsToSettings` opens the second run
  from Settings, walks all six steps and saves back to Settings.

## Verification

- Not built or run in Xcode on the author's Mac (the Xcode license is not
  accepted there). CI is the build and the test run.
- Compiled with the Command Line Tools compiler in Swift 6 mode with
  warnings as errors, against stand-ins for the app's other types:
  `ClaudeModel.swift`, `ClaudeAPIClient.swift`, `CoachAPIInvoking.swift`,
  `ProfileService.swift`, `AIChoiceRows.swift` and `OnboardingView.swift`
  (with its iOS-only modifiers removed).
- Run on macOS the same way: the 34 tests of `ClaudeAPIClientRetryTests`
  (the stubbed URL session included) and the 7 second-run tests of
  `ProfileServiceTests` (against a stand-in store), all passing.
- **Not verified: the new request against Anthropic's API.** No key was
  used. The first real call on a current model is the first test of
  `output_config.effort` and the larger `max_tokens` from this app.

## CI on this branch

Commit `c18f19a` (the two feature commits), read through the public API; the
logs and the result bundle cannot be read without a GitHub sign-in.

1. Run 52121223044: Release build passed. iPhone 18 Pro failed one test,
   `test_recentWholeMealLogsFromHomeInTwoTaps`, with "Timed out while
   launching application via Xcode" (a known infrastructure failure); every
   other test passed. iPhone Duo: the test step ended after 4 minutes with no
   test result.
2. Runs 52129092890 and 52131536352 (the same commit on
   `claude/setup-again-and-ai-refresh-rerun`): GitHub assigned no runner
   ("The job was not acquired by Runner of type hosted even after multiple
   attempts") to all three jobs, then to the Release build and the Duo. In the
   second, iPhone 18 Pro ran and passed in full.
3. Run 52137396534 (same commit, same temporary branch): iPhone 18 Pro passed
   in full again. Release build got no runner. iPhone Duo ran and failed one
   test, `testNutritionFirstFoodLogsFromTodayWithoutSetup`: "The nutrition
   card opens the day view".

That Duo failure is the one the widget branch met on `8716a65`, before this
branch existed, and it has passed on the Duo twice since (`96cd146`). This
branch does not change that path. It is an assertion, not an infrastructure
failure, so it was not run again as it stood.

What the failure says: the test taps the card again while the card can still
take a tap, so a plainly lost tap is covered. It failed anyway, which means
that after the first tap the card could not be tapped and the day view was not
there. The app was running (a crash is reported differently). **The cause is
not proven.** The working guess: on the Duo's inner display the card is on
screen the moment Today appears, Today is still laying out, and the tap,
aimed at a frame read a moment earlier, lands on a neighbour ("Quick add
meal" is 8 points under the card and opens a sheet over it).

Test-only change in the third commit:

- `waitUntilStill`: the test taps the card only after its frame reads the
  same twice, 0.75 s apart.
- `screenSummary`: the assertion's message now names, on one line, the
  navigation bars, alerts, sheets, selected tab and nutrition controls on
  screen. CI's failure list shows only a message's first line, so the
  multi-line `debugDescription` other helpers attach never reaches it. If
  this fails again, that line is the evidence the guess lacks.

No assertion was removed or loosened.

## Follow-ups not done here

- Streaming the reply, which would remove the long silent wait on plans.
- A declined or empty reply is not counted against Daily AI use, though
  Anthropic may bill part of it.
