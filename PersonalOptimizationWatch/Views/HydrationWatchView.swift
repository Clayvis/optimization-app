import SwiftUI
import SwiftData
import WatchKit

struct HydrationWatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @State private var service: HydrationService?
    @State private var refreshTrigger = 0
    @State private var loadError: String?
    /// Marks the next bottle as an electrolyte drink. Electrolytes are part of
    /// a bottle, so the bottle's water counts once; resets after each log.
    @State private var withElectrolytes = false
    @State private var logError: String?

    /// Millilitres for people who chose metric; storage stays in ounces.
    private var metric: Bool { profiles.first?.usesMetric == true }

    /// Bottle buttons in ounces: 8 to 32 oz, or 250 mL to 1 L for metric.
    private var bottleSizes: [Double] {
        metric ? [250, 500, 750, 1000].map { WaterUnits.ounces(fromDisplay: $0, metric: true) } : [8, 16, 24, 32]
    }

    var body: some View {
        ScrollView {
            content
        }
        .task { await loadService() }
        // A snapshot from the iPhone replaces today's drinks and targets.
        .onReceive(NotificationCenter.default.publisher(for: .userStateChanged)) { _ in refreshTrigger += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .dailyLogsRecomputed)) { _ in refreshTrigger += 1 }
    }

    @ViewBuilder
    private var content: some View {
        if let error = loadError {
            Text(error).font(.footnote).foregroundStyle(.secondary).padding()
        } else if let service {
            mainContent(service: service)
        } else {
            ProgressView()
        }
    }

    @ViewBuilder
    private func mainContent(service: HydrationService) -> some View {
        let now = Date()
        let intake = service.intakeForDay(of: now)
        let trainingOz = service.trainingAdjustmentOz(for: now)
        let target = service.targetRange(for: now, trainingAdjustmentOz: trainingOz)
        let trainingNote = HydrationRules.trainingNote(
            adjustmentOz: trainingOz,
            raisedTarget: target.lowerBound > service.dayTypeRange(for: now).lowerBound
        )
        let dayType = service.dayType(for: now)

        let metric = self.metric
        VStack(spacing: 6) {
            HStack(alignment: .lastTextBaseline) {
                Text("\(WaterUnits.value(intake, metric: metric))").font(.title2.weight(.bold)).monospacedDigit()
                Text(WaterUnits.unit(metric: metric)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(WaterUnits.value(target.lowerBound, metric: metric))-\(WaterUnits.value(target.upperBound, metric: metric))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Hydration progress")
            .accessibilityValue("\(WaterUnits.text(intake, metric: metric)) logged, target \(WaterUnits.value(target.lowerBound, metric: metric)) to \(WaterUnits.text(target.upperBound, metric: metric)), \(dayType.rawValue) day")
            ProgressView(value: min(intake / target.upperBound, 1.0))
                .tint(progressTint(intake: intake, target: target))
                .accessibilityHidden(true)
            Text(dayType.rawValue.capitalized)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            if let trainingNote {
                Text(trainingNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let logError {
                Text(logError)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle(isOn: $withElectrolytes) {
                Label("Electrolytes", systemImage: "bolt.fill")
                    .font(.caption)
            }
            .accessibilityLabel("Electrolytes in the next bottle")
            .accessibilityHint("The next bottle you log counts once, as an electrolyte drink")

            ForEach(bottleSizes, id: \.self) { oz in
                Button {
                    log(oz: oz, service: service)
                } label: {
                    HStack {
                        Image(systemName: withElectrolytes ? "bolt.fill" : "drop.fill")
                            .foregroundStyle(withElectrolytes ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tint))
                        Text(WaterUnits.text(oz, metric: metric)).font(.body.weight(.semibold))
                        Spacer()
                    }
                    .frame(height: 38)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(withElectrolytes ? "Log \(WaterUnits.text(oz, metric: metric)) with electrolytes"
                                                     : "Log \(WaterUnits.text(oz, metric: metric)) of water")
                .accessibilityHint("Adds \(WaterUnits.text(oz, metric: metric)) to today's total")
            }
        }
        .padding(.horizontal, 4)
        .id(refreshTrigger)
    }

    /// Logs one bottle: water, or an electrolyte drink when the toggle is on
    /// (one entry either way, so the water counts once). A failed write shows
    /// a message instead of the success haptic.
    private func log(oz: Double, service: HydrationService) {
        let beverage: BeverageType = withElectrolytes ? .electrolyte : .water
        do {
            try service.logBeverage(amountOz: oz, beverageType: beverage)
        } catch {
            logError = "Not saved: \(error.localizedDescription)"
            WKInterfaceDevice.current().play(.failure)
            return
        }
        logError = nil
        withElectrolytes = false
        WKInterfaceDevice.current().play(.success)
        WatchComplications.reloadAfterWaterLog()
        // Real-time signal to the phone so the iOS UI updates within seconds
        // instead of waiting for the sync. The saved row, sent by the direct
        // sync, stays the source of truth.
        WatchConnectivityService.shared.send(
            WatchConnectivityEvent(
                kind: .waterLogged,
                payload: ["oz": "\(Int(oz))", "type": beverage.rawValue]
            )
        )
        refreshTrigger += 1
    }

    private func progressTint(intake: Double, target: ClosedRange<Double>) -> Color {
        if intake >= target.lowerBound { return .green }
        if intake >= target.lowerBound * 0.5 { return .yellow }
        return .orange
    }

    private func loadService() async {
        do {
            let config = try ScheduleConfigLoader.load()
            service = HydrationService(modelContext: modelContext, targets: config.hydrationTargetsOz.followingSchedule(modelContext: modelContext))
        } catch {
            loadError = error.localizedDescription
        }
    }
}
