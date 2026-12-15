import SwiftUI
import SwiftData
import WatchKit

struct HydrationWatchView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var service: HydrationService?
    @State private var refreshTrigger = 0
    @State private var loadError: String?
    /// Marks the next bottle as an electrolyte drink. Electrolytes are part of
    /// a bottle, so the bottle's water counts once; resets after each log.
    @State private var withElectrolytes = false
    @State private var logError: String?

    private let bottleSizes: [Double] = [8, 16, 24, 32]

    var body: some View {
        ScrollView {
            content
        }
        .task { await loadService() }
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

        VStack(spacing: 6) {
            HStack(alignment: .lastTextBaseline) {
                Text("\(Int(intake))").font(.title2.weight(.bold)).monospacedDigit()
                Text("oz").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(target.lowerBound))-\(Int(target.upperBound))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Hydration progress")
            .accessibilityValue("\(Int(intake)) ounces logged, target \(Int(target.lowerBound)) to \(Int(target.upperBound)) ounces, \(dayType.rawValue) day")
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
                        Text("\(Int(oz)) oz").font(.body.weight(.semibold))
                        Spacer()
                    }
                    .frame(height: 38)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(withElectrolytes ? "Log \(Int(oz)) ounces with electrolytes"
                                                     : "Log \(Int(oz)) ounces of water")
                .accessibilityHint("Adds \(Int(oz)) ounces to today's total")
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
        // instead of waiting on CloudKit propagation. Persisted SwiftData
        // row + CloudKit sync remain the source of truth.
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
