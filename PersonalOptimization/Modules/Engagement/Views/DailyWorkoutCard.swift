import SwiftUI
import SwiftData

/// The daily loop: see real progress, start today's workout, earn a win.
/// Today's plan (the coach's, or one built on the phone from history) leads
/// with its title, minutes, reasons and a one-tap Start; "Short on time"
/// keeps the quick timed activity. No account, API key, schedule, or manual
/// Health re-entry is required.
@MainActor
struct DailyWorkoutCard: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query private var profiles: [UserProfile]
    @Query(filter: #Predicate<WorkoutEvent> { $0.completed }) private var events: [WorkoutEvent]
    @Query(filter: #Predicate<CustomActivityTemplate> { !$0.archived }, sort: \CustomActivityTemplate.createdAt)
    private var templates: [CustomActivityTemplate]
    @Query private var logs: [DailyLog]
    @Query private var lifts: [LiftSession]
    @Query private var swims: [SwimSession]
    @Query private var basketball: [BasketballSession]
    @Query private var custom: [CustomActivitySession]
    /// Today's plans, newest first (the first is the one shown).
    @Query private var plans: [PrescribedWorkout]
    @AppStorage("dailyWorkout.goalMinutes") private var goalMinutes = 10
    @AppStorage("dailyWorkout.weeklyGoal") private var weeklyGoal = 3
    @AppStorage("dailyWorkout.activityName") private var activityName = "Walking"
    @State private var errorMessage: String?
    @State private var recovery: RecoveryRecommendation = .normal
    /// Why the gate chose today's verdict, shown beside "Train today".
    @State private var recoveryReason = ""
    /// False until today's verdict has been read, so the plan request does
    /// not start with the placeholder verdict and restart when the real one
    /// arrives.
    @State private var recoveryEvaluated = false
    /// The plan request in flight, for the progress row. A token per call, so
    /// a cancelled request that ends late never hides the row of the request
    /// that replaced it under the same task id.
    @State private var planRequest: UUID?
    let now: Date

    init(now: Date) {
        self.now = now
        // The environment is not readable in init, so the query window uses
        // UserCalendar's context-free twin (same calendar as `calendar` below).
        let cal = UserCalendar.deviceCalendar()
        let day = cal.startOfDay(for: now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: day) ?? now
        // Include yesterday's starts to clip overnight sessions at midnight.
        let yesterday = cal.date(byAdding: .day, value: -1, to: day) ?? day
        _logs = Query(filter: #Predicate<DailyLog> { $0.date >= day && $0.date < tomorrow && $0.supersededAt == nil })
        _lifts = Query(filter: #Predicate<LiftSession> { $0.date >= yesterday && $0.date < tomorrow && $0.durationMinutes > 0 })
        _swims = Query(filter: #Predicate<SwimSession> { $0.date >= yesterday && $0.date < tomorrow && $0.durationMinutes > 0 })
        _basketball = Query(filter: #Predicate<BasketballSession> { $0.date >= yesterday && $0.date < tomorrow })
        _custom = Query(filter: #Predicate<CustomActivitySession> { $0.date >= yesterday && $0.date < tomorrow && $0.durationMinutes > 0 })
        _plans = Query(filter: #Predicate<PrescribedWorkout> { $0.forDate >= day && $0.forDate < tomorrow },
                       sort: [SortDescriptor(\PrescribedWorkout.generatedAt, order: .reverse)])
    }

    private var calendar: Calendar { UserCalendar.current(modelContext: modelContext) }
    private var todayLog: DailyLog? { logs.first }
    private var resting: Bool { choseRest || sick }
    /// The user's own "I need a rest day" for today.
    private var choseRest: Bool { todayLog?.metadata(DailyLogStore.restDayKey, as: Bool.self) ?? false }
    private var sick: Bool { (profiles.first?.sickDayActiveUntil ?? .distantPast) >= now }
    private var recommendedRest: Bool { resting || recovery == .rest }
    private var selectedGoalMinutes: Int {
        max(1, profiles.first?.metadata("dailyWorkout.goalMinutes", as: Int.self) ?? goalMinutes)
    }
    /// 10/20/30/45/60, plus an older choice (5) until the user picks again.
    private var durationOptions: [Int] {
        let options = WorkoutPlanningContext.timeBudgetOptions
        return options.contains(selectedGoalMinutes) ? options : (options + [selectedGoalMinutes]).sorted()
    }
    /// Today's plan unless it was skipped or finished.
    private var todaysPlan: PrescribedWorkout? {
        plans.first.flatMap { $0.status == .skipped || $0.status == .completed ? nil : $0 }
    }
    /// Changes when the plan may need building or rebuilding: a new day, a
    /// new time budget or recovery verdict, or a rest day being set or cleared.
    private var planTaskID: String {
        let day = Int(calendar.startOfDay(for: now).timeIntervalSince1970)
        return "\(day)-\(selectedGoalMinutes)-\(recoveryEvaluated ? recovery.rawValue : "pending")-\(resting)"
    }
    private var selectedWeeklyGoal: Int {
        WeeklyWorkoutGoal.clamped(profiles.first?.metadata(WeeklyWorkoutGoal.key, as: Int.self) ?? weeklyGoal)
    }
    private var targetMinutes: Int { recovery == .downgrade ? min(5, selectedGoalMinutes) : selectedGoalMinutes }
    private var selectedTemplate: CustomActivityTemplate? {
        templates.first { $0.name == activityName } ?? templates.first { $0.name == "Walking" } ?? templates.first
    }

    private var progress: DailyWorkoutProgress {
        var intervals: [DateInterval] = []
        for session in lifts { intervals.append(interval(start: session.date, minutes: session.durationMinutes)) }
        for session in swims { intervals.append(interval(start: session.date, minutes: session.durationMinutes)) }
        for session in custom { intervals.append(interval(start: session.date, minutes: session.durationMinutes)) }
        for session in basketball where session.endTime > session.startTime {
            intervals.append(DateInterval(start: session.startTime, end: session.endTime))
        }
        return DailyWorkoutProgress(
            workoutDates: events.filter { DailyWorkoutProgress.earnsWorkoutCredit(source: $0.source) }.map(\.date),
            exerciseMinutes: todayLog?.appleExerciseMinutes ?? 0,
            sessionMinutes: DailyWorkoutProgress.sessionMinutes(intervals: intervals, asOf: now, calendar: calendar),
            goalMinutes: targetMinutes, weeklyGoal: selectedWeeklyGoal, asOf: now, calendar: calendar
        )
    }

    var body: some View {
        let snapshot = progress
        // A workout already done today wins over a rest verdict: the card
        // credits it instead of telling the user to rest.
        let showRest = recommendedRest && !snapshot.trainedToday
        let coach = DailyWorkoutCoach.make(progress: snapshot, resting: showRest,
                                           easing: recovery == .downgrade, calendar: calendar)
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if GrandLineSkin.isActive {
                HStack(alignment: .top, spacing: Theme.Space.m) {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        SectionEyebrow(title: "YOUR DAILY WIN", tint: Theme.matcha)
                        Text(coach.title)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if profiles.first?.mascotEnabled == true && !dynamicTypeSize.isAccessibilitySize {
                        DeckSprite(slot: .crew(showRest ? .doctor : .swordsman), size: 72)
                    }
                }
            } else {
                DojoBanner {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("YOUR DAILY WIN")
                            .font(.caption.bold()).tracking(1.4)
                            .foregroundStyle(Color(red: 1, green: 0.83, blue: 0.51))
                        Text(coach.title)
                            .font(.system(.title2, design: .serif, weight: .bold))
                        Text("Level \(snapshot.level) · \(snapshot.xpToNextLevel) XP to go")
                            .font(.caption.weight(.medium))
                    }
                } art: {
                    if let profile = profiles.first, profile.mascotEnabled {
                        AnimatedMascotView(state: showRest ? .recovering : snapshot.trainedToday ? .celebrating
                                            : CharacterStateService.shared.currentState,
                                           variant: profile.dojoCompanion, size: 98)
                    } else {
                        DojoItem.summit.icon(68)
                    }
                }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.card, topTrailingRadius: Theme.Radius.card))
                .padding(.horizontal, -Theme.Space.l)
                .padding(.top, -Theme.Space.l)
            }
            Text(coach.message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today.dailyCoach")

            if !recommendedRest && !snapshot.trainedToday {
                planHero
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.l) {
                    rings(snapshot).frame(width: 128, height: 128)
                    ringLegend(snapshot)
                }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    rings(snapshot).frame(width: 128, height: 128).frame(maxWidth: .infinity)
                    ringLegend(snapshot)
                }
            }

            if let errorMessage {
                ErrorBanner(message: errorMessage) { self.errorMessage = nil }
            }
            if !snapshot.trainedToday && !sick && snapshot.movementMinutes >= snapshot.goalMinutes {
                countMovement(snapshot)
            }
            if showRest {
                // Health may already show plenty of exercise on a day the gate
                // calls for rest; say so instead of "rest" alone.
                let movedEnough = !choseRest && !sick && snapshot.movementMinutes >= snapshot.goalMinutes
                Label(movedEnough
                      ? "You've moved \(snapshot.movementMinutes) min today. Go easy for the rest of the day."
                      : "Rest day. Your workout rings can wait.",
                      systemImage: "leaf.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.matcha)
                    .fixedSize(horizontal: false, vertical: true)
                if !sick {
                    // A rest the user chose, or one the gate chose from
                    // Health data (say why). Either way the user can train;
                    // a gate rest day then eases off.
                    if !choseRest && recovery == .rest && !recoveryReason.isEmpty {
                        Text(recoveryReason)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("today.restReason")
                    }
                    Button("Train today") { trainToday() }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("today.trainAnyway")
                }
            } else if snapshot.trainedToday {
                Label("Daily win earned · +50 XP", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.matcha)
                    .accessibilityIdentifier("today.workoutWin")
                NavigationLink("Explore workouts") { TrainingHubView(embedded: true) }
            } else {
                sessionActions
            }

            weeklyPath(snapshot)
            levelProgress(snapshot)

            DisclosureGroup("How your progress works") {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    Text("Exercise uses Apple Health exercise minutes or your saved session time, whichever is higher. Workout closes after a recorded session, from this app or a workout saved to Health. Exercise minutes alone don't count as a workout until you count them on this card. Week counts distinct workout days, Monday to Sunday.")
                    Text("Earn 50 XP per workout day and a new level every 250 XP. Rest and missed days never remove XP. Health workouts receive credit when they sync; you don't need to log them again.")
                    // The picker's own label hides in a menu, so the row names it.
                    HStack {
                        Text("Weekly goal")
                            .foregroundStyle(Theme.textPrimary)
                        Spacer(minLength: Theme.Space.s)
                        Picker("Weekly goal", selection: Binding(
                            get: { selectedWeeklyGoal }, set: { saveWeeklyGoal($0) }
                        )) {
                            ForEach(1...7, id: \.self) { Text(Self.daysText($0)).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("today.weeklyGoal")
                    }
                    Text("How many workout days a week you're aiming for. The Week ring fills when you reach it.")
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, Theme.Space.s)
            }
            .font(.caption)
            .accessibilityIdentifier("today.progressExplanation")
        }
        .padding(Theme.Space.l)
        // A List row's automatic button style can activate several controls
        // together. Each workout/rest action must handle only its own tap.
        .buttonStyle(.borderless)
        .dojoCardSurface()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: snapshot.movementProgress)
        .appHaptic(.success, sound: .complete, trigger: snapshot.trainedToday) { old, new in !old && new }
        .task {
            do { try CustomActivityService(modelContext: modelContext).seedDefaultsIfNeeded() }
            catch { errorMessage = "Couldn't load activities. \(error.localizedDescription)" }
        }
        .task(id: now) { evaluateRecovery() }
        // A choice made on another tab (Hydration) changes the gate's verdict.
        .onChange(of: DailyLogStore.dayChoice(todayLog)) { evaluateRecovery() }
        // The id is captured with the task. SwiftUI runs the tasks above
        // before the next render, so this one can start under an id that is
        // already stale (the "pending" placeholder on first appearance, or
        // yesterday's verdict at midnight). It then returns at once, and the
        // restart under the current id makes the only coach request.
        .task(id: planTaskID) { [id = planTaskID] in await ensurePlan(id: id, snapshot: snapshot) }
    }

    /// "1 day", "3 days".
    nonisolated static func daysText(_ count: Int) -> String {
        count == 1 ? "1 day" : "\(count) days"
    }

    // MARK: - Today's plan

    @ViewBuilder
    private var planHero: some View {
        if let plan = todaysPlan {
            let summary = WorkoutPlanSummary(workoutTypeRaw: plan.workoutTypeRaw, title: plan.creativeTitle,
                                             rationale: plan.rationale, template: plan.template,
                                             modelUsed: plan.modelUsed)
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionEyebrow(title: "Today's workout", tint: Theme.kurenai)
                Text(summary.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.planTitle")
                Text(summary.minutes.map { "\(summary.kindLabel) · about \($0) min" } ?? summary.kindLabel)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                if let note = summary.note {
                    Label(note, systemImage: "wifi.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.kin)
                }
                ForEach(summary.reasons, id: \.self) { reason in
                    Label(reason, systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                workoutPreview(plan: plan, summary: summary)
                if !summary.isRest {
                    NavigationLink {
                        SuggestedWorkoutDestination(prescription: plan, autoStart: true)
                    } label: {
                        Label(plan.sessionUUID == nil ? "Start workout" : "Resume workout", systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.actionFill)
                    .accessibilityIdentifier("today.startPlan")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("today.plan")
        } else if planRequest != nil {
            HStack(spacing: Theme.Space.s) {
                ProgressView().controlSize(.small)
                Text("Building today's plan").font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    /// What the workout is, above its Start button: each lift with its sets,
    /// reps and load, or the effort for other kinds.
    @ViewBuilder
    private func workoutPreview(plan: PrescribedWorkout, summary: WorkoutPlanSummary) -> some View {
        if summary.isLift {
            // MARK: try? justified - an unreadable plan shows no preview; the session view explains it.
            if let lift = try? SuggestedLiftPlan.read(plan) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    ForEach(Array(lift.exercises.enumerated()), id: \.offset) { _, exercise in
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                            Text(exercise.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: Theme.Space.s)
                            Text(exercise.previewText)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(Theme.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.textPrimary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("today.planExercises")
            }
        } else if let zone = WorkoutPlan.Template.read(plan.template).intensityZone {
            // The kind and minutes are on the line above; add the effort.
            Label(WorkoutPlanSummary.zoneText(zone), systemImage: "heart.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .accessibilityIdentifier("today.planDetails")
        }
    }

    /// Builds today's plan, or rebuilds one nobody started when the time
    /// budget or recovery changed (CoachService decides). Not on rest days or
    /// once today's workout is done, and not for a task whose `id` no longer
    /// matches the current state (SwiftUI restarts it under the new id).
    private func ensurePlan(id: String, snapshot: DailyWorkoutProgress) async {
        guard id == planTaskID, recoveryEvaluated, !resting, !snapshot.trainedToday else { return }
        let request = UUID()
        planRequest = request
        defer { if planRequest == request { planRequest = nil } }
        do {
            _ = try await CoachService(modelContext: modelContext, timezone: calendar.timeZone).prescribeTodaysWorkout()
        } catch is CancellationError {
            // A newer request replaced this one (or Today went away); it runs on its own.
        } catch CoachServiceError.workoutAlreadyStarted {
            // Today's plan is already under way; the card offers Resume.
        } catch {
            errorMessage = "Couldn't build today's plan. \(error.localizedDescription)"
        }
    }

    private var sessionActions: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("How much time do you have today?").font(.subheadline.weight(.semibold))
            Picker("Time for today", selection: Binding(
                get: { selectedGoalMinutes }, set: { saveGoalPreference("dailyWorkout.goalMinutes", value: $0) }
            )) {
                ForEach(durationOptions, id: \.self) { Text("\($0) min").tag($0) }
            }
            .modifier(AdaptiveSegmentedPickerStyle())
            .accessibilityIdentifier("today.workoutDuration")
            if let plan = todaysPlan, plan.workoutType != .rest {
                Text("Short on time?").font(.subheadline.weight(.semibold))
            }
            if let template = selectedTemplate {
                Menu {
                    ForEach(templates) { option in
                        Button(option.name, systemImage: option.systemImageName) { activityName = option.name }
                    }
                } label: {
                    Label("Activity: \(template.name)", systemImage: "chevron.up.chevron.down")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                }
                NavigationLink {
                    CustomActivitySessionView(template: template, suggestedDurationMinutes: targetMinutes, startsImmediately: true)
                } label: {
                    Label("Start \(targetMinutes)-min \(template.name.lowercased())", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.skin(Theme.actionFill, Theme.matcha))
                .accessibilityIdentifier("today.startWorkout")
            } else {
                NavigationLink("Choose a workout") { TrainingHubView(embedded: true) }
            }
            Button("I need a rest day") { saveRestDay() }
                .font(.subheadline)
                .frame(minHeight: 44)
                .accessibilityIdentifier("today.restDay")
        }
    }

    private func rings(_ snapshot: DailyWorkoutProgress) -> some View {
        ZStack {
            ring(progress: snapshot.movementProgress, tint: Theme.movement, inset: 0)
            ring(progress: snapshot.trainedToday ? 1 : 0, tint: Theme.matcha, inset: 14)
            ring(progress: snapshot.weeklyProgress, tint: Theme.ai, inset: 28)
            VStack(spacing: 0) {
                let rest = recommendedRest && !snapshot.trainedToday
                Image(systemName: rest ? "leaf.fill" : "bolt.fill")
                    .foregroundStyle(rest ? Theme.matcha : Theme.kin)
                Text(rest ? "REST" : "TODAY").font(.system(size: 8, weight: .bold))
            }
        }
        .accessibilityHidden(true)
    }

    private func ring(progress: Double, tint: Color, inset: CGFloat) -> some View {
        ZStack {
            Circle().stroke(tint.opacity(0.16), lineWidth: 10)
            Circle().trim(from: 0, to: progress)
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(inset + 5)
    }

    private func ringLegend(_ snapshot: DailyWorkoutProgress) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            legend("Exercise", value: "\(snapshot.movementMinutes)/\(snapshot.goalMinutes) min", tint: Theme.movement)
            if let kcal = todayLog?.activeEnergyBurnedKcal {
                legend("Move", value: "\(Int(kcal.rounded())) kcal", tint: Theme.kin)
            } else {
                Text("Move: awaiting Apple Health").font(.caption).foregroundStyle(.secondary)
            }
            if let synced = todayLog?.metadata("activitySyncedAt", as: Date.self) ?? todayLog?.healthKitSyncedAt {
                Text("Health updated \(synced, style: .relative) ago")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            legend("Workout", value: snapshot.trainedToday ? "Done today" : "None recorded yet", tint: Theme.matcha)
            legend("Week", value: "\(snapshot.daysThisWeek) of \(Self.daysText(snapshot.weeklyGoal))", tint: Theme.ai)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func legend(_ name: String, value: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Circle().fill(tint).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(name).font(.subheadline.weight(.semibold))
            Text(value).font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func weeklyPath(_ snapshot: DailyWorkoutProgress) -> some View {
        HStack(spacing: 0) {
            ForEach(snapshot.weekDays, id: \.self) { day in
                let done = snapshot.workoutDays.contains(day)
                let current = day == snapshot.today
                VStack(spacing: 6) {
                    Text(day.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2.weight(.semibold))
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(done ? Theme.matcha : (current ? Theme.kin : Theme.textTertiary))
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))), \(done ? "workout complete" : current ? "today" : "no workout recorded")")
            }
        }
    }

    private func levelProgress(_ snapshot: DailyWorkoutProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Level \(snapshot.level)", systemImage: "sparkles").foregroundStyle(Theme.kin)
                Spacer()
                Text("\(snapshot.totalXP) XP").monospacedDigit()
            }
            .font(.caption.weight(.bold))
            ProgressView(value: Double(snapshot.xpInLevel), total: Double(DailyWorkoutProgress.xpPerLevel))
                .tint(Theme.kin)
                .accessibilityLabel("Level \(snapshot.level), \(snapshot.xpToNextLevel) XP to next level")
            Text("\(snapshot.xpToNextLevel) XP to your next level · your progress stays yours")
                .font(.caption2).foregroundStyle(Theme.textSecondary)
        }
    }

    private func interval(start: Date, minutes: Int) -> DateInterval {
        DateInterval(start: start, duration: TimeInterval(max(0, minutes)) * 60)
    }

    /// Reads today's recovery verdict. Runs on appear, at midnight, and
    /// after "Train today" (which changes the verdict).
    private func evaluateRecovery() {
        if let profile = profiles.first {
            let detail = RecoveryGate.withTrainingLoad(modelContext: modelContext, timezone: calendar.timeZone,
                                                       asOf: now)
                .evaluateDetailed(profile: profile, asOf: now)
            recovery = detail.hasData ? detail.recommendation : .normal
            recoveryReason = detail.hasData ? detail.reason : ""
        }
        recoveryEvaluated = true
    }

    /// "Train today" on a rest day, the user's or the gate's. A gate rest
    /// day then eases off instead, so today's plan is rebuilt as a lighter
    /// workout, and that is counted as a recovery override so repeats can be
    /// pointed out.
    private func trainToday() {
        let overridesGate = recovery == .rest
        let log = DailyLogStore.forUser(modelContext: modelContext).upsert(for: now)
        let previous = log.metadataBlob
        DailyLogStore.setDayChoice(.train, on: log)
        do {
            try modelContext.save()
        } catch {
            log.metadataBlob = previous
            errorMessage = "Couldn't save your plan. Please try again."
            return
        }
        errorMessage = nil
        if overridesGate, let profile = profiles.first {
            RecoveryGate(modelContext: modelContext, timezone: calendar.timeZone).recordOverride(profile: profile, at: now)
        }
        evaluateRecovery()
        NotificationCenter.default.post(name: .userStateChanged, object: nil)
    }

    /// A watch can log plenty of exercise minutes with no workout saved, for
    /// example when its workout detection goes unanswered. Those minutes fill
    /// only the Exercise ring, so this offers to count the day as a workout.
    private func countMovement(_ snapshot: DailyWorkoutProgress) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Button("Count today's \(snapshot.movementMinutes) min as a workout", systemImage: "figure.run") {
                countMovementAsWorkout()
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .accessibilityIdentifier("today.countMovement")
            Text("Your watch logged exercise but no workout. This adds today to your week.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Credits today as a workout day from Health exercise minutes. Nothing
    /// goes to Health, which already holds those minutes.
    private func countMovementAsWorkout() {
        guard !progress.trainedToday else { return }
        let day = calendar.startOfDay(for: now)
        do {
            try modelContext.transaction {
                modelContext.insert(WorkoutEvent(date: day, completed: true, source: .custom))
                modelContext.insert(CompletionHistory(domain: .workout, timestamp: now))
            }
        } catch {
            modelContext.rollback()
            errorMessage = "Couldn't count your workout. Please try again."
            return
        }
        errorMessage = nil
        NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
        NotificationCenter.default.post(name: .userStateChanged, object: nil)
    }

    /// "I need a rest day": rests today and takes back an earlier "Train today".
    private func saveRestDay() {
        let log = DailyLogStore.forUser(modelContext: modelContext).upsert(for: now)
        let previous = log.metadataBlob
        DailyLogStore.setDayChoice(.rest, on: log)
        do {
            try modelContext.save()
            errorMessage = nil
            NotificationCenter.default.post(name: .userStateChanged, object: nil)
        } catch {
            log.metadataBlob = previous
            errorMessage = "Couldn't save your plan. Please try again."
        }
    }

    /// Profile metadata follows the sync to the watch. Preserve
    /// existing local targets for older profiles until they choose a new one.
    private func saveGoalPreference(_ key: String, value: Int) {
        if let profile = profiles.first {
            let previous = profile.metadataBlob
            profile.setMetadata(key, value: value)
            do { try modelContext.save() }
            catch {
                profile.metadataBlob = previous
                errorMessage = "Couldn't save your goal. Please try again."
                return
            }
        }
        if key == "dailyWorkout.goalMinutes" { goalMinutes = value }
        else { weeklyGoal = value }
    }

    /// The weekly goal goes to every store that holds it (the profile field
    /// Settings shows, the synced metadata and the local default), so
    /// Settings and Today show the same number.
    private func saveWeeklyGoal(_ days: Int) {
        let previousLocal = weeklyGoal
        guard let profile = profiles.first else {
            WeeklyWorkoutGoal.set(days, on: nil)
            return
        }
        let previousBlob = profile.metadataBlob
        let previousSessions = profile.weeklyTrainingTargetSessions
        WeeklyWorkoutGoal.set(days, on: profile)
        do { try modelContext.save() }
        catch {
            profile.metadataBlob = previousBlob
            profile.weeklyTrainingTargetSessions = previousSessions
            weeklyGoal = previousLocal
            errorMessage = "Couldn't save your goal. Please try again."
        }
    }
}

#Preview {
    NavigationStack {
        ScrollView { DailyWorkoutCard(now: Date()).padding() }
            .background(DojoBackground())
    }
    .modelContainer(dailyWorkoutPreviewContainer)
}

@MainActor
private let dailyWorkoutPreviewContainer: ModelContainer = {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    let profile = UserProfile(name: "Alex")
    profile.onboardingCompleted = true
    container.mainContext.insert(profile)
    let log = DailyLogStore.forUser(modelContext: container.mainContext).upsert(for: Date())
    log.appleExerciseMinutes = 6
    return container
}()

/// Segmented at standard text sizes; a menu at accessibility sizes, where
/// five or six segments clip their labels.
private struct AdaptiveSegmentedPickerStyle: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            content.pickerStyle(.menu)
        } else {
            content.pickerStyle(.segmented)
        }
    }
}
