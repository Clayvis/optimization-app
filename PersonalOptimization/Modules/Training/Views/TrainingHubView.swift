import SwiftUI
import SwiftData
import HealthKit

/// Training hub, dojo-styled. Card stack instead of a grouped list:
/// prescription on top, a resume banner when a session is live, a
/// week-at-a-glance hero, a tile grid to start sessions, and today's log.
struct TrainingHubView: View {
    /// True when pushed onto another tab's stack (Today's "Explore workouts"),
    /// which already owns the NavigationStack; a nested stack would add a
    /// second bar and trap pushes inside it.
    var embedded: Bool = false

    var body: some View {
        if embedded {
            hub
        } else {
            NavigationStack { hub }
        }
    }

    private var hub: some View {
        ScrollView {
            VStack(spacing: Theme.Space.l) {
                NavigationLink { InBodyProgressView() } label: {
                    Label("InBody Progress Coach", systemImage: "figure.strengthtraining.traditional")
                        .frame(maxWidth: .infinity).padding().dojoCardSurface()
                }
                // Regular width: today's plan beside the week; compact
                // width keeps the phone order.
                AdaptiveColumns(spacing: Theme.Space.l, columnSpacing: Theme.Space.l) {
                    PrescribedWorkoutCard()
                        .adaptiveColumn(.leading)
                    InProgressBanner()
                        .adaptiveColumn(.leading)
                    WeekAtAGlanceCard()
                        .adaptiveColumn(.trailing)
                }
                StartSessionGrid()
                TodaysSessionsCard()
            }
            .padding()
        }
        .readableWidth(AdaptiveLayoutMetrics.wideReadableWidth)
        .navigationTitle(SkinWord.screenTraining.text)
        .scrollContentBackground(.hidden)
        .background(DojoBackground())
    }
}

// MARK: - Resume banner

