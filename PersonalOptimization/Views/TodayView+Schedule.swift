import SwiftUI
import SwiftData

extension TodayView {
    // MARK: - Schedule & training plan

    /// The next block, the prescription card and today's schedule.
    var planSection: some View {
        TodayDisclosureSection(isExpanded: $planExpanded, identifier: "today.trainingPlan") {
            Label("Schedule & training plan", systemImage: "calendar")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
        } content: {
            // One fetch of today's blocks per render, shared by the next-block
            // card and the schedule list; the current block is picked from it
            // once instead of refetched for every row.
            // Training blocks (the day's suggested workout) are left out of
            // current/next: a suggestion never gets a start time or countdown.
            let schedule = service
            let blocks = schedule.todayBlocks(for: now)
            let timed = NextBlockCard.timedBlocks(blocks)
            let current = schedule.currentBlock(in: timed, at: now)
            NextBlockCard(current: current,
                          next: schedule.nextBlock(in: timed, after: now),
                          nowMinutes: schedule.minutesFromMidnight(at: now))
            PrescribedWorkoutCard(onOpenWorkout: { openedSuggestion = $0 })
            scheduleBlocksCard(blocks: blocks, currentID: current?.id)
        }
    }

    /// Today's blocks; ones that map to a session open it. `currentID` marks
    /// the block in progress.
    private func scheduleBlocksCard(blocks: [ScheduleBlock],
                                    currentID: PersistentIdentifier?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if blocks.isEmpty {
                Text("Your day is open. A workout can fit whenever you're ready.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, Theme.Space.s)
            } else {
                ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                    if index > 0 { Divider() }
                    tappableBlock(block: block, isCurrent: block.id == currentID)
                }
            }
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, Theme.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    /// M4.2 followup: wraps blockRow in a NavigationLink when the block's
    /// module maps to a session view, otherwise renders the plain row. Today
    /// the user can tap a lift / Basketball / Swim / cardio /
    /// learning block and land directly on the matching logging surface.
    @ViewBuilder
    private func tappableBlock(block: ScheduleBlock, isCurrent: Bool) -> some View {
        let module = block.module ?? ""
        if cardioModules.contains(module) {
            blockLink(block, isCurrent: isCurrent) { cardioDestination(for: module) }
        } else if module == "lift_a" || module == "lift_b" {
            // Lift blocks open the same start screen as Train: today's coach
            // plan, an empty workout, or a recent workout to repeat. Workouts
            // vary, so a block no longer implies a fixed template.
            blockLink(block, isCurrent: isCurrent) { NewLiftWorkoutView() }
        } else if module == "basketball" {
            blockLink(block, isCurrent: isCurrent) { BasketballSessionView() }
        } else if module == "swim" {
            blockLink(block, isCurrent: isCurrent) { SwimSessionView() }
        } else if module == "japanese" {
            blockLink(block, isCurrent: isCurrent) {
                LearningTimerView(module: .japanese, service: LearningService(modelContext: modelContext))
            }
        } else if module == "guitar" {
            blockLink(block, isCurrent: isCurrent) {
                LearningTimerView(module: .guitar, service: LearningService(modelContext: modelContext))
            }
        } else {
            blockRow(block: block, isCurrent: isCurrent, opensSession: false)
        }
    }

    private func blockLink<Destination: View>(_ block: ScheduleBlock,
                                              isCurrent: Bool,
                                              @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            blockRow(block: block, isCurrent: isCurrent, opensSession: true)
        }
        .buttonStyle(.plain)
    }

    /// Resolve a cardio module string to a CustomActivityTemplate session.
    /// Falls back to the templates list if no match (user archived the
    /// matching template). Case-insensitive lookup against template names.
    @ViewBuilder
    private func cardioDestination(for module: String) -> some View {
        let normalized = module.lowercased()
        let lookupName: String? = {
            switch normalized {
            case "running": return "Running"
            case "cycling": return "Cycling"
            case "walking": return "Walking"
            case "hiit":    return "HIIT"
            case "yoga":    return "Yoga"
            case "hiking":  return "Hiking"
            default:        return nil
            }
        }()
        let templates = modelContext.fetchOrEmpty(FetchDescriptor<CustomActivityTemplate>())
        if let lookupName,
           let match = templates.first(where: {
               $0.name.caseInsensitiveCompare(lookupName) == .orderedSame && !$0.archived
           }) {
            CustomActivitySessionView(template: match)
        } else {
            CustomActivitiesSettingsView()
        }
    }

    private func blockRow(block: ScheduleBlock, isCurrent: Bool, opensSession: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(block.activity)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(Theme.textPrimary)
                // A training block is the day's suggested workout: no fixed
                // time, so the row says "Suggested" instead of a time range.
                Text(block.type == .training ? "Suggested" : "\(block.startTime) – \(block.endTime)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isCurrent {
                Image(systemName: "circle.fill")
                    .foregroundStyle(.tint)
                    .font(.caption)
                    .accessibilityLabel("Current block")
            }
            if opensSession {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, Theme.Space.s)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
