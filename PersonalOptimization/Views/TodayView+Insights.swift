import SwiftUI
import SwiftData

extension TodayView {
    // MARK: - Habits & insights

    /// Start of the current day on the app calendar (the one
    /// SurpriseInsightService decides with), following the minute tick.
    private var today: Date {
        UserCalendar.current(modelContext: modelContext).startOfDay(for: now)
    }

    var insightsSection: some View {
        TodayDisclosureSection(isExpanded: $insightsExpanded, identifier: "today.reviewInsights") {
            Label("Habits & insights", systemImage: "scroll.fill")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
        } content: {
            masterMetricCard
            insightsStack
            // Age and sex tune calorie estimates and lab reference ranges.
            // Offered to anyone who has not given an age yet, until they
            // save it or choose "Not now".
            if let profile, profile.dob == .distantPast,
               profile.metadata(BodyInfoSheet.promptDismissedKey, as: Bool.self) != true {
                Button("Add age and sex for better estimates") { showingBodyInfoSheet = true }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("today.bodyInfoPrompt")
            }
        }
    }

    @ViewBuilder
    private var insightsStack: some View {
        let day = today
        let loaded = insightsContent?.value(on: day)
        VStack(spacing: Theme.Space.m) {
            WelcomeBackCard()
            if let quote = dailyQuote {
                Text(quote.displayText)
                    .font(.footnote.italic())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            streakStrip
            DailyProgressBars(now: now)
            if let readiness = loaded?.readiness {
                RecoveryCard(detail: readiness)
            }
            if let question = loaded?.weeklyQuestion {
                PersonaWeeklyQuestionCard(
                    question: question,
                    onFinish: { insightsContent?.value.weeklyQuestion = nil },
                    onAnswerInFull: { showingPersonaQuestionnaire = true }
                )
            }
            PersonaSignalCard()
            if isSunday {
                WeeklyProgramCard()
                WeeklyReflectionCard()
            }
            IntentionsStrip()
            if let surprise = loaded?.surprise {
                SurpriseInsightCard(surprise: surprise, day: day)
                    .id(day)
            }
            CoachInsightCard()
            Button {
                showingMemorySheet = true
            } label: {
                Label("Tell the Coach what's going on", systemImage: "text.bubble.fill")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Space.m)
                    .background(Theme.inkSunken)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip))
            }
            .buttonStyle(.plain)
        }
        // Loaded here, on a view that is always present: those cards render
        // nothing until their value exists, and SwiftUI never runs .task or
        // .onAppear on a view that renders nothing. Runs each time the stack
        // appears (expanding the section, returning to Today) and again when
        // the day changes, which also refreshes the daily quote.
        .task(id: day) { await loadInsights(for: day) }
    }

    /// Works out the insights stack's day-scoped values for `day`. The
    /// surprise and readiness are synchronous; the daily quote loads after.
    private func loadInsights(for day: Date) async {
        let asOf = now
        // A task started under a day that has already ended returns; the
        // task for the new day replaces it.
        guard UserCalendar.current(modelContext: modelContext).isDate(asOf, inSameDayAs: day) else { return }
        var content = insightsContent?.value(on: day) ?? TodayInsightsContent()
        // Deciding does not mark the surprise shown; SurpriseInsightCard
        // marks it once it is on screen.
        content.surprise = SurpriseInsightService(modelContext: modelContext).surpriseForToday(asOf: asOf)
        content.readiness = RecoveryCard.readiness(modelContext: modelContext, profile: profile, asOf: asOf)
        if !content.weeklyQuestionDecided {
            // Decided once per day, here and not in a card's body: the card
            // marks the question asked when it scrolls into view, which flips
            // the weekly throttle, and a body that re-read it would vanish.
            let persona = PersonaService(modelContext: modelContext)
            content.weeklyQuestion = persona.shouldShowWeeklyQuestion(asOf: asOf) ? persona.nextQuestion() : nil
            content.weeklyQuestionDecided = true
        }
        insightsContent = DayScoped(day: day, value: content)
        await loadDailyQuote()
    }

    /// Recomputes readiness after a Health sync or a confirmed log, so new
    /// same-day data shows without leaving Today. The stack's task covers
    /// every appearance; this covers changes while it stays on screen.
    func refreshReadiness() {
        let day = today
        guard insightsExpanded, insightsContent?.day == day else { return }
        insightsContent?.value.readiness = RecoveryCard.readiness(modelContext: modelContext,
                                                                  profile: profile, asOf: now)
    }

    private var masterMetricCard: some View {
        // Rederive the instant a log is confirmed (LogFeedbackCenter bumps its
        // token on every confirm), not only on the 60-second tick.
        _ = logFeedback.token
        let tally = dailySummary.todayProtocol(asOf: now)
        return Button {
            showingProtocolDetail = true
        } label: {
            HStack(spacing: Theme.Space.l) {
                // The day's goal as a crest: ring fills as domains close.
                CrestRing(
                    progress: tally.scheduledCount > 0
                        ? Double(tally.completedCount) / Double(tally.scheduledCount)
                        : 0,
                    lineWidth: 7
                ) {
                    // Nothing scheduled: a dash, not a "0/0" that reads as a miss.
                    Text(tally.scheduledCount > 0 ? "\(tally.completedCount)/\(tally.scheduledCount)" : "–")
                        .font(Theme.numeral(17))
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(width: 64, height: 64)

                VStack(alignment: .leading, spacing: 6) {
                    SectionEyebrow(title: SkinWord.todayProtocol.text)
                    Text(tally.displayText)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    // Goal-gradient: in the final stretch (exactly one domain
                    // left) name what closes the day.
                    if let one = tally.oneMoreToClose {
                        HStack(spacing: 4) {
                            Image(systemName: "target")
                            Text("\(SkinWord.oneMoreToClose.text) \(one.label)")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.kin)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dojoCardSurface()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tally.displayText)
        .accessibilityHint("Review goals and open a log")
        .accessibilityIdentifier("today.protocolDetails")
        .sheet(isPresented: $showingProtocolDetail, onDismiss: { presentDeferredCelebration() }) {
            ProtocolDetailView(tally: tally)
        }
    }

    private var isSunday: Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        return ProtocolRules.isoWeekday(for: now, calendar: cal) == 7
    }

    private func loadDailyQuote() async {
        guard let profile else {
            dailyQuote = quoteService.curatedQuote(style: "balanced")
            return
        }
        dailyQuote = await quoteService.dailyQuote(
            style: profile.motivationStyle,
            customStylePrompt: profile.customStylePrompt,
            // The AI quote also goes through Anthropic, so it needs consent
            // too, and Daily AI use set to Off stops it like every AI call.
            aiEnabled: profile.aiQuotesEnabled && AIConsent.isGranted() && profile.dailyTokenBudget > 0,
            budget: TokenBudgetService.forUser(modelContext: modelContext)
        )
    }
}
