import XCTest

@MainActor
final class PersonalOptimizationSmokeTests: XCTestCase {
    private func launchApp(mascot: Bool = false, onboarding: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        if mascot { app.launchArguments.append("--ui-testing-mascot") }
        if onboarding { app.launchArguments.append("--ui-testing-onboarding") }
        app.launch()
        return app
    }

    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Timeouts are sized for shared CI runners, where app launch alone can
    /// take 10+ seconds and a navigation push can trail the tap by several
    /// seconds. Local runs pass in a fraction of these budgets; a genuine
    /// regression still fails, just a few seconds slower.
    func testPrimaryNavigationAndScheduleSettings() {
        continueAfterFailure = false
        let app = launchApp()
        XCTAssertTrue(waitForTab("Today", in: app, timeout: 15))
        tapTab("Dojo", in: app)
        XCTAssertTrue(app.navigationBars["The Dojo"].waitForExistence(timeout: 10))
        openScheduleRow("Time anchors", in: app)
        XCTAssertTrue(app.navigationBars["Time anchors"].waitForExistence(timeout: 10))
    }

    /// Saving time anchors over a seeded week asks whether to re-apply it.
    /// "Save anchors only" is a real choice, not the dialog's cancel button,
    /// which a popover presentation (unfolded iPhone Duo, newer iPhones) hides.
    /// Settings > Data and about > Reset erases the profile and returns to
    /// setup. The erase button stays disabled until RESET is typed.
    func test_resetAppReturnsToSetup() {
        continueAfterFailure = false
        let app = launchApp()
        XCTAssertTrue(waitForTab("Dojo", in: app, timeout: 15))
        tapTab("Dojo", in: app)
        openSettingsGroup("settings.group.data", titled: "Data and about", in: app)
        let reset = app.buttons["settings.reset"]
        _ = reset.waitForExistence(timeout: 10)
        for _ in 0..<10 where !canTap(reset, in: app) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(reset), "Reset is in Settings > Data and about")
        reset.tap()
        let confirm = app.buttons["reset.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertFalse(confirm.isEnabled, "Erase waits for the typed confirmation")
        let field = app.textFields["reset.confirmation"]
        type("RESET", into: field, in: app)
        // The button re-renders a moment after the text binding changes, so a
        // loaded simulator can still report it disabled right after typing.
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: confirm)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 5), .completed, "Typing RESET enables the erase")
        // Return submits the confirmation, so no tap has to land clear of the keyboard.
        field.typeText("\n")
        XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 20), "Setup shows after the reset")
    }

    func test_timeAnchorsSaveOnlyIsOfferedAndKeepsTheAnchors() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-seeded-schedule"]
        app.launch()
        XCTAssertTrue(waitForTab("Dojo", in: app, timeout: 15))
        tapTab("Dojo", in: app)
        openScheduleRow("Time anchors", in: app)
        XCTAssertTrue(app.navigationBars["Time anchors"].waitForExistence(timeout: 10))
        // The form creates rows only near the viewport; Save sits near the end.
        let save = app.buttons["Save anchors"]
        for _ in 0..<8 where !canTap(save, in: app) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(save), "Save anchors is on screen")
        save.tap()
        let saveOnly = app.buttons["Save anchors only"]
        XCTAssertTrue(waitUntilHittable(saveOnly), "The re-apply prompt offers saving the anchors only")
        saveOnly.tap()
        let feedback = app.staticTexts["Anchors saved."]
        for _ in 0..<3 where !feedback.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(feedback.exists, "The anchors stay saved without a re-apply")
    }

    func testQuickWaterLogShowsConfirmation() {
        continueAfterFailure = false
        let app = launchApp()
        tapTab("Water", in: app)
        let quickLog = app.buttons["hydration.quick.8"]
        XCTAssertTrue(quickLog.waitForExistence(timeout: 15))
        quickLog.tap()
        XCTAssertTrue(app.staticTexts["Streak alive."].waitForExistence(timeout: 10))
    }

    func testTodayCoachCanStartAndSaveWorkoutWithoutSetup() {
        continueAfterFailure = false
        let app = launchApp(mascot: true)
        let start = app.buttons["today.startWorkout"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        // Today's plan now lists its exercises above, so allow a longer scroll.
        for _ in 0..<6 where !canTap(start, in: app) { app.swipeUp() }
        start.tap()
        let finish = app.buttons["customActivity.finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 10), "The Today action starts the timer directly")
        tapTab("Dojo", in: app)
        let companion = app.buttons["mascot.companion"]
        XCTAssertTrue(companion.waitForExistence(timeout: 10))
        XCTAssertEqual(companion.label, "Training", "The mascot stays live after leaving Today")
        tapTab("Today", in: app)
        for _ in 0..<4 where !canTap(finish, in: app) { app.swipeUp() }
        finish.tap()
        XCTAssertTrue(app.staticTexts["Daily win earned · +50 XP"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["today.trainAnyway"].exists, "Starting a workout must not also select rest")
        tapTab("Dojo", in: app)
        XCTAssertTrue(companion.waitForExistence(timeout: 10))
        XCTAssertEqual(companion.label, "Daily win")
    }

    /// Nutrition Phase 1: a first-time user logs a food from Today with no
    /// targets, no database, and no Health authorization (skipped under
    /// --ui-testing). The day view lists it and the Today card totals it.
    func testNutritionFirstFoodLogsFromTodayWithoutSetup() {
        continueAfterFailure = false
        let app = launchApp()
        // Match the card by identifier whatever element type it is exposed as,
        // scrolling in case it is not near the viewport yet.
        XCTAssertTrue(waitForTab("Today", in: app, timeout: 15))
        let card = app.descendants(matching: .any).matching(identifier: "today.nutritionCard").firstMatch
        for _ in 0..<4 where !card.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(card.exists, "Today shows the nutrition card")
        for _ in 0..<4 where !canTap(card, in: app) { app.swipeUp() }
        // On the iPhone Duo's inner display the card is on screen the moment
        // Today appears, while Today is still laying out. A tap is aimed at
        // the frame read just before it, so a late shift sends it to a
        // neighbour (Quick add meal sits right under the card). Tap only
        // once the card has stopped moving.
        _ = card.waitUntilStill()
        // Settling can also carry the card below the window; scroll it back.
        if !canTap(card, in: app) {
            for _ in 0..<4 where !canTap(card, in: app) { app.swipeUp() }
            _ = card.waitUntilStill(timeout: 5)
        }
        card.tap()

        let addBreakfast = app.buttons["nutrition.add.breakfast"]
        // A tap can also be lost outright, or Today can relayout as it lands
        // and carry the card off screen (seen on the Duo once Today grew).
        // While Today still shows the card, bring it back into view and send
        // the tap again, as openScheduleRow does.
        for _ in 0..<2 where !addBreakfast.waitForExistence(timeout: 8) && card.exists {
            for _ in 0..<4 where !canTap(card, in: app) { app.swipeUp() }
            for _ in 0..<6 where !canTap(card, in: app) { app.swipeDown() }
            guard canTap(card, in: app) else { break }
            _ = card.waitUntilStill(timeout: 5)
            card.tap()
        }
        // This step has failed on the Duo with the card no longer tappable
        // and no day view. The message names what was on screen instead.
        let watched = ["nutrition.", "today.nutritionCard", "today.quickAddMeal"]
        XCTAssertTrue(addBreakfast.waitForExistence(timeout: 10),
                      "The nutrition card opens the day view. On screen: \(app.screenSummary(watching: watched))")
        addBreakfast.tap()

        let name = app.textFields["nutrition.newFood.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "An empty food list opens straight on New food")
        name.tap()
        name.typeText("Test oats")
        let calories = app.textFields["nutrition.newFood.calories"]
        calories.tap()
        calories.typeText("200")
        let protein = app.textFields["nutrition.newFood.protein"]
        protein.tap()
        protein.typeText("20")

        tapClearOfKeyboard(app.buttons["nutrition.newFood.log"], in: app)

        XCTAssertTrue(app.staticTexts["Test oats"].waitForExistence(timeout: 10))
        let breakfastTotal = app.staticTexts["nutrition.total.breakfast"]
        XCTAssertTrue(breakfastTotal.waitForExistence(timeout: 5), "The breakfast header totals the slot")
        XCTAssertEqual(breakfastTotal.label, "200 kcal")

        // Setting targets is the opt-in: from then on protein and calories
        // remaining lead Today, visible without scrolling (spec criterion).
        let setTargets = app.buttons["nutrition.targets"]
        XCTAssertTrue(setTargets.waitForExistence(timeout: 5))
        setTargets.tap()
        let saveTargets = app.buttons["nutrition.targets.save"]
        XCTAssertTrue(saveTargets.waitForExistence(timeout: 10))
        saveTargets.tap()
        XCTAssertTrue(app.buttons["nutrition.targets"].waitForExistence(timeout: 10), "Back on the day view after saving")

        goBack(in: app)
        XCTAssertTrue(waitForTab("Today", in: app, timeout: 10))
        // Today keeps the scroll offset from the earlier swipes; the criterion
        // is about the top of the list, so return there first.
        for _ in 0..<3 { app.swipeDown() }
        let proteinLeft = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'g protein left'")).firstMatch
        XCTAssertTrue(proteinLeft.waitForExistence(timeout: 10), "The Today card shows protein remaining once targets exist")
        XCTAssertTrue(canTap(proteinLeft, in: app), "Protein remaining is visible without scrolling")
    }

    func testTodayRestDayDoesNotStartWorkout() {
        continueAfterFailure = false
        let app = launchApp(mascot: true)
        let rest = app.buttons["today.restDay"]
        XCTAssertTrue(rest.waitForExistence(timeout: 15))
        for _ in 0..<4 where !canTap(rest, in: app) { app.swipeUp() }
        rest.tap()
        let train = app.buttons["today.trainAnyway"]
        XCTAssertTrue(train.waitForExistence(timeout: 10), "A rest day offers Train today")
        XCTAssertFalse(app.buttons["customActivity.finish"].exists)
        XCTAssertFalse(app.staticTexts["Daily win earned · +50 XP"].exists)
        tapTab("Dojo", in: app)
        let companion = app.buttons["mascot.companion"]
        XCTAssertTrue(companion.waitForExistence(timeout: 10))
        XCTAssertEqual(companion.label, "Recovery day")
        tapTab("Today", in: app)
        for _ in 0..<4 where !canTap(train, in: app) { app.swipeUp() }
        train.tap()
        XCTAssertTrue(rest.waitForExistence(timeout: 10), "Train today turns the rest day back into a training day")
    }

    func testDojoCompanionAcrossStandardTabs() {
        continueAfterFailure = false
        let app = launchApp(mascot: true)
        XCTAssertTrue(waitForTab("Today", in: app, timeout: 20))
        XCTAssertTrue(app.staticTexts["today.dailyCoach"].waitForExistence(timeout: 15))
        capture("dojo-01-today", app: app)
        for (tab, title, shot) in [("Fast", "Fasting", "02"), ("Water", "Hydration", "03"),
                                   ("Train", "Training", "04"), ("Dojo", "The Dojo", "05")] {
            tapTab(tab, in: app)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
            capture("dojo-\(shot)-\(tab)", app: app)
        }
        let companion = app.buttons["mascot.companion"]
        XCTAssertTrue(waitUntilHittable(companion))
        companion.tap()
        let gallery = app.buttons["mascot.reactionsGallery"]
        XCTAssertTrue(waitUntilHittable(gallery))
        gallery.tap()
        XCTAssertTrue(app.buttons["mascot.preview.training"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["Kohaku"].waitForExistence(timeout: 5))
        capture("dojo-06-gallery", app: app)
        let trophy = app.buttons["mascot.preview.achievement"]
        for _ in 0..<3 where !canTap(trophy, in: app) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(trophy))
        trophy.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: trophy)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        goBack(in: app)
        XCTAssertTrue(app.buttons["dojo.goals"].waitForExistence(timeout: 5))
        let awards = app.buttons["dojo.tile.achievements"]
        for _ in 0..<5 where !canTap(awards, in: app) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(awards))
        capture("dojo-07-tiles", app: app)
        awards.tap()
        XCTAssertTrue(app.buttons["achievements.edit"].waitForExistence(timeout: 10))
        capture("dojo-08-goals", app: app)
    }

    func testMascotPreviewsDoNotChangeLiveStateOrEarnWorkoutCredit() {
        continueAfterFailure = false
        let app = launchApp(mascot: true)
        tapTab("Dojo", in: app)
        let companion = app.buttons["mascot.companion"]
        XCTAssertTrue(companion.waitForExistence(timeout: 10))
        let originalState = companion.label
        let gallery = app.buttons["mascot.reactionsGallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        gallery.tap()
        for state in ["training", "recovering", "comeback", "celebrating"] {
            let preview = app.buttons["mascot.preview.\(state)"]
            for _ in 0..<3 where !canTap(preview, in: app) { app.swipeUp() }
            XCTAssertTrue(preview.waitForExistence(timeout: 5))
            preview.tap()
            capture("Mascot \(state)", app: app)
        }
        goBack(in: app)
        XCTAssertTrue(companion.waitForExistence(timeout: 10))
        XCTAssertEqual(companion.label, originalState)
        tapTab("Today", in: app)
        XCTAssertTrue(app.buttons["today.startWorkout"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Daily win earned · +50 XP"].exists)
    }

    func testFirstLaunchQuickProfileSetsTodaysWorkoutGoal() {
        continueAfterFailure = false
        let app = launchApp(onboarding: true)
        let next = app.buttons["onboarding.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        capture("Quick profile, empty measurements", app: app)
        next.tap()
        // Empty measurements get an inline hint under the fields, not an error banner.
        let hint = app.descendants(matching: .any)["onboarding.bodyHint"]
        // The form scrolls the hint into view; on the iPhone Duo's short
        // screen a lazy form row can still be off screen for a moment.
        for _ in 0..<2 where !hint.waitForExistence(timeout: 4) { app.swipeUp() }
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Dismiss error"].exists)
        let name = app.textFields["onboarding.name"]
        // The form scrolled down to the hint; the name field is back at the top.
        for _ in 0..<3 where !canTap(name, in: app) { app.swipeDown() }
        name.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        name.typeText("Alex")
        app.toolbars.buttons["Done"].tap()
        let height = app.textFields["onboarding.height"]
        for _ in 0..<3 where !canTap(height, in: app) { app.swipeUp() }
        height.tap()
        height.typeText("5")
        app.toolbars.buttons["Done"].tap()
        let inches = app.textFields["onboarding.inches"]
        for _ in 0..<3 where !canTap(inches, in: app) { app.swipeUp() }
        inches.tap()
        inches.typeText(XCUIKeyboardKey.delete.rawValue + "4")
        app.toolbars.buttons["Done"].tap()
        let weight = app.textFields["onboarding.weight"]
        for _ in 0..<3 where !canTap(weight, in: app) { app.swipeUp() }
        weight.tap()
        weight.typeText("145")
        app.toolbars.buttons["Done"].tap()
        next.tap()
        // Fasting step: off by default. Turning it on asks about fasted
        // training, and Continue waits for that answer.
        let fasts = app.switches["fasting.enabled"]
        XCTAssertTrue(waitUntilHittable(fasts))
        XCTAssertTrue(next.isEnabled, "Fasting is optional")
        fasts.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let trainsFasted = app.segmentedControls["fasting.trainsFasted"]
        XCTAssertTrue(trainsFasted.waitForExistence(timeout: 10))
        for _ in 0..<3 where !canTap(trainsFasted, in: app) { app.swipeUp() }
        XCTAssertFalse(next.isEnabled)
        trainsFasted.buttons["No"].tap()
        capture("Quick profile, fasting", app: app)
        next.tap()
        let minutes = app.segmentedControls["onboarding.minutes"]
        XCTAssertTrue(minutes.waitForExistence(timeout: 10))
        minutes.buttons["20 min"].tap()
        capture("Quick profile, goals", app: app)
        let female = app.buttons["onboarding.ninja_female"]
        for _ in 0..<3 where !canTap(female, in: app) { app.swipeUp() }
        XCTAssertTrue(app.buttons["onboarding.kohaku"].isSelected)
        female.tap()
        next.tap()
        // Your day step: wake time, bedtime and reminders. Someone who fasts
        // is offered the fast reminders; nothing is turned on here.
        XCTAssertTrue(app.navigationBars["Your day"].waitForExistence(timeout: 10))
        let fastReminder = app.switches["onboarding.reminder.fastStart"]
        for _ in 0..<2 where !fastReminder.waitForExistence(timeout: 4) { app.swipeUp() }
        XCTAssertTrue(fastReminder.waitForExistence(timeout: 5), "Fasting is on, so setup offers the fast reminders")
        XCTAssertFalse(app.switches["onboarding.reminder.water"].exists)
        capture("Quick profile, your day", app: app)
        XCTAssertTrue(next.isEnabled, "The default wake time and bedtime are fine")
        next.tap()
        // Coach and AI step: optional. Sharing is off and no key is set, and
        // Continue asks for neither.
        XCTAssertTrue(app.navigationBars["Coach and AI"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["onboarding.apiKey"].waitForExistence(timeout: 5))
        capture("Quick profile, coach and AI", app: app)
        XCTAssertTrue(next.isEnabled, "The Coach and AI step is optional")
        next.tap()
        // Apple Health step: optional, skipped here.
        XCTAssertTrue(app.navigationBars["Apple Health"].waitForExistence(timeout: 10))
        next.tap()
        let start = app.buttons["today.startWorkout"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        XCTAssertEqual(start.label, "Start 20-min walking")
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
        tapTab("Dojo", in: app)
        XCTAssertTrue(app.buttons["mascot.companion"].waitForExistence(timeout: 10))
    }

    /// Settings > Run setup again reopens the setup steps over the profile
    /// that is already there, with Cancel, and saving returns to Settings:
    /// no reset and no first-launch screen.
    func testRunSetupAgainWalksTheStepsAndReturnsToSettings() {
        continueAfterFailure = false
        let app = launchApp()
        XCTAssertTrue(waitForTab("Dojo", in: app, timeout: 15))
        tapTab("Dojo", in: app)
        let tile = app.buttons["dojo.tile.settings"]
        XCTAssertTrue(tile.waitForExistence(timeout: 15))
        for _ in 0..<5 where !canTap(tile, in: app) { app.swipeUp() }
        tile.tap()
        let settings = app.navigationBars["Settings"]
        for _ in 0..<2 where !settings.waitForExistence(timeout: 8) && canTap(tile, in: app) {
            tile.tap()
        }
        let runSetup = app.buttons["settings.runSetup"]
        XCTAssertTrue(waitUntilHittable(runSetup, timeout: 15),
                      "Settings offers Run setup again. Screen now:\n\(app.debugDescription)")
        runSetup.tap()
        let next = app.buttons["onboarding.continue"]
        // A tap can be lost while the list settles; send it again while the
        // row can still take one, as openSettingsGroup does.
        for _ in 0..<2 where !next.waitForExistence(timeout: 8) && canTap(runSetup, in: app) {
            runSetup.tap()
        }
        XCTAssertTrue(next.waitForExistence(timeout: 10), "Setup opens over Settings")
        XCTAssertTrue(app.navigationBars["Make it yours"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["onboarding.cancel"].exists, "A second run can be cancelled")
        capture("Run setup again, first step", app: app)
        // The profile's height and weight are filled in, so the first step
        // passes with nothing typed.
        var showing = "Make it yours"
        for title in ["Your fasting", "Your daily plan", "Your day", "Coach and AI", "Apple Health"] {
            if showing == "Your fasting" {
                // This profile fasts and was never asked about fasted
                // training; Continue waits for that answer, as on first run.
                let trainsFasted = app.segmentedControls["fasting.trainsFasted"]
                if trainsFasted.waitForExistence(timeout: 5) {
                    for _ in 0..<3 where !canTap(trainsFasted, in: app) { app.swipeUp() }
                    trainsFasted.buttons["No"].tap()
                }
            }
            XCTAssertTrue(waitUntilHittable(next), "Continue can take a tap on \(showing)")
            next.tap()
            let bar = app.navigationBars[title]
            if !bar.waitForExistence(timeout: 8), app.navigationBars[showing].exists, canTap(next, in: app) {
                next.tap()
            }
            XCTAssertTrue(bar.waitForExistence(timeout: 10),
                          "\(showing) continues to \(title). Screen now:\n\(app.debugDescription)")
            showing = title
        }
        XCTAssertFalse(app.descendants(matching: .any)["onboarding.bodyHint"].exists)
        XCTAssertEqual(next.label, "Save", "A second run saves; it does not start the day again")
        next.tap()
        XCTAssertTrue(waitUntilHittable(runSetup, timeout: 15), "Saving returns to Settings")
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
        XCTAssertFalse(app.buttons["Dismiss error"].exists, "No error banner after the save")
    }

    /// A different person on a fresh install: metric units, height in
    /// centimetres with the inches field never touched, fasting left off,
    /// Apple Health skipped and no AI key. Setup must finish on the first
    /// try and Today must show Health as optional, with no error anywhere.
    func testFirstLaunchNewUserMetricReachesTodayWithoutErrors() {
        continueAfterFailure = false
        let app = launchApp(onboarding: true)
        let next = app.buttons["onboarding.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        let units = app.segmentedControls["onboarding.units"]
        XCTAssertTrue(waitUntilHittable(units))
        units.buttons["cm / kg"].tap()
        XCTAssertFalse(app.textFields["onboarding.inches"].exists, "Metric has no inches field")
        let height = app.textFields["onboarding.height"]
        for _ in 0..<3 where !canTap(height, in: app) { app.swipeUp() }
        height.tap()
        height.typeText("165")
        app.toolbars.buttons["Done"].tap()
        let weight = app.textFields["onboarding.weight"]
        for _ in 0..<3 where !canTap(weight, in: app) { app.swipeUp() }
        weight.tap()
        weight.typeText("60")
        app.toolbars.buttons["Done"].tap()
        capture("New user, metric profile", app: app)
        next.tap()
        XCTAssertTrue(app.switches["fasting.enabled"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["onboarding.bodyHint"].exists)
        XCTAssertTrue(next.isEnabled, "Fasting is off and asks nothing")
        next.tap()
        XCTAssertTrue(app.segmentedControls["onboarding.minutes"].waitForExistence(timeout: 10))
        next.tap()
        // Your day step: fasting is off, so the water check is offered in
        // place of the fast reminders. Left as it is.
        XCTAssertTrue(app.navigationBars["Your day"].waitForExistence(timeout: 10))
        let waterReminder = app.switches["onboarding.reminder.water"]
        for _ in 0..<2 where !waterReminder.waitForExistence(timeout: 4) { app.swipeUp() }
        XCTAssertTrue(waterReminder.waitForExistence(timeout: 5), "Fasting is off, so setup offers the water check")
        XCTAssertFalse(app.switches["onboarding.reminder.fastStart"].exists)
        capture("New user, your day", app: app)
        next.tap()
        // Coach and AI step: skipped, so AI stays off.
        XCTAssertTrue(app.navigationBars["Coach and AI"].waitForExistence(timeout: 10))
        next.tap()
        XCTAssertTrue(app.navigationBars["Apple Health"].waitForExistence(timeout: 10))
        capture("New user, Apple Health step", app: app)
        next.tap()
        let start = app.buttons["today.startWorkout"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
        XCTAssertFalse(app.buttons["Dismiss error"].exists, "No error banner after setup")
        // The Health header is one button whose label carries the status line.
        let health = app.buttons["today.healthDetails"]
        XCTAssertTrue(health.waitForExistence(timeout: 10))
        XCTAssertTrue(health.label.contains("Optional. Tap to connect."), "Health label: \(health.label)")
        XCTAssertFalse(health.label.contains("needs attention"))
        XCTAssertFalse(app.descendants(matching: .any)["healthkit.error"].exists)
        capture("New user, Today", app: app)
    }

    func testInBodyManualScanPersistsAndShowsMuscleEstimate() {
        continueAfterFailure = false
        let app = launchApp()
        tapTab("Train", in: app)
        let entry = app.buttons["InBody Progress Coach"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
        app.buttons["Add or import InBody scans"].tap()
        app.buttons["Type values"].tap()
        for (label, value) in [("Height (in)", "70"), ("Weight (lb)", "200"),
                               ("Skeletal muscle (lb)", "90"), ("Lean body mass (lb)", "160"),
                               ("Body-fat mass (lb)", "40"), ("Body fat (%)", "20")] {
            type(value, into: app.textFields[label], in: app)
        }
        // On the iPhone Duo the bar with Save hides while the number pad is up,
        // and the pad has no return key: scrolling the form closes it.
        let keyboard = app.keyboards.firstMatch
        for _ in 0..<3 where keyboard.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.33))
                .press(forDuration: 0.05,
                       thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.40)),
                       withVelocity: .slow,
                       thenHoldForDuration: 0.3)
            _ = keyboard.waitForNonExistence(timeout: 3)
        }
        XCTAssertFalse(keyboard.exists, "Scrolling the form closes the number pad")
        let save = app.buttons["inbody.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "The scan editor is still open. Screen now:\n\(app.debugDescription)")
        save.tap()
        XCTAssertTrue(app.staticTexts["Estimated skeletal muscle"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Edit latest scan"].exists)
    }

    /// A photo of the result sheet prefills the editor for review. The UI-test
    /// hook reads a synthetic sample sheet through the real recognizer, since
    /// tests cannot drive the system photo picker.
    func testInBodyPhotoPrefillsValuesForReview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-inbody-photo"]
        app.launch()
        tapTab("Train", in: app)
        let entry = app.buttons["InBody Progress Coach"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
        app.buttons["Add or import InBody scans"].tap()
        app.buttons["Choose photo"].tap()
        let summary = app.descendants(matching: .any)["inbody.photo.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 30), "The sheet is read and the editor opens for review")
        XCTAssertEqual(app.textFields["Weight (lb)"].value as? String, "200")
        XCTAssertEqual(app.textFields["Skeletal muscle (lb)"].value as? String, "88.2")
        XCTAssertEqual(app.textFields["Body fat (%)"].value as? String, "22.5")
        app.buttons["inbody.save"].tap()
        // A labeled row also exposes its label and value as one combined text.
        XCTAssertTrue(app.staticTexts["Estimated skeletal muscle, 88.2 lb"].waitForExistence(timeout: 10),
                      "The reviewed values were saved")
        XCTAssertTrue(app.staticTexts["200.0 lb"].exists)
        XCTAssertTrue(app.staticTexts["March 14, 2026"].exists, "The sheet's test date, not today")
    }

    /// Train: "New workout" starts empty and named by the user, exercises are
    /// added as you go, and the finished workout becomes the repeat tile.
    func test_newWorkoutBuildsAsYouGoAndBecomesTheRepeatTile() {
        continueAfterFailure = false
        let app = launchApp()
        tapTab("Train", in: app)
        let newWorkout = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "New workout")).firstMatch
        XCTAssertTrue(newWorkout.waitForExistence(timeout: 15))
        for _ in 0..<4 where !canTap(newWorkout, in: app) { app.swipeUp() }
        newWorkout.tap()
        type("Pull day", into: app.textFields["lift.new.name"], in: app)
        let start = app.buttons["lift.new.start"]
        XCTAssertTrue(waitUntilHittable(start))
        start.tap()
        let exerciseName = app.textFields["lift.addExercise.name"]
        XCTAssertTrue(exerciseName.waitForExistence(timeout: 10), "The empty workout asks for its first exercise")
        type("Chin-up", into: exerciseName, in: app)
        tapClearOfKeyboard(app.buttons["Add custom exercise"], in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5),
                      "Adding the exercise closes its keyboard")
        tapClearOfKeyboard(app.buttons["lift.addSet"].firstMatch, in: app)
        let confirm = app.buttons["lift.confirmSet"]
        for _ in 0..<5 where !canTap(confirm, in: app) { app.swipeUp() }
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["lift.editSet"].firstMatch.waitForExistence(timeout: 10), "The set is logged")
        let end = app.buttons["End workout"]
        for _ in 0..<6 where !canTap(end, in: app) { app.swipeUp() }
        // The set's keyboard can still be up here: a plain tap then lands on the keyboard
        // and the workout never ends (CI run 49555976796 on iPhone 18 Pro).
        tapClearOfKeyboard(end, in: app)
        // Ending waits on a Health read and on Live Activities closing before it dismisses, which
        // took over 10 s once on a loaded CI simulator (passed the two runs before), so allow 30.
        // On a miss the message carries the screen's elements, since CI can't fetch the result bundle.
        XCTAssertTrue(app.navigationBars["New workout"].waitForExistence(timeout: 30),
                      "Ending returns to the start screen. Screen now:\n\(app.debugDescription)")
        goBack(in: app)
        let repeatTile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pull day")).firstMatch
        XCTAssertTrue(repeatTile.waitForExistence(timeout: 10), "The finished workout is offered by its own name")
        for _ in 0..<4 where !canTap(repeatTile, in: app) { app.swipeUp() }
        repeatTile.tap()
        XCTAssertTrue(app.staticTexts["Chin-up"].waitForExistence(timeout: 10), "Repeat lists the same exercises")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Last time")).firstMatch.exists)
        XCTAssertTrue(app.buttons["lift.startWorkout"].exists)
    }

    func test_recentWholeMealLogsFromHomeInTwoTaps() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-repeat-meals"]
        app.launch()
        let quickAdd = app.buttons["today.quickAddMeal"]
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 15))
        XCTAssertTrue(canTap(quickAdd, in: app), "Quick add is visible without scrolling when nutrition has targets")
        quickAdd.tap() // Tap 1: Home -> Recent.
        let repeatMeal = app.buttons["nutrition.repeatMeal"].firstMatch
        XCTAssertTrue(repeatMeal.waitForExistence(timeout: 10))
        capture("Recent meals", app: app)
        repeatMeal.tap() // Tap 2: log the complete original portion.
        // Durable result, not the 1.8-second confirmation banner (too brief to
        // assert on reliably on shared CI runners): the fixture's 2 × 40 g oats
        // (10 g protein) brings today's 150 g protein target to 140 g left.
        XCTAssertTrue(app.staticTexts["140 g protein left"].waitForExistence(timeout: 10),
                      "The repeated meal counts toward today on the Home card")
        XCTAssertTrue(quickAdd.exists)
    }

    func test_savedMealLogsFromHomeInThreeTaps() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-repeat-meals"]
        app.launch()
        let quickAdd = app.buttons["today.quickAddMeal"]
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 15))
        quickAdd.tap() // Tap 1.
        app.buttons["Saved meals"].tap() // Tap 2.
        let log = app.buttons["nutrition.logSavedMeal"].firstMatch
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        capture("Saved meals", app: app)
        log.tap() // Tap 3.
        XCTAssertTrue(app.staticTexts["140 g protein left"].waitForExistence(timeout: 10),
                      "The saved meal counts toward today on the Home card")
    }

    func test_saveMealAndCopyPreviewCancelThenConfirm() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-repeat-meals"]
        app.launch()
        let card = app.buttons["today.nutritionCard"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.tap()
        tapToolbarButton("Previous day", in: app)
        let actions = app.buttons["nutrition.actions.breakfast"]
        XCTAssertTrue(actions.waitForExistence(timeout: 10))
        for _ in 0..<3 where !canTap(actions, in: app) { app.swipeUp() }
        actions.tap()
        app.buttons["Save meal"].tap()
        let name = app.textFields["nutrition.savedMeal.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap(); name.typeText("Weekend oats")
        app.buttons["nutrition.mealAction.confirm"].tap()
        // The sheet closes only when the save succeeds (a failure keeps it open
        // with an error). The confirmation banner lasts 1.8 seconds, too brief
        // to assert on reliably on shared CI runners (CI run #37).
        XCTAssertTrue(name.waitForNonExistence(timeout: 10), "Saving closes the sheet")
        tapToolbarButton("Today", in: app)
        app.buttons["nutrition.copyYesterday"].tap()
        XCTAssertTrue(app.staticTexts["Test oats"].waitForExistence(timeout: 10))
        capture("Copy meal preview", app: app)
        // Tap Cancel only once the sheet has finished rising; a tap during that animation
        // was dropped on a loaded runner and the preview stayed open (CI run 49555976796).
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(waitUntilHittable(cancel))
        cancel.tap()
        // Wait out the sheet's closing animation; checking at once read the preview's own row.
        XCTAssertTrue(app.staticTexts["Test oats"].waitForNonExistence(timeout: 10), "Cancel does not append food")
        app.buttons["nutrition.copyYesterday"].tap()
        app.buttons["nutrition.mealAction.confirm"].tap()
        XCTAssertTrue(app.staticTexts["Test oats"].waitForExistence(timeout: 10), "Confirm appends the copied food")

        // The saved meal is durable and reachable from Home. Back responds only
        // once the copy sheet has finished closing; under load a tap sent
        // during that animation was lost, so wait for it and retry once.
        let back = backButton(in: app)
        XCTAssertTrue(waitUntilHittable(back), "Back to Today")
        back.tap()
        let quickAdd = app.buttons["today.quickAddMeal"]
        if !quickAdd.waitForExistence(timeout: 5), canTap(back, in: app) { back.tap() }
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 10))
        quickAdd.tap()
        app.buttons["Saved meals"].tap()
        XCTAssertTrue(app.staticTexts["Weekend oats"].waitForExistence(timeout: 10), "The new saved meal is listed")
    }

    /// Suggested workout from Train: Review shows the plan, Start creates the
    /// linked session, and the first set prefills from the coach's load.
    func test_suggestedLiftReviewStartsWorkoutWithPrefilledSet() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-suggested-lift"]
        app.launch()
        tapTab("Train", in: app)
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout: 15), "The suggestion card offers Review")
        for _ in 0..<3 where !canTap(review, in: app) { app.swipeUp() }
        review.tap()
        XCTAssertTrue(app.staticTexts["Goblet squat"].waitForExistence(timeout: 10), "Review shows the suggested plan")
        let start = app.buttons["lift.startWorkout"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        for _ in 0..<4 where !canTap(start, in: app) { app.swipeUp() }
        start.tap()
        let addSet = app.buttons["lift.addSet"].firstMatch
        XCTAssertTrue(addSet.waitForExistence(timeout: 10), "Start opens the active workout")
        for _ in 0..<4 where !canTap(addSet, in: app) { app.swipeUp() }
        addSet.tap()
        let weight = app.textFields["lift.setWeight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 10))
        XCTAssertEqual(weight.value as? String, "40", "The coach's suggested load prefills the first set")
        // Log set sits at the bottom of the form, created only once scrolled near.
        let confirm = app.buttons["lift.confirmSet"]
        for _ in 0..<5 where !canTap(confirm, in: app) { app.swipeUp() }
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["lift.editSet"].firstMatch.waitForExistence(timeout: 10), "The logged set is listed and editable")
    }

    /// Today shows the same card inside its plan section; Today hosts the
    /// destination itself, so Review must still open the plan from there.
    func test_suggestedLiftOpensFromToday() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-suggested-lift"]
        app.launch()
        XCTAssertTrue(waitForTab("Today", in: app, timeout: 15))
        let review = app.buttons["Review"]
        let plan = app.buttons["today.trainingPlan"]
        for _ in 0..<5 where !plan.exists && !review.exists { app.swipeUp() }
        // The disclosure remembers its state between launches; open it only if closed.
        if !review.exists, plan.exists { plan.tap() }
        XCTAssertTrue(review.waitForExistence(timeout: 10), "Today's plan shows the suggestion")
        for _ in 0..<4 where !canTap(review, in: app) { app.swipeUp() }
        review.tap()
        // A tap that lands while the swipes above are still gliding only stops
        // the scroll (seen once on the iPhone Duo in CI), so tap again while the
        // plan has not opened and Review can still take the tap.
        let exercise = app.staticTexts["Goblet squat"]
        for _ in 0..<2 where !exercise.waitForExistence(timeout: 8) && canTap(review, in: app) {
            review.tap()
        }
        XCTAssertTrue(exercise.waitForExistence(timeout: 10), "Review opens the plan from Today")
        XCTAssertTrue(app.buttons["lift.startWorkout"].waitForExistence(timeout: 10))
    }

    /// Barcode hit: Quick add, the scan button, the barcode, then one tap logs
    /// it. UI tests use the typed-barcode path (no camera in the simulator)
    /// and never touch the network; the fixture food is a cached database hit.
    func test_scannedBarcodeLogsTheFoundFood() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-repeat-meals", "--ui-testing-barcode-food"]
        app.launch()
        openBarcodeScan(in: app)
        lookUpBarcode("4901234567894", in: app)
        XCTAssertTrue(app.staticTexts["nutrition.barcode.foundName"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["nutrition.barcode.foundName"].label, "Test granola")
        XCTAssertTrue(app.staticTexts[OpenFoodFactsAttribution.text].exists, "Open Food Facts is credited")
        app.buttons["nutrition.barcode.log"].tap()
        // 150 g protein target, 6 g in one serving.
        XCTAssertTrue(app.staticTexts["144 g protein left"].waitForExistence(timeout: 10), "The scanned food counts toward today")
        // The logged entry keeps crediting the database it came from.
        let card = app.buttons["today.nutritionCard"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Test granola")).firstMatch
        // The day's list creates rows only near the viewport, so the entry may
        // exist only after a scroll (seen on the iPhone Duo in CI).
        _ = row.waitForExistence(timeout: 10)
        for _ in 0..<5 where !canTap(row, in: app) { app.swipeUp() }
        XCTAssertTrue(row.exists, "The scanned food is logged on today's page. Screen now:\n\(app.debugDescription)")
        row.tap()
        let credit = app.staticTexts["nutrition.edit.attribution"]
        XCTAssertTrue(credit.waitForExistence(timeout: 10), "The entry detail credits Open Food Facts")
        XCTAssertEqual(credit.label, OpenFoodFactsAttribution.text)
    }

    /// Barcode miss: New food opens with the barcode attached, and the next
    /// scan of the same code finds the food the user created.
    func test_unknownBarcodeBecomesAFoodTheNextScanFinds() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-repeat-meals"]
        app.launch()
        openBarcodeScan(in: app)
        lookUpBarcode("0012345678905", in: app)
        let barcode = app.staticTexts["nutrition.newFood.barcode"]
        XCTAssertTrue(barcode.waitForExistence(timeout: 10), "New food carries the scanned barcode")
        XCTAssertTrue(barcode.label.contains("0012345678905"))
        type("Corner bakery roll", into: app.textFields["nutrition.newFood.name"], in: app)
        type("180", into: app.textFields["nutrition.newFood.calories"], in: app)
        type("5", into: app.textFields["nutrition.newFood.protein"], in: app)
        tapClearOfKeyboard(app.buttons["nutrition.newFood.log"], in: app)
        // Waits for the sheet to finish dismissing before Quick add is tapped again.
        openBarcodeScan(in: app)
        lookUpBarcode("0012345678905", in: app)
        XCTAssertTrue(app.staticTexts["nutrition.barcode.foundName"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["nutrition.barcode.foundName"].label, "Corner bakery roll")
    }

    private func lookUpBarcode(_ digits: String, in app: XCUIApplication) {
        let field = app.textFields["nutrition.barcode.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "The typed-barcode path is available")
        type(digits, into: field, in: app)
        let lookUp = app.buttons["nutrition.barcode.lookup"]
        XCTAssertTrue(waitUntilHittable(lookUp), "Look up is tappable")
        lookUp.tap()
    }

    /// Quick add from Today, then the sheet's Scan barcode button. Each tap
    /// waits until its target can take it: on the slower CI runner a tap sent
    /// right after Quick add found no Scan button yet (CI run for 9893f16).
    private func openBarcodeScan(in app: XCUIApplication) {
        let quickAdd = app.buttons["today.quickAddMeal"]
        XCTAssertTrue(waitUntilHittable(quickAdd, timeout: 15), "Today shows Quick add")
        quickAdd.tap()
        let scan = app.buttons["nutrition.scan"]
        XCTAssertTrue(waitUntilHittable(scan), "The add sheet shows Scan barcode")
        scan.tap()
    }

    private let tabSymbols = ["Today": "sun.max.fill", "Fast": "timer", "Water": "drop.fill", "Train": "figure.run"]

    /// Dojo > Settings > the group row with `identifier`, which opens a
    /// screen titled `title`. A tap that lands while a list is still
    /// settling is lost (seen on the iPhone Duo), so while the way in can
    /// still take a tap and nothing opened, it is sent again.
    private func openSettingsGroup(_ identifier: String, titled title: String, in app: XCUIApplication) {
        let tile = app.buttons["dojo.tile.settings"]
        XCTAssertTrue(tile.waitForExistence(timeout: 15))
        for _ in 0..<5 where !canTap(tile, in: app) { app.swipeUp() }
        tile.tap()
        let settings = app.navigationBars["Settings"]
        for _ in 0..<2 where !settings.waitForExistence(timeout: 8) && canTap(tile, in: app) {
            tile.tap()
        }
        let group = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(waitUntilHittable(group, timeout: 15),
                      "Settings lists \(title). Screen now:\n\(app.debugDescription)")
        group.tap()
        let screen = app.navigationBars[title]
        for _ in 0..<2 where !screen.waitForExistence(timeout: 8) && canTap(group, in: app) {
            group.tap()
        }
        XCTAssertTrue(screen.waitForExistence(timeout: 10),
                      "Settings > \(title) opens. Screen now:\n\(app.debugDescription)")
    }

    /// Dojo > Settings > Daily plan > the Schedule section's row named
    /// `title`, which opens a screen with the same title. The Dojo's own
    /// Advanced Setup copy of these rows went in the Dec 2026 cleanup.
    private func openScheduleRow(_ title: String, in app: XCUIApplication) {
        openSettingsGroup("settings.group.plan", titled: "Daily plan", in: app)
        let row = app.staticTexts[title]
        _ = row.waitForExistence(timeout: 10)
        for _ in 0..<10 where !canTap(row, in: app) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(row), "\(title) is in Settings > Daily plan")
        row.tap()
        // The Settings list can jump as the tap lands (seen on the iPhone
        // Duo), so the tap is lost and the row stays on screen. While the row
        // can still take a tap, send it again, as ScreenWalkTests.open() does.
        let destination = app.navigationBars[title]
        for _ in 0..<2 where !destination.waitForExistence(timeout: 8) && canTap(row, in: app) {
            row.tap()
        }
    }

    /// The navigation back button. In regular width (the Duo's inner display)
    /// the system draws it outside the NavigationBar element, so match it by
    /// the identifier UIKit gives it in either width.
    private func backButton(in app: XCUIApplication) -> XCUIElement {
        let inBar = app.navigationBars.buttons["BackButton"]
        return inBar.exists ? inBar : app.buttons["BackButton"].firstMatch
    }

    private func goBack(in app: XCUIApplication) {
        let back = backButton(in: app)
        XCTAssertTrue(waitUntilHittable(back), "A back button is showing. Screen now:\n\(app.debugDescription)")
        back.tap()
    }

    /// The keyboard's one-time "slide to type" tip covers the keyboard and takes
    /// every tap until its Continue is pressed (seen on both phones in CI). Dismiss
    /// it when it shows; the app's own Continue buttons sit above the keyboard.
    private func dismissKeyboardTip(in app: XCUIApplication) {
        let tip = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Speed up your typing")).firstMatch
        guard tip.exists else { return }
        let continues = app.buttons.matching(NSPredicate(format: "label == %@", "Continue")).allElementsBoundByIndex
        continues.first(where: { $0.frame.minY >= tip.frame.minY })?.tap()
    }

    /// A tab of the root TabView, in whichever layout the tab bar takes. In
    /// compact width (every iPhone, the iPhone Duo folded) the tabs sit in a
    /// bottom TabBar, and in regular width (the Duo's inner display) the
    /// sidebar-adaptable style draws them at the top as plain buttons; there
    /// the button itself carries the tab's SF Symbol as identifier. Some
    /// launches instead draw a floating vertical bar at the trailing edge,
    /// whose buttons carry no identifier and hold the symbol in a child image
    /// (CI, Dec 17). Either way the symbol keeps a same-named toolbar button
    /// (the day view's disabled "Today") from matching.
    private func tab(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let named = app.buttons.matching(NSPredicate(format: "label == %@", name))
        guard let symbol = tabSymbols[name] else { return named.firstMatch }
        let ownSymbol = named.matching(identifier: symbol).firstMatch
        return ownSymbol.exists ? ownSymbol : named.containing(.image, identifier: symbol).firstMatch
    }

    /// Waits for a tab in any of its layouts. `tab(_:in:)` settles on one
    /// layout's query when called, so ask again until either one shows.
    private func waitForTab(_ name: String, in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if tab(name, in: app).exists { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return false
    }

    /// Taps a tab once it can take the tap. Right after launch, or after a push,
    /// a slow runner can still be drawing the tab bar (or the Duo's top tabs),
    /// and a bare tap() looks for the button only briefly before failing.
    private func tapTab(_ name: String, in app: XCUIApplication) {
        // The screen goes in the message (built only on failure): a missing
        // tab has so far left no clue in the log about what covered it.
        XCTAssertTrue(waitForTab(name, in: app, timeout: 20),
                      "The \(name) tab is showing. Screen now:\n\(app.debugDescription)")
        let button = tab(name, in: app)
        XCTAssertTrue(waitUntilHittable(button, timeout: 20),
                      "The \(name) tab can take a tap. Screen now:\n\(app.debugDescription)")
        button.tap()
    }

    /// Taps a navigation bar button that a narrow bar may move into its "More"
    /// overflow menu, as the Duo's inner display does with the day view's arrows
    /// once the top tab bar takes the middle of the bar.
    private func tapToolbarButton(_ label: String, in app: XCUIApplication) {
        // Tab buttons carry their SF Symbol as identifier, or (in the floating
        // vertical tab bar) as a child image's; toolbar buttons here carry none.
        let symbols = Array(tabSymbols.values)
        let notATab = NSPredicate(format: "label == %@ AND NOT (identifier IN %@)", label, symbols)
        let candidates = app.buttons.matching(notATab)
        if candidates.firstMatch.waitForExistence(timeout: 5),
           let button = candidates.allElementsBoundByIndex.first(where: {
               !$0.images.matching(NSPredicate(format: "identifier IN %@", symbols)).firstMatch.exists
           }) {
            button.tap()
            return
        }
        // The bar's own overflow button, by its system identifier: other "More"
        // buttons (a meal row's actions) can come first in the tree.
        let overflow = app.buttons["BottomOverflowBarButtonItem"]
        let more = overflow.waitForExistence(timeout: 5) ? overflow : app.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5),
                      "\(label) is in the bar or its More menu. Screen now:\n\(app.debugDescription)")
        more.tap()
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(waitUntilHittable(item), "\(label) is in the More menu. Screen now:\n\(app.debugDescription)")
        item.tap()
    }

    /// Existence first, then a real frame, so hittability is never queried on
    /// a missing element or on a lazy row that is not laid out yet.
    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        guard element.waitForExistence(timeout: timeout) else { return false }
        let app = XCUIApplication()
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if canTap(element, in: app) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return false
    }

    /// `isHittable` without the trap. A lazy list or form can list a row that
    /// exists but has no laid-out frame yet (empty, not finite, or off the
    /// window). Asking `isHittable` then records "Failed to determine
    /// hittability ... Activation point invalid" as a test failure instead of
    /// returning false, which failed runs on both phones. Check the frame
    /// first, and ask `isHittable` only once it is real.
    private func canTap(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        // The center must be on screen, not just a sliver of the frame: a
        // row clipped to a sliver has no activation point, and isHittable
        // then records a failure instead of returning false. "On screen" is
        // the app's window, not app.frame: on the iPhone Duo the window can
        // be shorter than the app's frame, and a row whose center sat below
        // the window passed this check and took a tap that landed nowhere.
        guard !frame.isEmpty, frame.minX.isFinite, frame.minY.isFinite,
              app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
        return element.isHittable
    }

    /// Brings a form field into view and types into it once it holds focus.
    /// A quick flick leaves the form decelerating, and a tap during that
    /// glide only stops the scroll: on shared CI runners the field then never
    /// gets keyboard focus. Drags therefore start on the row labels (a drag
    /// that starts inside the right-aligned text fields is text interaction,
    /// not a scroll), end with a hold so no momentum remains, stay above the
    /// decimal keyboard, and move about one row at a time so a lazily
    /// rendered field cannot be skipped. Focus is confirmed, retrying the
    /// tap, before typing.
    private func type(_ text: String, into field: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Field exists")
        for _ in 0..<10 where !canTap(field, in: app) {
            dragForm(from: 0.45, to: 0.33, besides: field, in: app)
        }
        XCTAssertTrue(canTap(field, in: app), "Field scrolled into view")
        for _ in 0..<3 {
            field.tap()
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { break }
        }
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, true, "Field holds keyboard focus")
        field.typeText(text)
        dismissKeyboardTip(in: app)
    }

    /// Taps a control that may sit under the software keyboard. `isHittable`
    /// does not account for the keyboard, so a control low in a form can
    /// report hittable while the tap lands on the keyboard instead. A lazy
    /// form also creates rows only near the viewport, so the control may not
    /// exist yet. Scroll (slow drags on the label side, never starting on a
    /// field) until it exists with its center above the keyboard, then tap.
    private func tapClearOfKeyboard(_ element: XCUIElement, in app: XCUIApplication) {
        dismissKeyboardTip(in: app)
        func covered() -> Bool {
            let keyboard = app.keyboards.firstMatch
            return keyboard.exists && element.frame.midY > keyboard.frame.minY - 8
        }
        // A lazy form can list a row that is not laid out yet: it exists, but
        // its frame is empty or off the window. Asking isHittable then records
        // "Failed to determine hittability" as a test failure instead of
        // returning false, so check the frame first and scroll until it is real.
        func laidOut() -> Bool {
            guard element.exists else { return false }
            let frame = element.frame
            // Center on screen, as in canTap: a clipped sliver has no
            // activation point.
            return !frame.isEmpty && frame.minX.isFinite && frame.minY.isFinite
                && app.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
        }
        // Short-circuit order matters: frame and isHittable need a laid-out element.
        // A plain exists check: a failed waitForExistence also captures three
        // full UI snapshots for its debug description, and those piled up until
        // a snapshot timed out on the Duo.
        _ = element.waitForExistence(timeout: 2)
        for _ in 0..<10 where !laidOut() || !element.isHittable || covered() {
            let focused = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            dragForm(from: 0.45, to: 0.25, besides: element.exists ? element : focused, in: app)
        }
        XCTAssertTrue(element.exists, "Control exists")
        XCTAssertTrue(laidOut(), "Control is laid out on screen")
        XCTAssertTrue(laidOut() && element.isHittable && !covered(), "Control is clear of the keyboard")
        element.tap()
    }

    /// One slow drag up the form, from `from` to `to` of the window's height,
    /// ending with a hold so no momentum remains. It starts just left of
    /// `anchor` (a field or control in the form, on the label side or in the
    /// row margin, never inside a text field), so it lands in the form even
    /// when the form is a sheet centered on the Duo's wide inner display. A
    /// fixed spot near the window's left edge fell outside such a sheet and
    /// scrolled nothing. Without an anchor it uses that left-edge spot.
    private func dragForm(from: CGFloat, to: CGFloat, besides anchor: XCUIElement, in app: XCUIApplication) {
        let window = app.frame
        var x = window.width * 0.12
        if anchor.exists {
            let frame = anchor.frame
            // At least 24 points in, clear of the screen-edge back gesture.
            if frame.minX.isFinite, frame.minX - 12 - window.minX >= 24 {
                x = frame.minX - 12 - window.minX
            }
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: x, dy: window.height * from))
            .press(forDuration: 0.05,
                   thenDragTo: origin.withOffset(CGVector(dx: x, dy: window.height * to)),
                   withVelocity: .slow,
                   thenHoldForDuration: 0.4)
    }
}

