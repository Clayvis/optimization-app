import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class PartnerTests: XCTestCase {
    private func pair(day: Int = 9450) throws -> (PartnerJournal, PartnerJournal) {
        var first = PartnerJournal(name: "A", day: day)
        var second = PartnerJournal(name: "B", day: day)
        first.peer = try first.candidate(second.invitation)
        second.peer = try second.candidate(first.invitation)
        first.mine.revision = 1
        second.mine.revision = 1
        return (first, second)
    }

    func testTwoPhoneExchangeIsDirectionalAndPrivateByDefault() throws {
        var (a, b) = try pair()
        XCTAssertEqual(try a.verification(XCTUnwrap(a.peer)), try b.verification(XCTUnwrap(b.peer)))
        XCTAssertEqual(try a.service.0, try b.service.0)
        XCTAssertNotEqual(try a.service.1, try b.service.1)
        XCTAssertThrowsError(try a.candidate(a.invitation))
        XCTAssertThrowsError(try a.candidate("dojo1.wrong"))
        a.mine.status = .training
        a.mine.progress = 87
        a.mine.schedule = [1, 2, 3]
        a.mine.weeks[9450] = PartnerWeek(target: 4, mask: 3, sessions: 2, minutes: 74, awards: 2)
        a.mine.posts = [PartnerPost(kind: .note, text: "A private thought")]
        let packet = try a.packet()
        XCTAssertNil(packet.range(of: Data("A private thought".utf8)))
        try b.receive(packet)
        let copy = try XCTUnwrap(b.other)
        XCTAssertEqual(copy.weeks[9450]?.score, 50)
        XCTAssertNil(copy.weeks[9450]?.minutes)
        XCTAssertNil(copy.weeks[9450]?.awards)
        XCTAssertNil(copy.status)
        XCTAssertNil(copy.progress)
        XCTAssertTrue(copy.schedule.isEmpty)
        XCTAssertEqual(copy.posts, a.mine.posts)
        XCTAssertThrowsError(try a.receive(packet))
        XCTAssertThrowsError(try b.receive(packet))
        a.mine.revision = 2
        a.settings.daily = true
        a.settings.status = true
        a.settings.minutes = true
        a.settings.schedule = true
        a.settings.awards = true
        let next = try a.packet()
        try b.receive(next)
        XCTAssertEqual(b.other, a.mine)
        XCTAssertThrowsError(try b.receive(packet))
        try a.receive(b.packet())
        XCTAssertEqual(a.other, b.mine)
        XCTAssertEqual(a.mine.status, .training)
        XCTAssertEqual(b.mine.name, "B")
    }

    func testUnknownSenderAndInvalidPacketLeaveHistoryUntouched() throws {
        var (a, b) = try pair()
        try b.receive(a.packet())
        let existing = b.other
        let stranger = try pair().0
        XCTAssertThrowsError(try b.receive(stranger.packet()))
        XCTAssertThrowsError(try b.receive(Data()))
        a.mine.revision += 1
        a.mine.weeks[9450] = PartnerWeek(target: 0)
        XCTAssertThrowsError(try a.packet())
        XCTAssertEqual(b.other, existing)
    }

    func testGoalsAreIndividualAndSymmetricAndAchievementsUnique() throws {
        var (a, b) = try pair()
        a.mine.weeks[9450] = PartnerWeek(target: 4, mask: 15, sessions: 4, closed: true)
        b.mine.weeks[9450] = PartnerWeek(target: 3, mask: 7, sessions: 6, closed: true)
        let view = PartnerSeason(mine: a.mine, theirs: b.mine, day: 9457)
        let inverse = PartnerSeason(mine: b.mine, theirs: a.mine, day: 9457)
        XCTAssertEqual(view.xp, 250)
        XCTAssertEqual(view.xp, inverse.xp)
        XCTAssertEqual(view.draws, 1)
        XCTAssertEqual(view.streak, 1)
        XCTAssertEqual(view.matches.first?.together, 3)
        XCTAssertEqual(view.matches.first?.boss, 100)
        XCTAssertEqual(view.medals.count, 73)
        XCTAssertEqual(Set(view.medals.map(\.id)).count, view.medals.count)
        XCTAssertEqual(view.medals.filter(\.earned).map(\.id), inverse.medals.filter(\.earned).map(\.id))
    }

    func testProtectedAndMissingWeeksCannotBecomeWinsOrBreakProtectedRun() throws {
        var (a, b) = try pair()
        let full = PartnerWeek(target: 3, mask: 7, sessions: 3, closed: true)
        a.mine.weeks = [9450: full, 9457: full, 9464: full, 9471: full]
        b.mine.weeks = [9450: full, 9457: PartnerWeek(target: 4, protected: true, closed: true), 9464: full]
        let season = PartnerSeason(mine: a.mine, theirs: b.mine, day: 9471)
        XCTAssertEqual(season.streak, 2)
        XCTAssertEqual(season.draws, 2)
        XCTAssertEqual(season.wins, 0)
        XCTAssertNil(season.current)
        XCTAssertEqual(season.matches[1].theirs.score, 0)
    }

    func testOnlyMutuallyAcceptedChallengeAffectsScoring() throws {
        var (a, b) = try pair()
        a.mine.weeks[9450] = PartnerWeek(target: 4, mask: 7, sessions: 3, closed: true)
        b.mine.weeks[9450] = PartnerWeek(target: 2, mask: 3, sessions: 2, closed: true)
        let offer = PartnerPost(kind: .challenge, text: "Dinner", mode: .consistency, week: 9450)
        a.mine.posts = [offer]
        XCTAssertEqual(PartnerSeason(mine: a.mine, theirs: b.mine, day: 9457).losses, 1)
        b.mine.posts = [PartnerPost(kind: .accept, replyTo: offer.id)]
        let view = PartnerSeason(mine: a.mine, theirs: b.mine, day: 9457)
        XCTAssertEqual(view.wins, 1)
        XCTAssertEqual(view.belt, 1)
        XCTAssertEqual(view.matches.first?.challenge?.text, "Dinner")
        XCTAssertEqual(PartnerSeason(mine: b.mine, theirs: a.mine, day: 9457).losses, 1)
    }

    func testClosedWeekNotOverwrittenByTargetChangeOrMissedRefresh() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        var (a, _) = try pair(day: 9451)
        let profile = UserProfile()
        profile.weeklyTrainingTargetSessions = 3
        context.insert(profile)
        for day in [9450, 9451, 9451, 9453, 9458] {
            context.insert(WorkoutEvent(date: PartnerCalendar.date(day), completed: true, source: .swim))
        }
        context.insert(WorkoutEvent(date: PartnerCalendar.date(9452), completed: false, source: .lift))
        context.insert(WorkoutEvent(date: PartnerCalendar.date(9454), completed: true, source: .manualSkip))
        try context.save()
        try a.update(context: context, now: PartnerCalendar.date(9452))
        XCTAssertEqual(a.mine.weeks[9450]?.days, 1)
        XCTAssertEqual(a.mine.weeks[9450]?.sessions, 2)
        profile.weeklyTrainingTargetSessions = 5
        try a.update(context: context, now: PartnerCalendar.date(9458))
        XCTAssertEqual(a.mine.weeks[9450]?.target, 3)
        XCTAssertEqual(a.mine.weeks[9450]?.days, 2)
        XCTAssertEqual(a.mine.weeks[9450]?.closed, true)
        XCTAssertEqual(a.mine.weeks[9457]?.target, 5)
        XCTAssertEqual(a.mine.weeks[9457]?.days, 1)
    }

    func testPauseStopsBothDirectionsAndSkipsTheGap() throws {
        var (a, b) = try pair()
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        a.mine.weeks[9450] = PartnerWeek(target: 3, mask: 1, sessions: 1)
        a.mine.today = 9450
        a.pause(true, day: 9451)
        XCTAssertThrowsError(try a.packet())
        XCTAssertThrowsError(try a.receive(b.packet()))
        XCTAssertTrue(a.mine.weeks[9450]?.protected == true)
        context.insert(WorkoutEvent(date: PartnerCalendar.date(9459), completed: true, source: .lift))
        a.pause(false, day: 9461)
        try a.update(context: context, now: PartnerCalendar.date(9461))
        XCTAssertEqual(a.mine.weeks[9457]?.days, 0)
        XCTAssertEqual(a.mine.weeks[9450]?.days, 1)
        try b.receive(a.packet())
        XCTAssertNil(b.other?.progress)
    }

    func testResumeKeepsCreditAndOmitsEveryPausedDay() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        var (a, _) = try pair()
        for day in [9450, 9451, 9452, 9453] {
            context.insert(WorkoutEvent(date: PartnerCalendar.date(day), completed: true, source: .lift))
        }
        try a.update(context: context, now: PartnerCalendar.date(9450))
        a.pause(true, day: 9450)
        a.pause(false, day: 9452)
        for _ in 0..<3 { try a.update(context: context, now: PartnerCalendar.date(9453)) }
        XCTAssertEqual(a.mine.weeks[9450]?.mask, 9)
        XCTAssertEqual(a.mine.weeks[9450]?.sessions, 2)
        XCTAssertEqual(a.mine.weeks[9450]?.protected, true)
    }

    func testMonthlyTrophySeasonAndComeback() throws {
        let cal = UserCalendar.deviceCalendar()
        let monday = PartnerCalendar.day(try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 1))))
        var (a, b) = try pair(day: monday)
        for i in 0...3 {
            a.mine.weeks[monday + 7 * i] = PartnerWeek(target: 4, mask: i == 0 ? 7 : 15, sessions: 4, closed: true)
            b.mine.weeks[monday + 7 * i] = PartnerWeek(target: 4, mask: i == 1 ? 15 : 7, sessions: 3, closed: true)
        }
        let view = PartnerSeason(mine: a.mine, theirs: b.mine, day: monday + 28)
        XCTAssertEqual(view.months[202606], 50)
        XCTAssertEqual(view.seasonalWins[PartnerSeason.quarter(monday)], 3)
        XCTAssertEqual(view.run, 2)
        XCTAssertTrue(view.medals.contains { $0.id == "Second Wind.1" && $0.earned })
        XCTAssertTrue(view.medals.contains { $0.id == "Festival Lights.1" && $0.earned })
    }

    func testNotificationQuietHoursAndDailyLimit() throws {
        var (a, b) = try pair()
        a.settings.alerts = true
        let calendar = UserCalendar.deviceCalendar()
        let early = PartnerCalendar.date(9450)
        let midday = try XCTUnwrap(calendar.date(byAdding: .hour, value: 12, to: early))
        b.mine.posts.append(PartnerPost(kind: .five))
        a.other = b.mine
        XCTAssertNil(PartnerStore.alert(&a, previous: nil, now: early))
        XCTAssertNotNil(PartnerStore.alert(&a, previous: nil, now: midday))
        XCTAssertNil(PartnerStore.alert(&a, previous: nil, now: midday))
        XCTAssertTrue(a.settings.quiet(22))
        XCTAssertFalse(a.settings.quiet(8))
    }

    func testLocalPersistenceTwoStoresOfflineAndWatchDeduplication() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) } // MARK: try? justified by temporary test cleanup.
        let url = directory.appendingPathComponent("first")
        let a = PartnerStore(file: url)
        let b = PartnerStore(file: directory.appendingPathComponent("second"))
        a.begin("River")
        b.begin("Sky")
        let first = try XCTUnwrap(a.journal)
        let second = try XCTUnwrap(b.journal)
        a.confirm(try first.candidate(second.invitation))
        b.confirm(try second.candidate(first.invitation))
        a.change { $0.settings.watch = true }
        let five = PartnerFive(id: UUID(), pair: first.localID.uuidString)
        let wire = try JSONEncoder().encode(five)
        a.receiveFive(wire)
        a.receiveFive(wire)
        XCTAssertEqual(a.journal?.mine.posts.count, 1)
        let restored = PartnerStore(file: url)
        b.importString(try restored.updateString())
        XCTAssertEqual(b.journal?.other?.name, "River")
        XCTAssertEqual(b.journal?.other?.posts.first?.kind, .five)
        XCTAssertEqual(try restored.journal?.invitation, try first.invitation)
        try restored.erase()
        XCTAssertNil(PartnerStore(file: url).journal)
        XCTAssertEqual(b.journal?.other?.posts.count, 1)
    }

    func testExchangeAgreementPlanAndPauseAfterReopening() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) } // MARK: try? justified by temporary test cleanup.
        let a = PartnerStore(file: directory.appendingPathComponent("a"))
        let b = PartnerStore(file: directory.appendingPathComponent("b"))
        a.begin("Pine")
        b.begin("Pine")
        let first = try XCTUnwrap(a.journal)
        let second = try XCTUnwrap(b.journal)
        a.confirm(try first.candidate(second.invitation))
        b.confirm(try second.candidate(first.invitation))
        let monday = PartnerCalendar.monday(PartnerCalendar.day())
        a.change { $0.mine.weeks[monday] = PartnerWeek(target: 2, mask: 1, sessions: 1) }
        b.change { $0.mine.weeks[monday] = PartnerWeek(target: 4, mask: 1, sessions: 1) }
        let proposal = PartnerPost(kind: .challenge, text: "Movie night", mode: .consistency, week: monday)
        a.post(proposal)
        b.importString(try a.updateString())
        b.post(PartnerPost(kind: .accept, replyTo: proposal.id))
        b.post(PartnerPost(kind: .decline, replyTo: proposal.id))
        XCTAssertEqual(b.journal?.mine.posts.count, 1)
        a.importString(try b.updateString())
        XCTAssertEqual(a.season?.current?.challenge?.text, "Movie night")
        XCTAssertEqual(a.season?.current?.difference, 0)
        XCTAssertEqual(a.season?.xp, b.season?.xp)
        a.change { $0.pause(true, day: PartnerCalendar.day()) }
        let paused = PartnerStore(file: directory.appendingPathComponent("a"))
        XCTAssertThrowsError(try paused.updateString())
        XCTAssertEqual(paused.journal?.paused, true)
        XCTAssertEqual(paused.season?.xp, 75)
        XCTAssertEqual(paused.journal?.mine.posts.first?.id, proposal.id)
    }

    func testLocalMondayAndCivilDayAcrossDST() throws {
        var cal = UserCalendar.deviceCalendar()
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let date = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 18)))
        let day = PartnerCalendar.day(date, in: cal)
        XCTAssertEqual(day - PartnerCalendar.monday(day), 6)
        XCTAssertEqual(PartnerCalendar.day(PartnerCalendar.date(day + 1, in: cal), in: cal), day + 1)
    }
}
