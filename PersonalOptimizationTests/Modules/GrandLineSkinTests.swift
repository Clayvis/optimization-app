import XCTest
import SwiftData
@testable import PersonalOptimization

/// The One Piece skin: its hidden switch, the wording map, the bounty and
/// Haki math, the sprite folder and the importer.
@MainActor
final class GrandLineSkinTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var tempRoot: URL!

    override func setUp() async throws {
        suiteName = "GrandLineSkinTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempRoot) // MARK: try? justified - temp cleanup only.
    }

    func test_openTracksLeadToLoggingDomains() {
        XCTAssertEqual(DailyGoalRoute.domain(for: "Water"), .hydration)
        XCTAssertEqual(DailyGoalRoute.domain(for: "Train"), .workout)
        XCTAssertEqual(DailyGoalRoute.domain(for: "Fast"), .fasting)
        XCTAssertEqual(DailyGoalRoute.domain(for: "Learn"), .learning)
        XCTAssertNil(DailyGoalRoute.domain(for: "Unknown"))
    }

    // MARK: - Switch

    func test_skin_startsLockedAndOff() {
        let skin = GrandLineSkin(defaults: defaults)
        XCTAssertFalse(skin.isUnlocked)
        XCTAssertFalse(skin.isEnabled)
        XCTAssertFalse(skin.isActive)
    }

    func test_skin_cannotTurnOnUntilUnlocked() {
        let skin = GrandLineSkin(defaults: defaults)
        skin.setEnabled(true)
        XCTAssertFalse(skin.isActive, "The switch does nothing on an install that never unlocked it")
        skin.setUnlocked(true)
        skin.setEnabled(true)
        XCTAssertTrue(skin.isActive)
    }

    func test_skin_persistsAndLockingTurnsItOff() {
        let skin = GrandLineSkin(defaults: defaults)
        skin.setUnlocked(true)
        skin.setEnabled(true)
        XCTAssertTrue(GrandLineSkin(defaults: defaults).isActive, "A new launch keeps the skin on")
        skin.setUnlocked(false)
        let relaunched = GrandLineSkin(defaults: defaults)
        XCTAssertFalse(relaunched.isUnlocked)
        XCTAssertFalse(relaunched.isEnabled, "Hiding the switch also turns the skin off")
    }

    func test_skin_testInstancesNeverChangeTheAppWideFlag() {
        let skin = GrandLineSkin(defaults: defaults)
        skin.setUnlocked(true)
        skin.setEnabled(true)
        XCTAssertFalse(GrandLineSkin.isActive, "Unit tests run with the standard look")
        XCTAssertFalse(GrandLineSkin.shared.isActive)
    }

    /// With the skin off nothing is published for the Home Screen widget or
    /// the Lock Screen status: a frame name left by an earlier session is
    /// cleared, so both draw the standard mascot and ring.
    func test_widgetBridge_clearsThePublishedFrameWhileTheSkinIsOff() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: AppGroupContainer.identifier))
        XCTAssertFalse(GrandLineSkin.isActive, "Unit tests run with the standard look")
        defaults.set("captain_idle.png", forKey: GrandLineWidgetBridge.fileNameKey)
        defaults.set("THE SHIP", forKey: GrandLineWidgetBridge.titleKey)
        defaults.set("Setting sail", forKey: GrandLineWidgetBridge.stateNameKey)
        // Whatever the assertions find, nothing stays behind for other tests.
        defer {
            for key in [GrandLineWidgetBridge.fileNameKey, GrandLineWidgetBridge.titleKey,
                        GrandLineWidgetBridge.stateNameKey] {
                defaults.removeObject(forKey: key)
            }
        }
        XCTAssertNil(GrandLineWidgetBridge.sync(state: .neutral))
        XCTAssertNil(defaults.string(forKey: GrandLineWidgetBridge.fileNameKey))
        XCTAssertNil(defaults.string(forKey: GrandLineWidgetBridge.titleKey))
        XCTAssertNil(defaults.string(forKey: GrandLineWidgetBridge.stateNameKey))
    }

    func test_skin_watchMirrorsThePhone() {
        let skin = GrandLineSkin(defaults: defaults)
        skin.applyFromPhone(nil)
        XCTAssertFalse(skin.isActive, "An older iPhone build that sends nothing changes nothing")
        skin.applyFromPhone(true)
        XCTAssertTrue(skin.isActive)
        skin.applyFromPhone(false)
        XCTAssertFalse(skin.isActive)
    }

    func test_snapshot_decodesWithoutTheSkinField() throws {
        // A snapshot from a build before the skin has no grandLineSkin key.
        let epoch = UUID()
        let snapshot = PhoneSnapshot(epoch: epoch, generation: 1, generatedAt: Date(timeIntervalSince1970: 0),
                                     ackedWatchSeq: [:], dayWindowStart: Date(timeIntervalSince1970: 0),
                                     hydrationWindowStart: Date(timeIntervalSince1970: 0), profile: nil,
                                     scheduleBlocks: [], customTemplates: [], streakCounters: [],
                                     learningStreaks: [], prescribedWorkouts: [], dailyLogs: [],
                                     hydrationEntries: [], workoutEvents: [], effortRecords: [], completions: [])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
        json.removeValue(forKey: "grandLineSkin")
        let data = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(PhoneSnapshot.self, from: data)
        XCTAssertNil(decoded.grandLineSkin)
        XCTAssertEqual(decoded.epoch, epoch)
    }

    // MARK: - Wording

    /// The standard column must equal the app's wording before the skin, so
    /// turning the skin off restores it word for word.
    func test_wording_standardMatchesTheOriginalApp() {
        let original: [SkinWord: String] = [
            .tabToday: "Today", .tabFast: "Fast", .tabWater: "Water", .tabTrain: "Train", .tabHub: "Dojo",
            .hubTitle: "The Dojo", .hubTagline: "Sharpen the whole system", .hubSectionTitle: "Practice halls",
            .tileLearning: "Learning", .tileLearningSubtitle: "Language, guitar, music",
            .tileBody: "InBody Coach", .tileBodySubtitle: "Muscle, hydration, training focus",
            .tileNutrition: "Nutrition", .tileNutritionSubtitle: "Meals, macros, targets",
            .tileJourney: "Journey", .tileJourneySubtitle: "Trends, streaks, progress",
            .tileBiomarkers: "Biomarkers", .tileBiomarkersSubtitle: "Labs and health signals",
            .tileAchievements: "Achievements", .tileAchievementsSubtitle: "Earned wins and milestones",
            .tileSettings: "Settings", .tileSettingsSubtitle: "Profile, body, devices",
            .todayProtocol: "Today's Protocol", .oneMoreToClose: "One more to close:",
            .protocolStreakCaption: "day protocol streak", .protectToday: "Protect today",
            .progressTitle: "TODAY'S PROGRESS", .progressMove: "Move", .progressHydration: "Hydration",
            .progressLearning: "Learning",
            .screenFasting: "Fasting", .screenHydration: "Hydration", .screenTraining: "Training",
            .screenLearning: "Learning", .screenJourney: "Journey", .screenAchievements: "Achievements",
            .screenLabs: "Labs", .screenBody: "InBody Coach",
            .companionDefaultReason: "One small win at a time. I'm here with you.",
            .companionTravelReason: "Away from your routine. Your progress stays with you.",
            .watchGoalsToday: "goals today"
        ]
        XCTAssertEqual(Set(original.keys), Set(SkinWord.allCases), "Every word has its original listed here")
        for word in SkinWord.allCases {
            XCTAssertEqual(word.standard, original[word], "\(word)")
            XCTAssertEqual(word.text, word.standard, "With the skin off, \(word) shows the standard text")
            XCTAssertFalse(word.pirate.isEmpty, "\(word) has One Piece wording")
        }
    }

    func test_captain_hasASlotAndNameForEveryState() {
        for state in CharacterState.allCases {
            XCTAssertTrue(SpriteSlot.captainSlots.contains(GrandLineCaptain.slot(for: state)), "\(state)")
            XCTAssertFalse(GrandLineCaptain.name(for: state).isEmpty)
            XCTAssertEqual(GrandLineCaptain.displayName(for: state), state.displayName,
                           "With the skin off the companion keeps its standard names")
        }
    }

    func test_theme_keepsDojoColorsWhileTheSkinIsOff() {
        XCTAssertEqual(Theme.skin(.red, .blue), .red, "Theme hands out the dojo color while the skin is off")
    }

    // MARK: - Bounty, Haki, voyage

    func test_progress_emptyHistoryStartsAtDawnIsland() {
        let progress = GrandLineProgress(inputs: GrandLineInputs())
        XCTAssertEqual(progress.bounty, 0)
        XCTAssertEqual(progress.currentIsland.name, "Dawn Island")
        XCTAssertEqual(progress.nextIsland?.name, "Shells Town")
        XCTAssertEqual(progress.rank, "Cabin Boy")
        XCTAssertNil(progress.devilFruit)
        for level in progress.allHaki {
            XCTAssertEqual(level.level, 1)
            XCTAssertEqual(level.progressToNext, 0)
        }
    }

    func test_portArtworkAndRemainingDaysFollowTheRoute() {
        for port in GrandLineProgress.islands {
            let progress = GrandLineProgress(inputs: GrandLineInputs(daysAtSea: port.daysNeeded))
            XCTAssertEqual(progress.currentIsland, port)
            XCTAssertTrue(port.scenery.rawValue.hasPrefix("port_"))
            XCTAssertEqual(port.scenery.kind, .picture)
        }
        XCTAssertEqual(GrandLineProgress(inputs: GrandLineInputs(daysAtSea: 2)).nextPortLabel, "1 day to Shells Town")
        XCTAssertEqual(GrandLineProgress(inputs: GrandLineInputs(daysAtSea: 26)).currentIsland.scenery, .winter)
        XCTAssertEqual(GrandLineProgress(inputs: GrandLineInputs(daysAtSea: 50)).currentIsland.scenery, .sky)
        XCTAssertEqual(GrandLineProgress(inputs: GrandLineInputs(daysAtSea: 400)).nextPortLabel, "Final island reached")
    }

    func test_crewAssignmentsMatchTheOpenGoalActions() {
        XCTAssertEqual(CrewRole.assigned(to: "Train"), .swordsman)
        XCTAssertEqual(CrewRole.assigned(to: "Learn"), .navigator)
        XCTAssertEqual(CrewRole.assigned(to: "Water"), .sniper)
        XCTAssertEqual(CrewRole.assigned(to: "Fast"), .helmsman)
        XCTAssertNil(CrewRole.assigned(to: "Unknown"))
    }

    func test_importPortGuideCropsOnlyValidFramesAndReloadsScenery() async throws {
        let source = tempRoot.appendingPathComponent("Source")
        let destination = tempRoot.appendingPathComponent("Installed")
        let assets = GrandLineAssets(roots: [destination], animates: false)
        XCTAssertNil(assets.image(.harbor))
        let bundled = GrandLineAssets(roots: [GrandLineAssets.bundledRoot].compactMap { $0 })
        let png = try Data(contentsOf: XCTUnwrap(bundled.frameURLs(for: .captainIdle).first))
        try touch("Media/visitor_0.png", in: source, bytes: Array(png))
        try touch("Media/PORT_HARBOR.PNG", in: source, bytes: Array(png))
        let record = #"{"0":{"name":"First mate","x":1,"y":2,"width":12,"height":14}}"#
        try touch("Media/visitors.json", in: source, bytes: Array(record.utf8))
        try touch("Media/unknown.json", in: source)
        let result = try GrandLineImporter.importFolder(source, into: destination)
        XCTAssertEqual(result.media, 3)
        assets.reload()
        XCTAssertNotNil(assets.image(.harbor))
        let guide = try XCTUnwrap(assets.fileURL("visitors.json", in: "Media"))
        let visitor = await PortVisitor.load(day: 0, guide: guide)
        XCTAssertEqual(visitor?.name, "First mate")
        XCTAssertEqual(visitor?.portrait.size, CGSize(width: 12, height: 14))
        let absent = await PortVisitor.load(day: 3, guide: guide)
        XCTAssertNil(absent)
        try Data(record.replacingOccurrences(of: "12", with: "99999").utf8).write(to: guide)
        let oversized = await PortVisitor.load(day: 0, guide: guide)
        XCTAssertNil(oversized)
        try Data("{}".utf8).write(to: guide)
        let empty = await PortVisitor.load(day: 0, guide: guide)
        XCTAssertNil(empty)
    }

    func test_progress_bountyAddsUpEverySource() {
        let inputs = GrandLineInputs(daysAtSea: 10, currentStreak: 3, longestStreak: 4, workoutsCompleted: 6,
                                     learningMinutes: 150, fastsCompleted: 2, achievementsEarned: 1)
        let progress = GrandLineProgress(inputs: inputs)
        // 10 days 10M + 6 workouts 15M + 2 learning hours 2M + 2 fasts 3M + 1 achievement 10M + streak 4 x 5M.
        XCTAssertEqual(progress.bounty, 60_000_000)
        XCTAssertEqual(progress.rank, "Pirate Captain")
        XCTAssertEqual(GrandLineProgress.formatBounty(60_000_000).first, "\u{0E3F}")
    }

    func test_progress_hakiLevelsFollowThresholds() {
        var inputs = GrandLineInputs(workoutsCompleted: 5)
        var armament = GrandLineProgress(inputs: inputs).haki(.armament)
        XCTAssertEqual(armament.level, 2)
        XCTAssertEqual(armament.toNext, 10)
        XCTAssertEqual(armament.progressToNext, 0, accuracy: 0.0001)

        inputs.workoutsCompleted = 10
        armament = GrandLineProgress(inputs: inputs).haki(.armament)
        XCTAssertEqual(armament.progressToNext, 0.5, accuracy: 0.0001)

        inputs.workoutsCompleted = 999
        armament = GrandLineProgress(inputs: inputs).haki(.armament)
        XCTAssertEqual(armament.level, 10)
        XCTAssertEqual(armament.toNext, 0)
        XCTAssertEqual(armament.tier, "Grandmaster")

        let conqueror = GrandLineProgress(inputs: GrandLineInputs(longestStreak: 150)).haki(.conqueror)
        XCTAssertEqual(conqueror.level, 10)
        XCTAssertEqual(conqueror.tier, "Emperor")
    }

    func test_progress_voyageAdvancesByDaysAtSea() {
        let islands = GrandLineProgress.islands
        XCTAssertEqual(islands.first?.daysNeeded, 0)
        for (a, b) in zip(islands, islands.dropFirst()) {
            XCTAssertLessThan(a.daysNeeded, b.daysNeeded, "\(b.name) comes after \(a.name)")
        }
        let progress = GrandLineProgress(inputs: GrandLineInputs(daysAtSea: 16))
        XCTAssertEqual(progress.currentIsland.name, "Reverse Mountain")
        XCTAssertEqual(progress.legProgress, 0.5, accuracy: 0.0001)
        let end = GrandLineProgress(inputs: GrandLineInputs(daysAtSea: 400))
        XCTAssertEqual(end.currentIsland.name, "Laugh Tale")
        XCTAssertNil(end.nextIsland)
        XCTAssertEqual(end.legProgress, 1)
    }

    func test_progress_devilFruitFollowsTheStrongestHaki() {
        let scholar = GrandLineProgress(inputs: GrandLineInputs(daysAtSea: 40, learningMinutes: 60 * 60,
                                                                achievementsEarned: 3))
        XCTAssertGreaterThanOrEqual(scholar.bounty, GrandLineProgress.devilFruitBounty)
        XCTAssertEqual(scholar.devilFruit?.name, "Chishiki Chishiki no Mi")
    }

    // MARK: - History reading

    func test_snapshot_readsDaysWorkoutsFastsAndLearning() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let day1 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)))
        let day2 = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: day1))
        let day3 = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: day1))

        let watered = DailyLog(date: day1, calendar: calendar)
        watered.waterOz = 40
        watered.japaneseMinutes = 90
        context.insert(watered)
        let fasted = DailyLog(date: day2, calendar: calendar)
        fasted.fastEnd = day2
        context.insert(fasted)
        context.insert(DailyLog(date: day3, calendar: calendar)) // nothing logged
        context.insert(WorkoutEvent(date: day3, completed: true, source: .lift))
        context.insert(WorkoutEvent(date: day3, completed: false, source: .lift))
        let streak = StreakCounter(domain: .protocolAdherence)
        streak.currentStreak = 2
        streak.longestStreak = 5
        context.insert(streak)
        try context.save()

        let inputs = GrandLineSnapshot.inputs(modelContext: context, calendar: calendar, asOf: day3)
        XCTAssertEqual(inputs.daysAtSea, 3, "Water day, fast day and the workout day")
        XCTAssertEqual(inputs.workoutsCompleted, 1)
        XCTAssertEqual(inputs.fastsCompleted, 1)
        XCTAssertEqual(inputs.learningMinutes, 90)
        XCTAssertEqual(inputs.longestStreak, 5)
        XCTAssertEqual(inputs.currentStreak, 2)
    }

    func test_waterCaptainReflectsPaceAndGoal() {
        XCTAssertEqual(GrandLineCaptain.waterSlot(intake: 0, goal: 80, expected: 0), .captainIdle)
        XCTAssertEqual(GrandLineCaptain.waterSlot(intake: 39, goal: 80, expected: 40), .captainThirsty)
        XCTAssertEqual(GrandLineCaptain.waterSlot(intake: 40, goal: 80, expected: 40), .captainIdle)
        XCTAssertEqual(GrandLineCaptain.waterSlot(intake: 80, goal: 80, expected: 70), .captainVictory)
        XCTAssertEqual(GrandLineCaptain.waterSlot(intake: 0, goal: 0, expected: 0), .captainIdle)
        XCTAssertEqual(GrandLineCaptain.slot(for: .fasting), .captainHungry)
    }

    func test_importedPhotoWinsAcrossFormats() throws {
        let owner = tempRoot.appendingPathComponent("Owner")
        let bundled = tempRoot.appendingPathComponent("Bundled")
        try touch("Media/banner.jpg", in: owner)
        try touch("Media/banner.png", in: bundled)
        let assets = GrandLineAssets(roots: [owner, bundled], animates: false)
        XCTAssertEqual(assets.mediaURL(.banner)?.lastPathComponent, "banner.jpg")
    }

    func test_badGroupsKeepExistingSpritesAndOtherGroupsInstall() throws {
        let source = tempRoot.appendingPathComponent("Pack")
        let root = tempRoot.appendingPathComponent("Imported")
        try touch("Sprites/captain_hungry.png", in: root, bytes: [5])
        for name in ["captain_hungry_01", "captain_hungry_03", "captain_idle", "captain_idle_01",
                     "a/captain_wave_01", "b/captain_wave_01", "captain_thirsty_02", "flag_wave_01"] {
            try touch("\(name).png", in: source)
        }
        let result = try GrandLineImporter.importFolder(source, into: root)
        XCTAssertEqual(result.sprites, 1)
        XCTAssertEqual(result.invalidSlots, ["captain_hungry", "captain_idle", "captain_thirsty", "captain_wave"])
        XCTAssertTrue(GrandLineSettingsSection.message(for: result).contains("captain_hungry"))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Sprites/captain_hungry.png")), Data([5]))
        XCTAssertEqual(try fileNames(in: root.appendingPathComponent("Sprites")), ["captain_hungry.png", "flag_wave_01.png"])
    }

    // MARK: - Sprite folder

    private func touch(_ relative: String, in root: URL, bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47]) throws {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
    }

    private func fileNames(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    func test_assets_playFramesInOrderAndStopAtTheFirstGap() throws {
        try touch("Sprites/captain_idle_01.png", in: tempRoot)
        try touch("Sprites/captain_idle_02.png", in: tempRoot)
        try touch("Sprites/captain_idle_04.png", in: tempRoot)
        let assets = GrandLineAssets(roots: [tempRoot], animates: false)
        XCTAssertEqual(assets.frameFileNames(for: .captainIdle), ["captain_idle_01.png", "captain_idle_02.png"])
        XCTAssertTrue(assets.frameFileNames(for: .captainRest).isEmpty)
    }

    func test_assets_acceptASingleStillAndPreferTheFirstRoot() throws {
        let imported = tempRoot.appendingPathComponent("imported")
        let bundled = tempRoot.appendingPathComponent("bundled")
        try touch("Sprites/devilfruit_glow.png", in: bundled)
        try touch("Media/intro.mov", in: bundled)
        try touch("Media/intro.mp4", in: imported)
        let assets = GrandLineAssets(roots: [imported, bundled], animates: false)
        XCTAssertEqual(assets.frameFileNames(for: .devilFruit), ["devilfruit_glow.png"])
        XCTAssertEqual(assets.mediaURL(.intro)?.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent,
                       "imported", "An imported clip wins over the bundled one")
        XCTAssertNil(assets.mediaURL(.victory))
    }

    func test_bundledFolder_hasAPlaceholderInEverySlot() {
        let assets = GrandLineAssets(roots: [GrandLineAssets.bundledRoot].compactMap { $0 }, animates: false)
        for slot in SpriteSlot.all {
            XCTAssertEqual(assets.frameFileNames(for: slot).count, slot.expectedFrames,
                           "\(slot.baseName) ships its placeholder frames in Debug builds")
        }
    }

    func test_importer_sortsSpritesAndMedia() throws {
        let source = tempRoot.appendingPathComponent("FromFiles")
        try touch("captain_idle_01.png", in: source)
        try touch("crew/crew_cook_idle_01.png", in: source)
        try touch("Media/my_clip.mp4", in: source)
        try touch("poster_photo.jpg", in: source)
        try touch("notes.txt", in: source)
        try touch("victory.gif", in: source)
        let root = tempRoot.appendingPathComponent("Imported")

        let summary = try GrandLineImporter.importFolder(source, into: root)
        XCTAssertEqual(summary, GrandLineImporter.Summary(sprites: 2, media: 2))
        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("Sprites/crew_cook_idle_01.png").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("Media/poster_photo.jpg").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("Media/my_clip.mp4").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("Sprites/notes.txt").path))

        try GrandLineImporter.removeImported(at: root)
        XCTAssertFalse(fm.fileExists(atPath: root.path))
    }

    func test_slot_readsItsNameFromAFileName() {
        XCTAssertEqual(SpriteSlot.slotBaseName(forFileName: "captain_idle_01.png"), "captain_idle")
        XCTAssertEqual(SpriteSlot.slotBaseName(forFileName: "crew_cook_idle_04.png"), "crew_cook_idle")
        XCTAssertEqual(SpriteSlot.slotBaseName(forFileName: "captain_idle.png"), "captain_idle")
        XCTAssertEqual(SpriteSlot.slotBaseName(forFileName: "Haki_Armament_02.PNG"), "haki_armament")
        for stranger in ["captain_idle_00.png", "captain_idle_1.png", "captain_idle_100.png", "foo_01.png",
                         "captain_idle_01.jpg", "preview_1_captain.png", "captain_idle_0a.png"] {
            XCTAssertNil(SpriteSlot.slotBaseName(forFileName: stranger), "\(stranger) fits no slot")
        }
    }

    func test_assets_neverMixImportedFramesWithPlaceholders() throws {
        let imported = tempRoot.appendingPathComponent("imported")
        let bundled = tempRoot.appendingPathComponent("bundled")
        for frame in 1...6 { try touch("Sprites/captain_training_0\(frame).png", in: bundled) }
        for frame in 1...4 { try touch("Sprites/captain_training_0\(frame).png", in: imported) }
        for frame in 1...4 { try touch("Sprites/captain_idle_0\(frame).png", in: bundled) }
        try touch("Sprites/captain_idle.png", in: imported)
        for frame in 1...4 { try touch("Sprites/captain_rest_0\(frame).png", in: bundled) }
        let assets = GrandLineAssets(roots: [imported, bundled], animates: false)

        let training = assets.frameURLs(for: .captainTraining)
        XCTAssertEqual(training.count, 4, "Four imported frames play alone, not followed by placeholders 05 and 06")
        XCTAssertTrue(training.allSatisfy { $0.path.contains("/imported/") })
        XCTAssertEqual(assets.frameFileNames(for: .captainIdle), ["captain_idle.png"],
                       "An imported still wins over numbered placeholders")
        XCTAssertEqual(assets.frameURLs(for: .captainRest).count, 4, "A slot that was not imported keeps its placeholders")
    }

    func test_assets_reloadTellsTheViewsToRedraw() {
        let assets = GrandLineAssets(roots: [tempRoot], animates: false)
        let before = assets.generation
        assets.reload()
        XCTAssertEqual(assets.generation, before + 1)
    }

    func test_importer_replacesASlotWhole() throws {
        let first = tempRoot.appendingPathComponent("first")
        let second = tempRoot.appendingPathComponent("second")
        let root = tempRoot.appendingPathComponent("Imported")
        for frame in 1...6 { try touch("Sprites/captain_wave_0\(frame).png", in: first, bytes: [1]) }
        try touch("Sprites/captain_idle_01.png", in: first, bytes: [1])
        for frame in 1...4 { try touch("Sprites/captain_wave_0\(frame).png", in: second, bytes: [2]) }

        _ = try GrandLineImporter.importFolder(first, into: root)
        let summary = try GrandLineImporter.importFolder(second, into: root)
        let assets = GrandLineAssets(roots: [root], animates: false)
        XCTAssertEqual(summary.sprites, 4)
        XCTAssertEqual(assets.frameFileNames(for: .captainWave).count, 4, "Frames 05 and 06 of the first import are gone")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Sprites/captain_wave_01.png")), Data([2]))
        XCTAssertEqual(assets.frameFileNames(for: .captainIdle).count, 1, "A slot the second folder lacks stays")

        let third = tempRoot.appendingPathComponent("third")
        try touch("captain_wave.png", in: third)
        _ = try GrandLineImporter.importFolder(third, into: root)
        XCTAssertEqual(try fileNames(in: root.appendingPathComponent("Sprites")), ["captain_idle_01.png", "captain_wave.png"],
                       "A still replaces the numbered frames")
    }

    func test_importer_storesLowerCaseNamesAndReportsStrangers() throws {
        let source = tempRoot.appendingPathComponent("Pack")
        let root = tempRoot.appendingPathComponent("Imported")
        try touch("Sprites/Captain_Idle_01.PNG", in: source)
        try touch("Sprites/CAPTAIN_IDLE_02.png", in: source)
        try touch("Media/Banner.PNG", in: source)
        try touch("preview_1_captain.png", in: source)
        try touch("pack.png", in: source)
        try touch("Sprites/._captain_rest_01.png", in: source)
        try touch(".hidden/captain_rest_01.png", in: source)
        try touch("mapping.csv", in: source)

        let summary = try GrandLineImporter.importFolder(source, into: root)
        XCTAssertEqual(summary, GrandLineImporter.Summary(sprites: 2, media: 1,
                                                          unrecognized: ["pack.png", "preview_1_captain.png"]))
        XCTAssertEqual(try fileNames(in: root.appendingPathComponent("Sprites")), ["captain_idle_01.png", "captain_idle_02.png"],
                       "The iPhone's disk tells upper from lower case, and the app looks names up in lower case")
        XCTAssertEqual(try fileNames(in: root.appendingPathComponent("Media")), ["banner.png"])
        XCTAssertEqual(GrandLineAssets(roots: [root], animates: false).frameFileNames(for: .captainIdle).count, 2)
        let message = GrandLineSettingsSection.message(for: summary)
        XCTAssertTrue(message.contains("pack.png, preview_1_captain.png"), message)
    }

    func test_importer_replacesAPictureInAnotherFormat() throws {
        let first = tempRoot.appendingPathComponent("first")
        let second = tempRoot.appendingPathComponent("second")
        let root = tempRoot.appendingPathComponent("Imported")
        try touch("Media/banner.png", in: first)
        try touch("Media/background.png", in: first)
        try touch("Media/banner.jpg", in: second)
        _ = try GrandLineImporter.importFolder(first, into: root)
        _ = try GrandLineImporter.importFolder(second, into: root)
        XCTAssertEqual(try fileNames(in: root.appendingPathComponent("Media")), ["background.png", "banner.jpg"])
        XCTAssertEqual(GrandLineAssets(roots: [root], animates: false).mediaURL(.banner)?.lastPathComponent, "banner.jpg")
    }

    func test_importer_keepsTheEarlierSlotWhenAFileCannotBeCopied() throws {
        let first = tempRoot.appendingPathComponent("first")
        let second = tempRoot.appendingPathComponent("second")
        let root = tempRoot.appendingPathComponent("Imported")
        for frame in 1...4 { try touch("captain_rest_0\(frame).png", in: first, bytes: [1]) }
        try touch("captain_rest_01.png", in: second, bytes: [2])
        // An iCloud stand-in whose real file never arrives.
        try touch(".captain_rest_02.png.icloud", in: second)
        try touch("captain_alert_01.png", in: second, bytes: [2])
        _ = try GrandLineImporter.importFolder(first, into: root)

        let summary = try GrandLineImporter.importFolder(second, into: root)
        XCTAssertEqual(summary.failed, ["captain_rest_02.png"])
        XCTAssertEqual(summary.sprites, 1, "Only the slot that copied whole is imported")
        XCTAssertEqual(GrandLineAssets(roots: [root], animates: false).frameFileNames(for: .captainRest).count, 4)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Sprites/captain_rest_01.png")), Data([1]),
                       "The earlier import of that slot stays")
        XCTAssertEqual(try fileNames(in: root).filter { $0.hasPrefix(".incoming") }, [], "The staging folder is removed")
    }

    func test_importer_throwsForAFolderItCannotOpen() throws {
        let root = tempRoot.appendingPathComponent("Imported")
        XCTAssertThrowsError(try GrandLineImporter.importFolder(tempRoot.appendingPathComponent("missing"), into: root))
        let empty = tempRoot.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertEqual(try GrandLineImporter.importFolder(empty, into: root), GrandLineImporter.Summary())
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path), "An empty import creates nothing")
    }
}
