import SwiftUI
import SwiftData

/// Sunday Today-tab card. Shows the active weekly program narrative + per-day
/// summary. Identity-framed copy, inline accept/modify/dismiss controls.
@MainActor
struct WeeklyProgramCard: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\WeeklyProgram.weekStartDate, order: .reverse)])
    private var programs: [WeeklyProgram]

    @State private var loading = false
    @State private var errorMessage: String?
    @State private var apiKeyMissing = false
    /// The program whose detail sheet is open. Bound to the model so the
    /// sheet can never open blank.
    @State private var detailProgram: WeeklyProgram?
    @State private var showingConsent = false

    /// The program CoachService generates and reads for today: on Sunday the
    /// coming week's.
    private var current: WeeklyProgram? {
        let cal = UserCalendar.current(modelContext: modelContext)
        let monday = CoachService.programWeekStart(for: Date(), calendar: cal)
        return programs.first(where: { cal.isDate($0.weekStartDate, inSameDayAs: monday) })
    }

    private var isPlanningAhead: Bool {
        UserCalendar.current(modelContext: modelContext).component(.weekday, from: Date()) == 1
    }

    var body: some View {
        // A container, not a Button: a Button label is one accessibility
        // element, so VoiceOver could not reach Generate inside. Tapping the
        // card still opens the plan; VoiceOver opens it from the hint line.
        cardBody
            .contentShape(Rectangle())
            .onTapGesture {
                if let p = current { detailProgram = p }
            }
            .accessibilityElement(children: .contain)
            .onAppear {
                // Without a key there is nothing to generate: say so up front
                // instead of walking the user through the consent sheet first.
                apiKeyMissing = !keychainHasApiKey()
            }
            .sheet(item: $detailProgram) { program in
                WeeklyProgramDetailSheet(program: program)
            }
            .sheet(isPresented: $showingConsent) {
                AIConsentSheet {
                    Task { await generate() }
                }
            }
    }

    private func keychainHasApiKey() -> Bool {
        do {
            let key = try KeychainService.shared.getApiKey()
            return !key.isEmpty
        } catch {
            return false
        }
    }

    @ViewBuilder
    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "calendar.badge.clock")
                    .foregroundStyle(.tint)
                Text(isPlanningAhead ? "NEXT WEEK'S PROGRAM" : "THIS WEEK'S PROGRAM")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if loading {
                    ProgressView().controlSize(.small)
                }
            }
            if let p = current {
                if !p.coachNarrative.isEmpty {
                    Text(p.coachNarrative)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(4)
                }
                Text("Tap to see day-by-day plan.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("See day-by-day plan")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { detailProgram = p }
            } else if apiKeyMissing {
                // An existing program still shows; without a key the user
                // only cannot generate a new one.
                Text("Set your Anthropic API key in Settings to enable weekly programming.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                // A failed request keeps Generate under the error for a retry.
                if let errorMessage {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(isPlanningAhead ? "No program for next week yet. Generate it now."
                                         : "No active weekly program. Generate this week's pass.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    // Ask once before the first request sends data to Anthropic.
                    if AIConsent.isGranted() {
                        Task { await generate() }
                    } else {
                        showingConsent = true
                    }
                } label: {
                    Label("Generate", systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(loading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    private func generate() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let service = CoachService(modelContext: modelContext)
        do {
            _ = try await service.generateWeeklyProgrammingPass()
            errorMessage = nil
        } catch CoachServiceError.missingAPIKey {
            apiKeyMissing = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct WeeklyProgramDetailSheet: View {
    let program: WeeklyProgram
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !program.coachNarrative.isEmpty {
                        Text(program.coachNarrative)
                            .font(.body)
                    }
                    Divider()
                    planRows
                    Divider()
                    HStack {
                        Text("Generated: \(program.generatedAt.formatted(date: .abbreviated, time: .shortened))")
                        Spacer()
                        Text("\(program.tokenUsage) tokens")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Weekly program")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// The plan as one readable row per day. The raw JSON is shown only in
    /// debug builds, and only when it cannot be read as days.
    @ViewBuilder
    private var planRows: some View {
        let rows = WeeklyProgramDayRow.rows(fromProgramJSON: program.programJSON)
        if rows.isEmpty {
            Text("This program has no day-by-day plan.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            #if DEBUG
            Text(program.programJSON)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            #endif
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(row.day): \(row.workout)")
                            .font(.subheadline.weight(.semibold))
                        if !row.rationale.isEmpty {
                            Text(row.rationale)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// One readable row per day of a `WeeklyProgram.programJSON` (the "days"
/// object the coach returns: `{"mon": {"workoutType": ..., "rationale": ...}}`).
struct WeeklyProgramDayRow: Equatable, Identifiable, Sendable {
    let day: String
    let workout: String
    let rationale: String
    var id: String { day }

    private static let weekOrder: [(key: String, name: String)] = [
        ("mon", "Monday"), ("tue", "Tuesday"), ("wed", "Wednesday"), ("thu", "Thursday"),
        ("fri", "Friday"), ("sat", "Saturday"), ("sun", "Sunday")
    ]

    private struct Day: Decodable {
        let workoutType: String?
        let rationale: String?
    }

    /// Monday-first rows for the days present. Empty when the JSON is not a
    /// days object (the view then says there is no day-by-day plan).
    static func rows(fromProgramJSON json: String) -> [WeeklyProgramDayRow] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: Day].self, from: data)  // MARK: try? justified - a plan that does not decode shows the no-plan line instead.
        else { return [] }
        let days = Dictionary(decoded.map { ($0.key.lowercased(), $0.value) },
                              uniquingKeysWith: { first, _ in first })
        return weekOrder.compactMap { entry in
            guard let day = days[entry.key] else { return nil }
            let raw = day.workoutType ?? ""
            let workout = PrescribedWorkoutType(rawValue: raw)?.displayName
                ?? raw.replacingOccurrences(of: "_", with: " ").capitalized
            return WeeklyProgramDayRow(day: entry.name,
                                       workout: workout.isEmpty ? "Not set" : workout,
                                       rationale: day.rationale ?? "")
        }
    }
}
