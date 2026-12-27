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
        XCTAssertTrue(reveal(water, in: app),
                      "The Grand Line screen lists Water as an open goal. On screen: \(screen(app))")
        water.tap()
        // The tap can be lost: one sent while the list still glides after a
        // swipe only stops the scroll (on the iPhone Duo the Water screen
        // never opened). While Water can still take a tap, record the screen
        // and tap again, once the row is still.
        let hydration = app.descendants(matching: .any)["hydration.dayType"]
        for attempt in 1...2 where !hydration.waitForExistence(timeout: 8) && water.isHittableOnScreen(in: app) {
            snapshot("05a-water-tap-\(attempt)-did-not-open", app)
            _ = water.waitUntilStill(timeout: 5)
            water.tap()
        }
        XCTAssertTrue(hydration.waitForExistence(timeout: 15),
                      "Water opens from the Grand Line screen. On screen: \(screen(app))")
        snapshot("05b-water-from-grand-line", app)
        goBack(to: app.navigationBars["Grand Line"], in: app)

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

    // MARK: - Helpers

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

    /// Swipes until `element` can take a tap: up first (a form creates rows
    /// only near the viewport), then back down, since one gliding swipe can
    /// carry a short section past the screen (seen on the iPhone Duo).
    ///
    /// Then waits for the element to hold still. The rows around it can
    /// still be moving when it first reads as hittable: a swipe glides on,
    /// and the Grand Line screen rebuilds its open goals whenever the day
    /// refreshes. A tap aimed at a frame read before that lands beside the
    /// element or on a neighbour. On the iPhone Duo in CI on 2026-12-27 the
    /// Water screen did not open; this is the likely cause, not a proven
    /// one. If the glide carried the element away, it is revealed once more.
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