// MARK: - Shared by the UI test classes

extension XCUIElement {
    /// True once the element's frame reads the same twice, `quiet` apart: the
    /// screen around it has stopped laying out or scrolling, so a tap aimed
    /// at that frame lands on it. False if it never settles in `timeout`;
    /// the caller's own checks then decide.
    func waitUntilStill(quiet: TimeInterval = 0.75, timeout: TimeInterval = 10) -> Bool {
        guard waitForExistence(timeout: timeout) else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        var last = frame
        repeat {
            Thread.sleep(forTimeInterval: quiet)
            guard exists else { return false }
            let now = frame
            if now == last, !now.isEmpty { return true }
            last = now
        } while Date() < deadline
        return false
    }
}

extension XCUIApplication {
    /// What is on screen, on one line, for a failure message: the navigation
    /// bars, alerts, sheets and popovers, the selected tab, and the elements
    /// whose identifier starts with one of `watching`. CI's failure list
    /// shows only a message's first line, so the full `debugDescription`
    /// (many lines) never reaches it. Built only when an assertion fails.
    func screenSummary(watching identifiers: [String] = []) -> String {
        Self.summary(of: debugDescription, watching: identifiers)
    }

    /// `screenSummary` on the first line, then the full tree for the log.
    func screenReport(watching identifiers: [String] = []) -> String {
        let tree = debugDescription
        return Self.summary(of: tree, watching: identifiers) + "\n" + tree
    }

    private static func summary(of tree: String, watching identifiers: [String]) -> String {
        let chrome = ["NavigationBar,", "Alert,", "Sheet,", "Popover,", "Selected"]
        let watched = identifiers.map { "identifier: '\($0)" }
        // The bars and overlays go first: the line is cut at a fixed length,
        // and they say which screen this is.
        var first: [String] = []
        var rest: [String] = []
        for line in tree.split(separator: "\n") {
            let isChrome = chrome.contains { line.contains($0) }
            guard isChrome || watched.contains(where: { line.contains($0) }) else { continue }
            // Drop the element's address ("0x105f0a2c0, "); it says nothing.
            let short = line.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.hasPrefix("0x") }
                .joined(separator: ", ")
            if isChrome { first.append(short) } else { rest.append(short) }
        }
        let lines = first + rest
        let summary = lines.isEmpty ? "nothing recognized" : lines.joined(separator: " | ")
        return String(summary.prefix(1_800))
    }
}

/// Mirrors OpenFoodFactsProvider.attribution (UI tests cannot import the app module).
private enum OpenFoodFactsAttribution {
    static let text = "Nutrition facts from Open Food Facts, available under the Open Database License (ODbL)."
}
