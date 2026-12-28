import XCTest

/// Walks every main iPhone screen once and fails when a screen does not open,
/// the app stops running, or a screen shows an alert or an error. Runs on both
/// CI phones: the iPhone 18 Pro (compact width) and the iPhone Duo, whose
/// inner display is regular width (tabs at the top, back button outside the
/// navigation bar). Screens are only opened and left: nothing is saved,
/// reset, restored, deleted or sent, and no AI request is made.
@MainActor
final class ScreenWalkTests: XCTestCase {

    /// Fixtures that give the walked screens content: the bundled week
    /// (schedule editor, time anchors), a saved meal with nutrition targets
    /// (Nutrition day, Today's card) and a suggested lift (Train's card).
    private func launchSeededApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-seeded-schedule",
                               "--ui-testing-repeat-meals", "--ui-testing-suggested-lift"]
        app.launch()
        return app
    }

    /// The five tabs, Train's hub and its session screens, and every Dojo tile.
    func test_everyTabAndDojoScreenOpensWithoutErrors() {
        continueAfterFailure = false
        let app = launchSeededApp()

        // Today: the nutrition card is on Today whatever the day's plan is.
        XCTAssertTrue(waitForTab("Today", in: app, timeout: 15))
        let nutritionCard = app.descendants(matching: .any).matching(identifier: "today.nutritionCard").firstMatch
        for _ in 0..<4 where !nutritionCard.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(nutritionCard.exists, "Today shows. Screen now:\n\(app.debugDescription)")
        XCTAssertFalse(app.descendants(matching: .any)["healthkit.error"].exists, "Today shows no Health error")
        assertNoError(on: "Today", in: app)

        tapTab("Fast", in: app)
        expectScreen("Fast tab", app.navigationBars["Fasting"], in: app)
        tapTab("Water", in: app)
        expectScreen("Water tab", app.navigationBars["Hydration"], in: app)

        // Train: the hub, then each screen it opens, left without starting anything.
        tapTab("Train", in: app)
        let training = app.navigationBars["Training"]
        expectScreen("Train tab", training, in: app)
        open(app.buttons["InBody Progress Coach"], named: "Train > InBody Coach",
             until: app.navigationBars["InBody Coach"], in: app)
        goBack(to: training, in: app)
        // The suggestion's preview inserts nothing until Start, which is not tapped.
        // The marker is the preview's Start button, not an exercise name: the
        // app may replace the seeded suggestion with a locally planned one
        // (such as "Leg Day") after Today loads, and either preview is fine here.
        open(app.buttons["Review"], named: "Train > suggested workout",
             until: app.buttons["lift.startWorkout"], in: app)
        goBack(to: training, in: app)
        // Each tile's ready screen; a session row is inserted only by its Start button.
        for (tile, title) in [("New workout", "New workout"), ("Basketball", "Basketball"), ("Swim", "Swim")] {
            open(button(beginningWith: tile, in: app), named: "Train > \(tile)",
                 until: app.navigationBars[title], in: app)
            goBack(to: training, in: app)
        }
        // "Add activity" until an activity exists, then "Manage"; both open Activities.
        let activities = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
                                                          "Add activity", "Manage")).firstMatch
        open(activities, named: "Train > Activities", until: app.navigationBars["Activities"], in: app)
        goBack(to: training, in: app)

        // Dojo: every tile but Settings (walked in the next test), and back.
        tapTab("Dojo", in: app)
        let dojo = app.navigationBars["The Dojo"]
        expectScreen("Dojo tab", dojo, in: app)

        let learning = app.navigationBars["Learning"]
        open(app.buttons["dojo.tile.learning"], named: "Dojo > Learning", until: learning, in: app)
        open(button(beginningWith: "Japanese", in: app), named: "Learning > Japanese",
             until: app.navigationBars["Japanese"], in: app)
        goBack(to: learning, in: app)
        goBack(to: dojo, in: app)

        let inBody = app.navigationBars["InBody Coach"]
        open(app.buttons["dojo.tile.inbody coach"], named: "Dojo > InBody Coach", until: inBody, in: app)
        // The manual scan editor, closed with Cancel.
        let addScan = app.buttons["Add or import InBody scans"]
        XCTAssertTrue(waitUntilHittable(addScan), "InBody offers adding a scan")
        addScan.tap()
        open(app.buttons["Type values"], named: "InBody > Add scan", until: app.navigationBars["Add scan"],
             in: app, scroll: false)
        cancelSheet(titled: "Add scan", in: app)
        goBack(to: dojo, in: app)

        open(app.buttons["dojo.tile.nutrition"], named: "Dojo > Nutrition",
             until: app.buttons["nutrition.add.breakfast"], in: app)
        XCTAssertTrue(app.buttons["nutrition.targets"].waitForExistence(timeout: 5), "The day view shows targets")
        goBack(to: dojo, in: app)

        open(app.buttons["dojo.tile.journey"], named: "Dojo > Journey", until: app.navigationBars["Journey"], in: app)
        goBack(to: dojo, in: app)

        let labs = app.navigationBars["Labs"]
        open(app.buttons["dojo.tile.biomarkers"], named: "Dojo > Labs", until: labs, in: app)
        // The manual lab entry form, closed with Cancel.
        let addDraw = app.buttons["Add lab draw"]
        XCTAssertTrue(waitUntilHittable(addDraw), "Labs offers adding a draw")
        addDraw.tap()
        open(app.buttons["Enter values"], named: "Labs > Lab draw", until: app.navigationBars["Lab draw"],
             in: app, scroll: false)
        cancelSheet(titled: "Lab draw", in: app)
        XCTAssertTrue(labs.waitForExistence(timeout: 10), "Back on Labs")
        goBack(to: dojo, in: app)

        open(app.buttons["dojo.tile.achievements"], named: "Dojo > Achievements",
             until: app.navigationBars["Achievements"], in: app)
        goBack(to: dojo, in: app)
    }

    /// Dojo > Settings, each of its groups, and every row in them that opens
    /// a screen or a sheet. Reset, Restore's confirm, Remove API key, Refresh
    /// from HealthKit, Allow sharing and Share export are never tapped.
    func test_settingsScreensOpenWithoutErrors() {
        continueAfterFailure = false
        let app = launchSeededApp()
        tapTab("Dojo", in: app)
        expectScreen("Dojo tab", app.navigationBars["The Dojo"], in: app)
        let settings = app.navigationBars["Settings"]
        open(app.buttons["dojo.tile.settings"], named: "Dojo > Settings", until: settings, in: app)

        // Data and about. The export is built in memory only; its share
        // button is not tapped.
        let data = openGroup("data", titled: "Data and about", in: app)
        let prepare = app.buttons["Prepare export"]
        XCTAssertTrue(reveal(prepare, in: app), "Settings > Data and about offers an export")
        prepare.tap()
        XCTAssertTrue(button(beginningWith: "Share export", in: app).waitForExistence(timeout: 15),
                      "The export is ready to share. Screen now:\n\(app.debugDescription)")
        assertNoError(on: "Settings > Prepare export", in: app)
        // Restore opens on its file chooser; no file is picked, so nothing can be restored.
        open(app.buttons["settings.restoreData"], named: "Settings > Restore from export",
             until: app.navigationBars["Restore from export"], in: app)
        cancelSheet(titled: "Restore from export", in: app)
        // About, and the privacy policy bundled with the app.
        let about = app.navigationBars["About"]
        open(app.staticTexts["About"], named: "Settings > About", until: about, in: app)
        // A hosted policy (AppLinks.privacyPolicy set) is a web link that opens
        // Safari, outside the app, so only the bundled copy is walked.
        if !app.links["about.privacyPolicy"].exists {
            open(app.buttons["about.privacyPolicy"], named: "About > Privacy policy",
                 until: app.navigationBars["Privacy policy"], in: app)
            goBack(to: about, in: app)
        }
        goBack(to: data, in: app)
        goBack(to: settings, in: app)

        // Daily plan: the fasting plan sheet, then the Schedule rows. The AI
        // builder only generates on its Generate button.
        let plan = openGroup("plan", titled: "Daily plan", in: app)
        open(app.buttons["settings.fastingPlan"], named: "Settings > Fasting plan",
             until: app.navigationBars["Fasting plan"], in: app)
        cancelSheet(titled: "Fasting plan", in: app)
        for (row, title) in [("Generate with AI", "Build my schedule"),
                             ("Edit schedule", "Schedule"),
                             ("Start fresh from template", "Schedule templates"),
                             ("Time anchors", "Time anchors"),
                             ("Implementation intentions", "Implementation Intentions")] {
            open(app.staticTexts[row], named: "Settings > \(row)", until: app.navigationBars[title], in: app)
            goBack(to: plan, in: app)
        }
        goBack(to: settings, in: app)

        // Coach and AI: the persona questions, what is sent (closed with Not
        // now, never Allow), then the key sheet (closed with Cancel; Remove
        // API key is never tapped).
        let coach = openGroup("coach", titled: "Coach and AI", in: app)
        open(app.staticTexts["Coach learns about you"], named: "Settings > Coach learns about you",
             until: app.navigationBars["Persona"], in: app)
        goBack(to: coach, in: app)
        let consentTitle = "Share data with Anthropic?"
        open(app.buttons["What is sent"], named: "Settings > What is sent",
             until: app.navigationBars[consentTitle], in: app)
        let notNow = app.buttons["aiConsent.notNow"]
        // Up only: a downward swipe at the top of a sheet closes it.
        XCTAssertTrue(reveal(notNow, in: app, downToo: false), "The consent sheet offers Not now")
        notNow.tap()
        XCTAssertTrue(app.navigationBars[consentTitle].waitForNonExistence(timeout: 10), "Not now closes the sheet")
        let keyButton = app.buttons.matching(NSPredicate(format: "label IN %@", ["Set API key", "Update API key"])).firstMatch
        open(keyButton, named: "Settings > API key", until: app.navigationBars["API key"], in: app)
        cancelSheet(titled: "API key", in: app)
        goBack(to: settings, in: app)

        let look = openGroup("look", titled: "Look", in: app)
        open(app.staticTexts["Variant"], named: "Settings > Mascot variant",
             until: app.navigationBars["Mascot variant"], in: app)
        goBack(to: look, in: app)
        goBack(to: settings, in: app)

        // The two groups with no row of their own to open here (the wake
        // time row leads to Time anchors, walked above).
        for (name, title) in [("you", "You"), ("reminders", "Reminders and Lock Screen")] {
            openGroup(name, titled: title, in: app)
            goBack(to: settings, in: app)
        }
    }

    /// Settings > the group row `name`, which opens a screen titled `title`.
    /// Returns that screen's navigation bar, the marker to come back to.
    @discardableResult
    private func openGroup(_ name: String, titled title: String, in app: XCUIApplication,
                           file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let bar = app.navigationBars[title]
        let row = app.descendants(matching: .any).matching(identifier: "settings.group.\(name)").firstMatch
        open(row, named: "Settings > \(title)", until: bar, in: app, file: file, line: line)
        return bar
    }

    // MARK: - Screen checks

    /// Text the app shows when something went wrong: the error banner's label
    /// ("Error: ..."), "Couldn't ..." and "Could not ..." messages, and
    /// "... failed: <reason>" lines such as a failed export.
    private var errorText: NSPredicate {
        NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@ "
                        + "OR label BEGINSWITH %@ OR label CONTAINS %@ OR label CONTAINS %@",
                    "Error:", "Couldn't", "Couldn\u{2019}t", "Could not", " failed:", "could not be loaded")
    }

    /// The app is still running and shows no alert, error banner or error text.
    private func assertNoError(on screen: String, in app: XCUIApplication,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, "\(screen): the app is still running",
                       file: file, line: line)
        let alert = app.alerts.firstMatch
        XCTAssertFalse(alert.exists, "\(screen) shows an alert: \(alert.label)", file: file, line: line)
        XCTAssertFalse(app.buttons["Dismiss error"].exists, "\(screen) shows the error banner", file: file, line: line)
        let error = app.staticTexts.matching(errorText).firstMatch
        XCTAssertFalse(error.exists, "\(screen) shows an error: \(error.label)", file: file, line: line)
    }

    /// Waits for a screen's marker (its navigation bar or a stable element),
    /// then checks it for errors.
    private func expectScreen(_ screen: String, _ marker: XCUIElement, in app: XCUIApplication,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(marker.waitForExistence(timeout: 15),
                      "\(screen) opens. Screen now:\n\(app.debugDescription)", file: file, line: line)
        assertNoError(on: screen, in: app, file: file, line: line)
    }

    /// Scrolls `element` into view, taps it and checks the screen it opens.
    /// A tap that lands while a swipe is still gliding only stops the scroll,
    /// so it is repeated while nothing opened and the element can still take it.
    /// Pass `scroll: false` for a menu item, since a swipe closes the menu.
    private func open(_ element: XCUIElement, named screen: String, until marker: XCUIElement,
                      in app: XCUIApplication, scroll: Bool = true,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(scroll ? reveal(element, in: app) : waitUntilHittable(element),
                      "The way into \(screen) is on screen. Screen now:\n\(app.debugDescription)",
                      file: file, line: line)
        element.tap()
        // On a loaded runner a list can relayout as the tap lands (the Duo's
        // Settings list jumps after returning from a pushed screen), so the
        // tap is lost and the row scrolls away. While the way in is still on
        // this screen, scroll back to it and tap again.
        for _ in 0..<2 where !marker.waitForExistence(timeout: 8) && element.exists {
            guard scroll ? reveal(element, in: app) : canTap(element, in: app) else { break }
            element.tap()
        }
        expectScreen(screen, marker, in: app, file: file, line: line)
    }

    /// Closes a sheet with the Cancel button in its own bar.
    private func cancelSheet(titled title: String, in app: XCUIApplication,
                             file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.navigationBars[title]
        let inBar = bar.buttons["Cancel"]
        let cancel = inBar.exists ? inBar : app.buttons["Cancel"].firstMatch
        XCTAssertTrue(waitUntilHittable(cancel), "\(title) offers Cancel. Screen now:\n\(app.debugDescription)",
                      file: file, line: line)
        cancel.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 10), "Cancel closes \(title)", file: file, line: line)
    }

    /// Back to the screen marked by `parent`. A tap sent while a push is still
    /// settling can be lost on a loaded runner, so it is sent once more if
    /// the parent has not shown and Back can still take it.
    private func goBack(to parent: XCUIElement, in app: XCUIApplication,
                        file: StaticString = #filePath, line: UInt = #line) {
        let back = backButton(in: app)
        XCTAssertTrue(waitUntilHittable(back), "A back button is showing. Screen now:\n\(app.debugDescription)",
                      file: file, line: line)
        back.tap()
        if !parent.waitForExistence(timeout: 8), canTap(back, in: app) { back.tap() }
        XCTAssertTrue(parent.waitForExistence(timeout: 10), "Back returns. Screen now:\n\(app.debugDescription)",
                      file: file, line: line)
    }

    private func button(beginningWith prefix: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Swipes until `element` can take a tap: up first (lazy lists and forms
    /// create rows only near the viewport), then down for one above the
    /// current scroll position. In a sheet pass `downToo: false`.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, downToo: Bool = true) -> Bool {
        _ = element.waitForExistence(timeout: 2)
        for _ in 0..<10 where !canTap(element, in: app) { app.swipeUp() }
        if downToo {
            for _ in 0..<12 where !canTap(element, in: app) { app.swipeDown() }
        }
        return waitUntilHittable(element, timeout: 5)
    }

    // MARK: - Shared with PersonalOptimizationSmokeTests
    // Copies of that file's private helpers; keep the two in step.

    private let tabSymbols = ["Today": "sun.max.fill", "Fast": "timer", "Water": "drop.fill", "Train": "figure.run"]

    /// The navigation back button. In regular width (the Duo's inner display)
    /// the system draws it outside the NavigationBar element, so match it by
    /// the identifier UIKit gives it in either width.
    private func backButton(in app: XCUIApplication) -> XCUIElement {
        let inBar = app.navigationBars.buttons["BackButton"]
        return inBar.exists ? inBar : app.buttons["BackButton"].firstMatch
    }

    /// A tab of the root TabView in whichever layout the tab bar takes: a
    /// bottom bar in compact width, top buttons carrying the SF Symbol as
    /// identifier in regular width, or a floating bar whose buttons hold the
    /// symbol in a child image.
    private func tab(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let named = app.buttons.matching(NSPredicate(format: "label == %@", name))
        guard let symbol = tabSymbols[name] else { return named.firstMatch }
        let ownSymbol = named.matching(identifier: symbol).firstMatch
        return ownSymbol.exists ? ownSymbol : named.containing(.image, identifier: symbol).firstMatch
    }

    private func waitForTab(_ name: String, in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if tab(name, in: app).exists { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return false
    }

    private func tapTab(_ name: String, in app: XCUIApplication) {
        XCTAssertTrue(waitForTab(name, in: app, timeout: 20),
                      "The \(name) tab is showing. Screen now:\n\(app.debugDescription)")
        let button = tab(name, in: app)
        XCTAssertTrue(waitUntilHittable(button, timeout: 20),
                      "The \(name) tab can take a tap. Screen now:\n\(app.debugDescription)")
        button.tap()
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

    /// `isHittable` without the trap: asked only once the element has a real,
    /// on-screen frame, since a lazy row with no laid-out frame records
    /// "Failed to determine hittability" as a failure instead of returning false.
    private func canTap(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        guard !frame.isEmpty, frame.minX.isFinite, frame.minY.isFinite,
              app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
        return element.isHittable
    }
}