/// Active session the user can jump back into. Without this, leaving the
/// screen mid-session leaves orphaned rows (resumable from the inner views,
/// but invisible from the hub). Crimson accent: this is the screen's one
/// urgent affordance.
private struct InProgressBanner: View {
    @Environment(\.modelContext) private var modelContext
    // Only unfinished sessions are fetched (history is kept forever, so an
    // unfiltered query would load every session ever logged).
    @Query(filter: #Predicate<LiftSession> { $0.durationMinutes == 0 })
    private var activeLifts: [LiftSession]
    @Query(filter: #Predicate<BasketballSession> { $0.startTime == $0.endTime })
    private var activeBasketball: [BasketballSession]
    @Query(filter: #Predicate<SwimSession> { $0.durationMinutes == 0 })
    private var activeSwims: [SwimSession]
    @Query(filter: #Predicate<CustomActivitySession> { $0.durationMinutes == 0 })
    private var activeCustoms: [CustomActivitySession]
    @Query(sort: [SortDescriptor(\CustomActivityTemplate.createdAt, order: .forward)])
    private var templates: [CustomActivityTemplate]

    /// Unfinished custom sessions with the template to resume them in
    /// (matched by name, as the session stores it; archived ones included).
    private var resumableCustoms: [ResumableCustom] {
        activeCustoms.compactMap { session in
            let matches = templates.filter { $0.name == session.templateName }
            guard let template = matches.first(where: { !$0.archived }) ?? matches.first else { return nil }
            return ResumableCustom(session: session, template: template)
        }
    }

    private struct ResumableCustom: Identifiable {
        let session: CustomActivitySession
        let template: CustomActivityTemplate
        var id: PersistentIdentifier { session.persistentModelID }
    }

    private var hasAny: Bool {
        !activeLifts.isEmpty || !activeBasketball.isEmpty || !activeSwims.isEmpty || !resumableCustoms.isEmpty
    }

    /// "started 18:05", or with the day when the session began before today.
    private func started(_ date: Date) -> String {
        SessionElapsed.startedLabel(date, now: Date(), calendar: UserCalendar.current(modelContext: modelContext))
    }

    var body: some View {
        if hasAny {
            DojoCard(accent: Theme.kurenai, padding: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    if GrandLineSkin.isActive {
                        HStack {
                            SpriteAnimationView(slot: .captainTraining)
                                .frame(width: 52, height: 52)
                                .accessibilityHidden(true)
                            SectionEyebrow(title: "In progress")
                        }
                    } else {
                        SectionEyebrow(title: "In progress")
                    }
                    ForEach(activeLifts, id: \.persistentModelID) { session in
                        NavigationLink(destination: LiftSessionView(templateName: session.template, autoStart: true, resumeSession: session)) {
                            resumeRow(icon: "figure.strengthtraining.traditional",
                                      title: session.template,
                                      detail: detail(for: session))
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(activeBasketball, id: \.persistentModelID) { session in
                        NavigationLink(destination: BasketballSessionView()) {
                            resumeRow(icon: "basketball.fill",
                                      title: "Basketball",
                                      detail: started(session.startTime))
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(activeSwims, id: \.persistentModelID) { session in
                        NavigationLink(destination: SwimSessionView()) {
                            resumeRow(icon: "figure.pool.swim",
                                      title: "Swim",
                                      detail: started(session.date))
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(resumableCustoms) { item in
                        NavigationLink(destination: CustomActivitySessionView(template: item.template,
                                                                              resumeSession: item.session)) {
                            resumeRow(icon: item.template.systemImageName,
                                      title: item.session.templateName,
                                      detail: started(item.session.date))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func detail(for session: LiftSession) -> String {
        let exercises = session.exercises ?? []
        let sets = exercises.reduce(0) { $0 + ($1.sets ?? []).count }
        return "\(sets) set\(sets == 1 ? "" : "s") logged · \(started(session.date))"
    }

    @ViewBuilder
    private func resumeRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.kurenai)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundStyle(Theme.kurenai)
        }
        .padding(.vertical, Theme.Space.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Resume \(title), \(detail)")
    }
}

// MARK: - Week at a glance

/// Master metric for the tab: sessions completed this week, with a 7-day dot
/// strip and stat chips. Counts only finished sessions; no invented targets,
/// the dots just show which days actually had work. Below them, the training
/// load of the last 7 days against the user's usual, in plain words.
private struct WeekAtAGlanceCard: View {
    @Query private var profiles: [UserProfile]
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var modelContext
    @Query private var lifts: [LiftSession]
    @Query private var bball: [BasketballSession]
    @Query private var swims: [SwimSession]
    @Query private var customs: [CustomActivitySession]
    @Query private var effortRecords: [WorkoutEffortRecord]

    /// Bounds every query to rows the card can show, since history is kept
    /// forever. Sessions start at this week's start; effort records at the
    /// load window plus slack. The environment (and so the ModelContext) is
    /// not readable in `init`, so the bounds use UserCalendar's context-free
    /// twin with the same locale week start as the body; the exact cut-offs
    /// are taken in the body on `UserCalendar.current(modelContext:)`. The
    /// bounds only drop rows the body would have filtered out anyway.
    init() {
        let cal = UserCalendar.withLocaleWeekStart(UserCalendar.deviceCalendar())
        let now = Date()
        let weekStart = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)
        let effortSince = cal.date(byAdding: .day, value: -(TrainingLoad.chronicDays + 3),
                                   to: cal.startOfDay(for: now)) ?? now
        _lifts = Query(filter: #Predicate<LiftSession> { $0.date >= weekStart })
        _bball = Query(filter: #Predicate<BasketballSession> { $0.date >= weekStart })
        _swims = Query(filter: #Predicate<SwimSession> { $0.date >= weekStart })
        _customs = Query(filter: #Predicate<CustomActivitySession> { $0.date >= weekStart })
        _effortRecords = Query(filter: #Predicate<WorkoutEffortRecord> {
            $0.supersededAt == nil && $0.startDate >= effortSince
        })
    }

    /// "Load 1,240 in the last 7 days, higher than usual", nil without
    /// recent effort records. The comparison uses the window ending
    /// yesterday, as Today's recovery verdict does.
    private var loadLine: String? {
        let now = Date()
        let calendar = UserCalendar.current(modelContext: modelContext)
        let since = calendar.date(byAdding: .day, value: -(TrainingLoad.chronicDays + 1),
                                  to: calendar.startOfDay(for: now)) ?? now
        let recent = WorkoutEffortService.collapsingDuplicates(effortRecords.filter { $0.startDate >= since })
        let sessions = recent.map { TrainingLoad.SessionLoad(start: $0.startDate, load: $0.load) }
        // Tracking start needs the oldest live records, which the bounded
        // query no longer holds; the service reads just those (three
        // single-row fetches, same rule as historyStart(of:)).
        let historyStart = WorkoutEffortService.forUser(modelContext: modelContext).historyStart()
        let summary = TrainingLoad.summary(sessions: sessions, asOf: now, calendar: calendar,
                                           historyStart: historyStart)
        let readiness = TrainingLoad.summary(sessions: sessions, asOf: now, calendar: calendar,
                                             includeToday: false, historyStart: historyStart)
        return TrainingLoadPresentation.weekLine(summary, readiness: readiness)
    }

    var body: some View {
        // The app's day calendar, keeping the device week start this card has
        // always used (Sunday or Monday per locale and Settings).
        let cal = UserCalendar.withLocaleWeekStart(UserCalendar.current(modelContext: modelContext))
        let week = cal.dateInterval(of: .weekOfYear, for: Date())
            ?? DateInterval(start: cal.startOfDay(for: Date()), duration: 7 * 86_400)

        let weekLifts = lifts.filter { week.contains($0.date) && $0.durationMinutes > 0 }
        let weekBball = bball.filter { week.contains($0.date) && $0.endTime > $0.startTime }
        let weekSwims = swims.filter { week.contains($0.date) && $0.durationMinutes > 0 }
        let weekCustoms = customs.filter { week.contains($0.date) && $0.durationMinutes > 0 }

        let sessionCount = weekLifts.count + weekBball.count + weekSwims.count + weekCustoms.count
        let minutes = weekLifts.reduce(0) { $0 + $1.durationMinutes }
            + weekBball.reduce(0) { $0 + Int($1.endTime.timeIntervalSince($1.startTime) / 60) }
            + weekSwims.reduce(0) { $0 + $1.durationMinutes }
            + weekCustoms.reduce(0) { $0 + $1.durationMinutes }
        let volumeLbs = weekLifts.reduce(0.0) { $0 + $1.totalVolumeLbs }
        let meters = weekSwims.reduce(0.0) { $0 + $1.totalMeters }

        let allDates = weekLifts.map(\.date) + weekBball.map(\.date)
            + weekSwims.map(\.date) + weekCustoms.map(\.date)
        let trainedDays = Set(allDates.compactMap {
            cal.dateComponents([.day], from: week.start, to: cal.startOfDay(for: $0)).day
        })

        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if GrandLineSkin.isActive {
                HStack {
                    SpriteAnimationView(slot: .crew(.swordsman))
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    SectionEyebrow(title: "This week", tint: Theme.matcha)
                }
            } else {
                SectionEyebrow(title: "This week", tint: Theme.matcha)
            }

            HStack(alignment: .lastTextBaseline, spacing: Theme.Space.s) {
                Text("\(sessionCount)")
                    .font(Theme.numeral(44))
                    .foregroundStyle(Theme.textPrimary)
                Text("session\(sessionCount == 1 ? "" : "s")")
                    .font(.title3)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                if !GrandLineSkin.isActive && !typeSize.isAccessibilitySize {
                    if let profile = profiles.first, profile.mascotEnabled {
                        MascotView(state: sessionCount > 0 ? .proud : .training, variant: profile.dojoCompanion)
                            .frame(width: 84, height: 62)
                            .alignmentGuide(.lastTextBaseline) { $0[.bottom] }
                            .accessibilityHidden(true)
                    } else {
                        DojoItem.uniform.icon(60)
                    }
                }
            }

            WeekDayDots(trainedDays: trainedDays, weekStart: week.start, calendar: cal)

            if minutes > 0 {
                HStack(spacing: Theme.Space.s) {
                    StatChip(systemImage: "timer", text: "\(minutes) min")
                    if volumeLbs > 0 {
                        StatChip(systemImage: "dumbbell.fill",
                                 text: "\(Int(volumeLbs)) lbs",
                                 tint: Theme.kurenai)
                    }
                    if meters > 0 {
                        StatChip(systemImage: "figure.pool.swim",
                                 text: "\(Int(meters)) m",
                                 tint: Theme.ai)
                    }
                }
            }

            if let loadLine {
                Label(loadLine, systemImage: "gauge.with.dots.needle.67percent")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityIdentifier("train.weekLoad")
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }
}

/// Seven dots, Mon..Sun per the user's calendar, filled jade for days with at
/// least one completed session, crimson outline on today.
private struct WeekDayDots: View {
    let trainedDays: Set<Int>
    let weekStart: Date
    /// The card's calendar, so the dots and the week they index agree.
    let calendar: Calendar

    var body: some View {
        let cal = calendar
        let todayIndex = cal.dateComponents([.day], from: weekStart,
                                            to: cal.startOfDay(for: Date())).day ?? -1

        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { offset in
                let day = cal.date(byAdding: .day, value: offset, to: weekStart) ?? weekStart
                VStack(spacing: Theme.Space.xs) {
                    Circle()
                        .fill(trainedDays.contains(offset) ? Theme.matcha : Theme.inkSunken)
                        .overlay(
                            Circle().stroke(offset == todayIndex ? Theme.kurenai : Theme.hairline,
                                            lineWidth: offset == todayIndex ? 1.5 : 1)
                        )
                        .frame(width: 12, height: 12)
                    Text(day.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2)
                        .foregroundStyle(offset == todayIndex ? Theme.textPrimary : Theme.textTertiary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trained \(trainedDays.count) of 7 days this week")
    }
}

// MARK: - Start a session

/// Tile grid (two columns on a phone). Each discipline keeps its pigment: crimson for iron,
/// gold for court, indigo for water, jade for everything the user defines.
/// Tiles open the activity's prep screen (explicit Start Session inside),
/// never auto-start, and show the last completed workout's HealthKit recap.
private struct StartSessionGrid: View {
    @Query(sort: [SortDescriptor(\CustomActivityTemplate.createdAt, order: .forward)])
    private var templates: [CustomActivityTemplate]
    /// The 60 most recent finished lifts, the only ones the rotation reads.
    @Query private var finishedLifts: [LiftSession]

    init() {
        var recent = FetchDescriptor<LiftSession>(
            predicate: #Predicate<LiftSession> { $0.durationMinutes > 0 },
            sortBy: [SortDescriptor(\LiftSession.date, order: .reverse)]
        )
        recent.fetchLimit = 60
        _finishedLifts = Query(recent)
    }

    /// Among recent distinct workouts, the one whose muscle groups were
    /// trained longest ago. "Repeat" of any recent workout stays on New workout.
    private var nextLift: LiftSession? {
        LiftService.nextInRotation(finishedLifts)
    }

    /// Latest completed workout recap per tile, keyed by tile identity.
    @State private var recaps: [String: WorkoutRecap] = [:]

    private var visible: [CustomActivityTemplate] {
        templates.filter { !$0.archived }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionEyebrow(title: "Start a session")
            // Two tiles a row on the phone, three to five unfolded.
            AdaptiveTileGrid(spacing: Theme.Space.m) {
                // Workouts vary, so neither tile has a fixed plan: one builds a
                // workout as you go, the other offers the next routine in rotation.
                ActivityTile(icon: "figure.strengthtraining.traditional",
                             title: "New workout",
                             subtitle: "Add exercises as you go",
                             tint: Theme.kurenai,
                             recap: recaps["lift"]?.line) {
                    NewLiftWorkoutView()
                }
                if let nextLift {
                    ActivityTile(icon: "arrow.counterclockwise",
                                 title: nextLift.template,
                                 subtitle: "Last done \(nextLift.date.formatted(.relative(presentation: .named))): "
                                    + (nextLift.exercises ?? []).sorted { $0.orderIndex < $1.orderIndex }
                                    .prefix(3).map(\.name).joined(separator: ", "),
                                 tint: Theme.kurenai,
                                 recap: "Next in rotation") {
                        LiftSessionView(templateName: nextLift.template, repeatOf: nextLift)
                    }
                }
                ActivityTile(icon: "basketball.fill",
                             title: "Basketball",
                             subtitle: "Games and practice",
                             tint: Theme.kin,
                             recap: recaps["basketball"]?.line) {
                    BasketballSessionView()
                }
                ActivityTile(icon: "figure.pool.swim",
                             title: "Swim",
                             subtitle: "Pool laps or open water",
                             tint: Theme.ai,
                             recap: recaps["swim"]?.line) {
                    SwimSessionView()
                }
                ForEach(visible, id: \.persistentModelID) { template in
                    ActivityTile(icon: template.systemImageName,
                                 title: template.name,
                                 subtitle: "\(template.defaultDurationMinutes) min default",
                                 tint: Theme.matcha,
                                 recap: recaps["custom:\(template.name)"]?.line) {
                        CustomActivitySessionView(template: template)
                    }
                }
                ActivityTile(icon: "plus.app",
                             title: visible.isEmpty ? "Add activity" : "Manage",
                             subtitle: visible.isEmpty
                                ? "Run, HIIT, yoga, anything"
                                : "Edit your activities",
                             tint: Theme.textSecondary) {
                    CustomActivitiesSettingsView()
                }
            }
        }
        .task { await loadRecaps() }
    }

    /// One workouts fetch over the trailing 30 days, distributed to tiles by
    /// activity type. HealthKit is the source so watch-recorded and
    /// third-party workouts count too. Absence of data just hides the line.
    /// Plain loops throughout: closure-based matching tripped Swift 6 region
    /// analysis ("sending closure risks data races") under Release WMO.
    private func loadRecaps() async {
        let now = Date()
        let start = UserCalendar.deviceCalendar().date(byAdding: .day, value: -30, to: now) ?? now
        guard let workouts = try? await LiveHealthKitService.shared.fetchWorkouts(
            in: DateInterval(start: start, end: now)
        ) else { return } // MARK: try? justified - recap line is decorative; unauthorized/no-data hides it.

        var customTypes: [String: HKWorkoutActivityType] = [:]
        for template in visible {
            let type = WorkoutMetrics.hkActivityType(forTemplateNamed: template.name)
            if type != .other {
                customTypes["custom:\(template.name)"] = type
            }
        }

        // fetchWorkouts sorts newest-first; keep the first hit per tile key.
        var next: [String: WorkoutRecap] = [:]
        for workout in workouts {
            let type = workout.workoutActivityType
            var keys: [String] = []
            if type == .functionalStrengthTraining || type == .traditionalStrengthTraining {
                keys.append("lift")
            }
            if type == .basketball { keys.append("basketball") }
            if type == .swimming { keys.append("swim") }
            for (key, customType) in customTypes where customType == type {
                keys.append(key)
            }
            for key in keys where next[key] == nil {
                next[key] = WorkoutRecap.from(workout: workout)
            }
        }
        recaps = next
    }
}

/// One tappable tile: tinted icon plate, title, subtitle, and the last
/// session's HealthKit recap when one exists. Lacquer surface.
private struct ActivityTile<Destination: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    let tint: Color
    var recap: String?
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .fill(tint.opacity(0.14))
                    )
                Spacer(minLength: Theme.Space.xs)
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                if let recap {
                    Text(recap)
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .padding(Theme.Space.m)
            .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
            .dojoCardSurface()
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(DojoPressStyle())
        .accessibilityLabel(recap == nil ? "\(title). \(subtitle)" : "\(title). \(subtitle). Last session \(recap ?? "")")
    }
}

// MARK: - Today's log

private struct TodaysSessionsCard: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var lifts: [LiftSession]
    @Query private var bball: [BasketballSession]
    @Query private var swims: [SwimSession]
    @Query private var customs: [CustomActivitySession]
    @Query private var effortRecords: [WorkoutEffortRecord]

    /// Bounds the queries to recent rows (history is kept forever). "Today"
    /// is decided below on `UserCalendar.current(modelContext:)`; the context
    /// is not readable in `init`, so the bound uses UserCalendar's context-free
    /// twin and keeps two days of slack; the body's same-day filters are
    /// unchanged.
    init() {
        let cal = UserCalendar.deviceCalendar()
        let since = cal.date(byAdding: .day, value: -2, to: cal.startOfDay(for: Date())) ?? Date()
        _lifts = Query(filter: #Predicate<LiftSession> { $0.date >= since })
        _bball = Query(filter: #Predicate<BasketballSession> { $0.date >= since })
        _swims = Query(filter: #Predicate<SwimSession> { $0.date >= since })
        _customs = Query(filter: #Predicate<CustomActivitySession> { $0.date >= since })
        _effortRecords = Query(filter: #Predicate<WorkoutEffortRecord> {
            $0.supersededAt == nil && $0.startDate >= since
        })
    }

    private struct Row: Identifiable {
        let id: PersistentIdentifier
        let icon: String
        let tint: Color
        let title: String
        let detail: String
        let date: Date
        /// Effort and heart rate from the session's effort record, when one exists.
        var effortLine: String?
        var zoneSeconds: [Double] = []
    }

    private var rows: [Row] {
        let cal = UserCalendar.current(modelContext: modelContext)
        let today = cal.startOfDay(for: Date())
        let records = todaysRecords(calendar: cal, today: today)
        let keys = records.map { TrainingLoadPresentation.RecordKey(activity: $0.activity, start: $0.startDate,
                                                                    sessionRef: $0.sessionRef) }
        func withEffort(_ row: Row, sessionRef: String?, activity: WorkoutEffortActivity, start: Date) -> Row {
            guard let index = TrainingLoadPresentation.matchRecord(sessionRef: sessionRef, activity: activity,
                                                                    start: start, in: keys) else { return row }
            let record = records[index]
            var out = row
            out.effortLine = TrainingLoadPresentation.sessionEffortLine(effort: record.effortScore,
                                                                        basis: record.loadBasis,
                                                                        averageHR: record.avgHR,
                                                                        maxHR: record.maxHR)
            out.zoneSeconds = record.zoneSeconds
            return out
        }
        var out: [Row] = []

        for s in lifts where cal.isDate(s.date, inSameDayAs: today) && s.durationMinutes > 0 {
            out.append(withEffort(Row(id: s.persistentModelID,
                                      icon: "dumbbell.fill",
                                      tint: Theme.kurenai,
                                      title: s.template,
                                      detail: "\(Int(s.totalVolumeLbs)) lbs · \(s.durationMinutes) min",
                                      date: s.date),
                                  sessionRef: s.sessionID?.uuidString, activity: .lift, start: s.date))
        }
        for s in bball where cal.isDate(s.date, inSameDayAs: today) && s.endTime > s.startTime {
            let mins = Int(s.endTime.timeIntervalSince(s.startTime) / 60)
            // The Achilles score only when the check-in recorded one.
            let achilles = s.achillesPostScore.map { " · Achilles \($0)" } ?? ""
            out.append(withEffort(Row(id: s.persistentModelID,
                                      icon: "basketball.fill",
                                      tint: Theme.kin,
                                      title: "Basketball",
                                      detail: "\(mins) min\(achilles)",
                                      date: s.date),
                                  sessionRef: nil, activity: .basketball, start: s.startTime))
        }
        for s in swims where cal.isDate(s.date, inSameDayAs: today) && s.durationMinutes > 0 {
            out.append(withEffort(Row(id: s.persistentModelID,
                                      icon: "figure.pool.swim",
                                      tint: Theme.ai,
                                      title: "Swim",
                                      detail: "\(Int(s.totalMeters)) m · \(s.durationMinutes) min",
                                      date: s.date),
                                  sessionRef: nil, activity: .swim, start: s.date))
        }
        // Unfinished sessions are in the In progress banner, not today's log.
        for s in customs where cal.isDate(s.date, inSameDayAs: today) && s.durationMinutes > 0 {
            var detail = "\(s.durationMinutes) min"
            if let meters = s.distanceMeters, meters > 0 {
                detail = String(format: "%.1f km · ", meters / 1000) + detail
            }
            let row = Row(id: s.persistentModelID,
                          icon: "figure.run",
                          tint: Theme.matcha,
                          title: s.templateName,
                          detail: detail,
                          date: s.date)
            out.append(withEffort(row, sessionRef: nil, activity: .custom, start: s.date))
        }
        return out.sorted { $0.date > $1.date }
    }

    /// Today's live effort records, one per workout.
    private func todaysRecords(calendar: Calendar, today: Date) -> [WorkoutEffortRecord] {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let todays = effortRecords.filter { $0.startDate >= today && $0.startDate < tomorrow }
            .sorted { $0.startDate < $1.startDate }
        return WorkoutEffortService.collapsingDuplicates(todays)
    }

    var body: some View {
        // Built once per render; it was computed twice (isEmpty, ForEach).
        let rows = rows
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionEyebrow(title: "Today")
            if rows.isEmpty {
                Text("No sessions yet today.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(rows) { row in
                    HStack(spacing: Theme.Space.m) {
                        Image(systemName: row.icon)
                            .font(.title3)
                            .foregroundStyle(row.tint)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text(row.detail)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            if let effortLine = row.effortLine {
                                SessionEffortSummary(line: effortLine, zoneSeconds: row.zoneSeconds)
                            }
                        }
                        Spacer()
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.matcha)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }
}

#Preview {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])

    let context = container.mainContext
    let lift = LiftSession(date: Date(), template: "Lift A")
    lift.totalVolumeLbs = 12450
    lift.durationMinutes = 52
    context.insert(lift)
    let swim = SwimSession(date: UserCalendar.deviceCalendar().date(byAdding: .day, value: -2, to: Date()) ?? Date())
    swim.totalMeters = 1000
    swim.durationMinutes = 30
    context.insert(swim)
    context.insert(CustomActivityTemplate(name: "Rucking", systemImageName: "figure.hiking", defaultDurationMinutes: 45))

    return TrainingHubView().modelContainer(container)
}
