import SwiftUI
import SwiftData
import WatchKit
import os

#if os(watchOS)

/// The Train page: today's plan first (a lift the coach prescribed for
/// today), then New workout, up to three recent workouts to repeat,
/// Basketball, Swim and the user's activity templates. Opening the page the
/// first time asks for Health access; without it a "Health access needed"
/// row explains and offers to ask again.
struct TrainingWatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\CustomActivityTemplate.createdAt, order: .forward)])
    private var customTemplates: [CustomActivityTemplate]
    @Query(sort: [SortDescriptor(\PrescribedWorkout.generatedAt, order: .reverse)])
    private var prescriptions: [PrescribedWorkout]

    @State private var auth = WatchHealthAuthorization.shared
    @State private var recent: [LiftSession] = []
    @State private var recentError: String?

    var body: some View {
        let menu = menuModel()
        NavigationStack {
            List {
                if auth.needsAccess {
                    healthAccessSection
                }
                ForEach(menu.rows) { row in
                    rowButton(row, menu: menu)
                }
                if let recentError {
                    Text(recentError)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Train")
        }
        .task {
            await auth.requestIfNeeded()
        }
        .onAppear(perform: loadRecent)
    }

    // MARK: - Rows

    private struct Menu {
        var rows: [WatchTrainMenu.Row]
        var plans: [String: PrescribedWorkout]
        var lifts: [String: LiftSession]
        var activities: [String: CustomActivityTemplate]
    }

    private func menuModel() -> Menu {
        var plans: [String: PrescribedWorkout] = [:]
        let planValues = prescriptions.map { prescription -> WatchTrainMenu.Plan in
            let id = String(describing: prescription.persistentModelID)
            plans[id] = prescription
            return WatchTrainMenu.Plan(id: id,
                                       forDate: prescription.forDate,
                                       generatedAt: prescription.generatedAt,
                                       workoutTypeRaw: prescription.workoutTypeRaw,
                                       statusRaw: prescription.statusRaw,
                                       title: prescription.creativeTitle.isEmpty
                                           ? prescription.workoutType.displayName : prescription.creativeTitle)
        }
        var lifts: [String: LiftSession] = [:]
        let recentValues = recent.map { session -> WatchTrainMenu.RecentLift in
            let id = String(describing: session.persistentModelID)
            lifts[id] = session
            return WatchTrainMenu.RecentLift(id: id, title: session.template, exerciseCount: (session.exercises ?? []).count)
        }
        var activities: [String: CustomActivityTemplate] = [:]
        let activityValues = customTemplates.map { template -> WatchTrainMenu.Activity in
            let id = String(describing: template.persistentModelID)
            activities[id] = template
            return WatchTrainMenu.Activity(id: id, name: template.name,
                                           systemImageName: template.systemImageName, archived: template.archived)
        }
        let today = WatchTrainMenu.todaysLiftPlan(planValues, now: Date(),
                                                  calendar: UserCalendar.current(modelContext: modelContext))
        return Menu(rows: WatchTrainMenu.rows(todaysPlan: today, recent: recentValues, activities: activityValues),
                    plans: plans, lifts: lifts, activities: activities)
    }

    @ViewBuilder
    private func rowButton(_ row: WatchTrainMenu.Row, menu: Menu) -> some View {
        switch row {
        case .todaysPlan(let plan):
            if let prescription = menu.plans[plan.id] {
                Button {
                    open(.lift(.plan(prescription)))
                } label: {
                    rowLabel(icon: "star.fill", title: plan.title, subtitle: "Today's plan")
                }
                .accessibilityHint("Starts today's planned workout")
            }
        case .newWorkout:
            Button {
                open(.lift(.freestyle))
            } label: {
                rowLabel(icon: "plus.circle.fill", title: "New workout", subtitle: "Add exercises as you go")
            }
            .accessibilityHint("Starts a strength workout with no exercises yet")
        case .repeatLift(let lift):
            if let session = menu.lifts[lift.id] {
                Button {
                    open(.lift(.repeating(session)))
                } label: {
                    rowLabel(icon: "arrow.counterclockwise", title: lift.title,
                             subtitle: lift.exerciseCount == 1 ? "Repeat · 1 exercise" : "Repeat · \(lift.exerciseCount) exercises")
                }
                .accessibilityHint("Starts the same exercises again")
            }
        case .basketball:
            Button {
                open(.basketball(resume: nil))
            } label: {
                rowLabel(icon: "basketball.fill", title: "Basketball", subtitle: nil)
            }
            .accessibilityHint("Starts a basketball workout")
        case .swim:
            Button {
                open(.swim(resume: nil))
            } label: {
                rowLabel(icon: "figure.pool.swim", title: "Swim", subtitle: nil)
            }
            .accessibilityHint("Starts a pool swim")
        case .activity(let activity):
            if let template = menu.activities[activity.id] {
                Button {
                    open(.custom(template, resume: nil))
                } label: {
                    rowLabel(icon: activity.systemImageName, title: activity.name, subtitle: nil)
                }
                .accessibilityHint("Starts this activity")
            }
        }
    }

    private func rowLabel(icon: String, title: String, subtitle: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Health access

    private var healthAccessSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Label("Health access needed", systemImage: "heart.text.square")
                    .font(.headline)
                Text("Heart rate, calories and effort need Health access.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if auth.hasAsked {
                    Text("Turn on access for Optimization in Health settings, then tap Check again.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let error = auth.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Button(auth.hasAsked ? "Check again" : "Allow") {
                    Task { await auth.request() }
                }
                .disabled(auth.isRequesting)
                .accessibilityHint("Asks for Health access for workouts")
            }
        }
    }

    // MARK: - Actions

    private func open(_ destination: WatchWorkoutRouter.Destination) {
        WatchWorkoutRouter.shared.open(destination)
    }

    private func loadRecent() {
        let service = LiftService(modelContext: modelContext, templatesFile: LiftTemplatesFile(version: 1, templates: []))
        do {
            recent = try service.recentWorkouts(limit: WatchTrainMenu.repeatLimit)
            recentError = nil
        } catch {
            Logger.app.error("Recent workouts unavailable: \(error.localizedDescription, privacy: .public)")
            recent = []
            recentError = "Recent workouts couldn't load."
        }
    }
}

#endif
