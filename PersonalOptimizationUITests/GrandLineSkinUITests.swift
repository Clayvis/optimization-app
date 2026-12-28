import XCTest

/// The One Piece skin end to end: launched with the skin on, it shows on the
/// tabs, Today, the Ship hub and its own Grand Line screen; the Settings
/// switch turns it off and the standard tabs come back. Attaches screenshots
/// of each screen (CI uploads them as the grand-line-screenshots artifact).
/// Nothing is logged, saved or deleted.
@MainActor
final class GrandLineSkinUITests: XCTestCase {

    func test_skinShowsThroughoutAndTurnsOff() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-grand-line", "--ui-testing-mascot",
                               "--ui-testing-seeded-schedule"]
        app.launch()

        // Voyage (Today) with the Grand Line card.
        XCTAssertTrue(waitForTab("Voyage", symbol: "map.fill", in: app, timeout: 20),
                      "The skin renames Today. On screen: \(screen(app))")
        let card = app.descendants(matching: .any).matching(identifier: "grandLine.card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Today leads with the Grand Line card")
        snapshot("01-voyage-today", app)

        tapTab("Haki", symbol: "figure.martial.arts", in: app)
        XCTAssertTrue(app.navigationBars["Haki Training"].waitForExistence(timeout: 15), "Train is Haki Training")
        snapshot("02-haki-training", app)

        tapTab("Rations", symbol: "hourglass", in: app)
        XCTAssertTrue(app.navigationBars["Rations"].waitForExistence(timeout: 15), "Fasting is Rations")
        snapshot("03-rations", app)

        tapTab("Ship", symbol: "sailboat.fill", in: app)
        let ship = app.navigationBars["The Ship"]
        XCTAssertTrue(ship.waitForExistence(timeout: 15), "The Dojo is The Ship")
        snapshot("04-ship", app)

        // The Grand Line screen from the hub's card.
        let hubCard = app.descendants(matching: .any).matching(identifier: "grandLine.card").firstMatch
        _ = hubCard.waitForExistence(timeout: 5)
        for _ in 0..<4 where !hubCard.isHittableOnScreen(in: app) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(hubCard), "The Ship shows the Grand Line card")
        hubCard.tap()
        XCTAssertTrue(app.navigationBars["Grand Line"].waitForExistence(timeout: 15),
                      "The Grand Line screen opens. On screen: \(screen(app))")
        XCTAssertTrue(app.descendants(matching: .any)["grandLine.haki.armament"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["grandLine.today"].waitForExistence(timeout: 5))
        snapshot("05-grand-line-poster", app)

        // The in-memory fixture has no logged water. Use its remaining goal
        // and return through the same stack without modifying the fixture.
        let water = app.buttons["grandLine.open.hydration"]
        let hydration = app.descendants(matching: .any)["hydration.dayType"]
        for attempt in 1...3 {
            guard app.navigationBars["Grand Line"].exists else { break }
            XCTAssertTrue(revealGoal(water, in: app),
                          "Water is visible and still on Grand Line. On screen: \(screen(app))")
            water.tap()
            if hydration.waitForExistence(timeout: 8) { break }
            snapshot("05a-water-tap-\(attempt)-did-not-open", app)
        }
        XCTAssertTrue(hydration.waitForExistence(timeout: 15),
                      "Water opens from the Grand Line screen. On screen: \(screen(app))")
        snapshot("05b-water-from-grand-line", app)
        goBack(to: app.navigationBars["Grand Line"], in: app)

        // Browsing ahead changes only the port guide. The ship stays put.
        let next = app.buttons["grandLine.port.3"]
        XCTAssertTrue(reveal(next, in: app), "Shells Town is available to preview")
        snapshot("05c-port-guide", app)
        next.tap()
        let guide = app.descendants(matching: .any)["grandLine.portGuide"]
        let showingNext = NSPredicate(format: "label CONTAINS %@", "Shells Town")
        let preview = XCTNSPredicateExpectation(predicate: showingNext, object: guide)
        XCTAssertEqual(XCTWaiter.wait(for: [preview], timeout: 5), .completed)
        snapshot("05d-next-port", app)
        let center = app.buttons["grandLine.voyage.center"]
        XCTAssertTrue(reveal(center, in: app))
        center.tap()
        let home = NSPredicate(format: "label CONTAINS %@", "Dawn Island")
        let backAtShip = XCTNSPredicateExpectation(predicate: home, object: guide)
        XCTAssertEqual(XCTWaiter.wait(for: [backAtShip], timeout: 5), .completed)

        let crew = app.descendants(matching: .any)["grandLine.crew.swordsman"]
        for _ in 0..<6 where !crew.exists || !crew.isHittableOnScreen(in: app) { app.swipeUp() }
        XCTAssertTrue(crew.exists, "The crew shows")
        snapshot("06-grand-line-voyage-crew", app)
        goBack(to: ship, in: app)

        // Settings: the switch is there on this (unlocked) launch; turning it off restores the app.
        let settingsTile = app.buttons["dojo.tile.settings"]
        for _ in 0..<6 where !settingsTile.isHittableOnScreen(in: app) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(settingsTile), "The Captain's Quarters tile shows")
        settingsTile.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15), "Settings opens")
        // The switch is in the Look group. A tap that lands while the list
        // is still settling is lost, so it is sent again while the row can
        // take it and Look has not opened.
        let look = app.descendants(matching: .any).matching(identifier: "settings.group.look").firstMatch
        XCTAssertTrue(waitUntilHittable(look), "Settings lists Look. On screen: \(screen(app))")
        look.tap()
        let lookScreen = app.navigationBars["Look"]
        for _ in 0..<2 where !lookScreen.waitForExistence(timeout: 8) && look.isHittableOnScreen(in: app) {
            look.tap()
        }
        XCTAssertTrue(lookScreen.waitForExistence(timeout: 10),
                      "Settings > Look opens. On screen: \(screen(app))")
        let toggle = app.switches["settings.grandLine.toggle"]
        XCTAssertTrue(reveal(toggle, in: app),
                      "Settings > Look shows the One Piece skin switch. On screen: \(screen(app))")
        snapshot("07-settings-switch", app)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        // A tap that lands while the list is still gliding only stops the
        // scroll, and the skin stays on (the standard tabs never came back
        // on the iPhone 18 Pro in CI on 2026-12-27). While the switch is
        // still there and still reads on, tap it again; a switch that
        // already reads off is never tapped a second time.
        for attempt in 1...2 where !waitForTab("Today", symbol: "sun.max.fill", in: app, timeout: 8)
            && toggle.exists && (toggle.value as? String) == "1" {
            snapshot("07a-switch-tap-\(attempt)-did-not-land", app)
            _ = reveal(toggle, in: app)
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }

        XCTAssertTrue(waitForTab("Today", symbol: "sun.max.fill", in: app, timeout: 20),
                      "The standard Today tab is back. On screen: \(screen(app))")
        XCTAssertTrue(waitForTab("Dojo", symbol: nil, in: app, timeout: 5), "The standard Dojo tab is back")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == %@", "Voyage")).firstMatch.exists)
        snapshot("08-skin-off", app)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func test_bountiesShowGoalsAndLetYouPinAndEdit() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-grand-line", "--ui-testing-mascot", "--ui-testing-goals"]
        app.launch()
        XCTAssertTrue(waitForTab("Ship", symbol: "sailboat.fill", in: app, timeout: 20))
        tapTab("Ship", symbol: "sailboat.fill", in: app)
        let link = app.buttons["ship.bounties"]
        XCTAssertTrue(waitUntilHittable(link))
        link.tap()
        XCTAssertTrue(app.navigationBars["Bounties"].waitForExistence(timeout: 10))
        let edit = app.buttons["achievements.edit"]
        XCTAssertTrue(waitUntilHittable(edit))
        snapshot("09-goals", app)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Weekly goals"].waitForExistence(timeout: 8))
        let meals = app.switches["achievements.toggle.nutrition"]
        XCTAssertTrue(waitUntilHittable(meals))
        meals.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: meals)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        snapshot("10-week", app)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["achievements.week.nutrition"].waitForExistence(timeout: 8))

        let tabs = app.segmentedControls["achievements.tabs"]
        let all = tabs.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All'")).firstMatch
        XCTAssertTrue(waitUntilHittable(all))
        all.tap()
        let search = app.textFields["achievements.search"]
        XCTAssertTrue(waitUntilHittable(search))
        search.tap()
        search.typeText("Iron Grip")
        let pin = app.buttons["achievements.pin.lifts_35"]
        XCTAssertTrue(waitUntilHittable(pin))
        pin.tap()
        tabs.buttons["Goals"].tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 8))
        XCTAssertTrue(pin.label.contains("Unpin"))
        snapshot("11-pinned", app)
        tabs.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Earned'")).firstMatch.tap()
        XCTAssertTrue(waitUntilHittable(search))
        XCTAssertTrue(app.descendants(matching: .any)["achievements.new"].waitForExistence(timeout: 5))
        snapshot("12-earned", app)
        search.tap()
        search.typeText("Body and Mind")
        let earned = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Body and Mind' AND label CONTAINS 'workout'")).firstMatch
        XCTAssertTrue(earned.waitForExistence(timeout: 8))
    }

    func test_standardGoalsOpenWaterAndReturnToAchievements() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-goals"]
        app.launch()
        tapTab("Dojo", symbol: nil, in: app)
        let tile = app.buttons["dojo.tile.achievements"]
        XCTAssertTrue(reveal(tile, in: app))
        tile.tap()
        let board = app.navigationBars["Achievements"]
        XCTAssertTrue(board.waitForExistence(timeout: 10))
        let water = app.buttons["achievements.week.water"]
        XCTAssertTrue(waitUntilHittable(water))
        snapshot("13-standard-goals", app)
        water.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hydration.dayType"].waitForExistence(timeout: 12))
        goBack(to: board, in: app)
        XCTAssertTrue(water.waitForExistence(timeout: 8))
    }

    // MARK: - Helpers

    func testPartnerInvitationNeedsConfirmation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        tapTab("Dojo", symbol: nil, in: app)
        let door = app.buttons["partners.open"].firstMatch
        XCTAssertTrue(reveal(door, in: app))
        door.tap()
        let name = app.textFields["partners.nickname"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        snapshot("partner-welcome", app)
        name.tap()
        name.typeText("Pine\n")
        let create = app.buttons["partners.create"]
        XCTAssertTrue(waitUntilHittable(create))
        create.tap()
        XCTAssertTrue(app.textFields["partners.invitation"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["partners.confirm"].exists)
        XCTAssertFalse(app.buttons["partners.five"].exists)
    }

    func testPartnerDojo() { walkPartners(sea: false) }
    func testPartnerShip() { walkPartners(sea: true) }

    private func walkPartners(sea: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-mascot", "--ui-testing-partners"]
        if sea { app.launchArguments.append("--ui-testing-grand-line") }
        app.launch()
        tapTab(sea ? "Ship" : "Dojo", symbol: sea ? "sailboat.fill" : nil, in: app)
        let door = app.buttons["partners.open"].firstMatch
        XCTAssertTrue(reveal(door, in: app))
        door.tap()
        XCTAssertTrue(app.navigationBars["Training partners"].waitForExistence(timeout: 12))
        let expected = sea ? "Starlight galleon" : "Moonrise castle"
        XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 8), screen(app))
        snapshot(sea ? "partner-ship" : "partner-dojo", app)
        let control = app.segmentedControls.firstMatch
        XCTAssertTrue(control.buttons["Rivals"].waitForExistence(timeout: 5))
        control.buttons["Rivals"].tap()
        let recap = app.buttons["partners.currentRecap"]
        XCTAssertTrue(recap.waitForExistence(timeout: 6))
        recap.tap()
        XCTAssertTrue(app.navigationBars["Sunday recap"].waitForExistence(timeout: 6))
        snapshot("partner-recap", app)
        app.navigationBars["Sunday recap"].buttons["Done"].tap()
        XCTAssertTrue(control.buttons["Feed"].waitForExistence(timeout: 6))
        control.buttons["Feed"].tap()
        XCTAssertTrue(app.staticTexts["Training calendar"].waitForExistence(timeout: 6))
        snapshot("partner-feed", app)
        control.buttons["Awards"].tap()
        XCTAssertTrue(app.switches["Matching outfits"].waitForExistence(timeout: 6))
        snapshot("partner-awards", app)
        app.buttons["partners.sharing"].tap()
        XCTAssertTrue(app.navigationBars["Partner sharing"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.switches["partners.pause"].firstMatch.exists)
        XCTAssertTrue(app.buttons["partners.export"].exists)
    }

    private func snapshot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "grand-line-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A tab button by its label, preferring the one that carries its symbol
    /// (regular width draws the tabs as top buttons with the symbol as id).
    private func tab(_ name: String, symbol: String?, in app: XCUIApplication) -> XCUIElement {
        let named = app.buttons.matching(NSPredicate(format: "label == %@", name))
        guard let symbol else { return named.firstMatch }
        let own = named.matching(identifier: symbol).firstMatch
        if own.exists { return own }
        let withImage = named.containing(.image, identifier: symbol).firstMatch
        return withImage.exists ? withImage : named.firstMatch
    }

    private func waitForTab(_ name: String, symbol: String?, in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if tab(name, symbol: symbol, in: app).exists { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return false
    }

    private func tapTab(_ name: String, symbol: String?, in app: XCUIApplication) {
        XCTAssertTrue(waitForTab(name, symbol: symbol, in: app, timeout: 20),
                      "The \(name) tab is showing. On screen: \(screen(app))")
        let button = tab(name, symbol: symbol, in: app)
        XCTAssertTrue(waitUntilHittable(button, timeout: 20), "The \(name) tab can take a tap")
        button.tap()
    }

    private func goBack(to parent: XCUIElement, in app: XCUIApplication) {
        let inBar = app.navigationBars.buttons["BackButton"]
        let back = inBar.exists ? inBar : app.buttons["BackButton"].firstMatch
        XCTAssertTrue(waitUntilHittable(back), "A back button is showing. On screen: \(screen(app))")
        back.tap()
        if !parent.waitForExistence(timeout: 8), back.isHittableOnScreen(in: app) { back.tap() }
        XCTAssertTrue(parent.waitForExistence(timeout: 10), "Back returns. On screen: \(screen(app))")
    }

    /// Grand Line keeps its goal rows laid out offscreen. Use their frames
    /// to drag in short steps, clear of both bars, and hold to stop momentum.
    /// A missed tap can leave Water outside the window on the Duo.
    private func revealGoal(_ goal: XCUIElement, in app: XCUIApplication) -> Bool {
        let window = app.windows.firstMatch
        let frame = window.frame
        let target = frame.insetBy(dx: 0, dy: frame.height * 0.22)
        let upper = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
        let lower = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
        for _ in 0..<5 {
            guard goal.waitUntilStill(timeout: 5) else { return false }
            let row = goal.frame
            if target.contains(row) { return goal.isHittableOnScreen(in: app) }

            let (start, end) = row.midY > frame.midY ? (lower, upper) : (upper, lower)
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        return false
    }

    /// Swipes until `element` can take a tap: up first (a form creates rows
    /// only near the viewport), then back down, since one gliding swipe can
    /// carry a short section past the screen (seen on the iPhone Duo).
    ///
    /// Wait for the row to settle, then check that it is still on screen.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<2 {
            for _ in 0..<14 where !element.isHittableOnScreen(in: app) { app.swipeUp() }
            for _ in 0..<14 where !element.isHittableOnScreen(in: app) { app.swipeDown() }
            guard waitUntilHittable(element, timeout: 5) else { return false }
            _ = element.waitUntilStill(timeout: 5)
            if element.isHittableOnScreen(in: app) { return true }
        }
        return false
    }

    /// For a failure message: the screen on one line, then the full tree.
    /// CI's failure list shows only the first line of a message.
    private func screen(_ app: XCUIApplication) -> String {
        app.screenReport(watching: ["grandLine.open.", "hydration.dayType", "settings.group.look",
                                    "settings.grandLine.", "dojo.tile.settings"])
    }

    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        guard element.waitForExistence(timeout: timeout) else { return false }
        let app = XCUIApplication()
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.isHittableOnScreen(in: app) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return false
    }
}

private extension XCUIElement {
    /// `isHittable` asked only once the element has a real, on-screen frame,
    /// since a lazy row with no frame records a failure instead of false.
    func isHittableOnScreen(in app: XCUIApplication) -> Bool {
        guard exists else { return false }
        let frame = self.frame
        guard frame.width > 0, frame.height > 0, frame.minX.isFinite, frame.minY.isFinite else { return false }
        let screen = app.windows.firstMatch.frame
        guard screen.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
        return isHittable
    }
}
