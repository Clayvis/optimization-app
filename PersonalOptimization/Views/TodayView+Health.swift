import SwiftUI
import SwiftData
import HealthKit
import UIKit

extension TodayView {
    // MARK: - Apple Health

    /// Apple Health sync status, folded away until it needs attention.
    var healthSection: some View {
        TodayDisclosureSection(isExpanded: $healthExpanded, identifier: "today.healthDetails") {
            VStack(alignment: .leading, spacing: 4) {
                Label("Apple Health", systemImage: "heart.fill")
                    .foregroundStyle(Theme.kurenai)
                Text(activeHealthKitError == nil ? lastSyncText : "Sync needs attention. Tap to retry.")
                    .font(.caption)
                    .foregroundStyle(activeHealthKitError == nil ? Color.secondary : Color.orange)
            }
        } content: {
            healthKitStatusCard
        }
    }

    /// HealthKit's synchronous authorization query can wait on its daemon.
    /// Keep that IPC out of SwiftUI rendering so Today remains usable while
    /// Health is starting, unavailable, or unresponsive.
    func refreshHealthKitAuthorization() async {
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            healthKitAuthorization = .notDetermined
            return
        }
        let status = await Task.detached(priority: .utility) {
            guard HKHealthStore.isHealthDataAvailable() else { return HKAuthorizationStatus.sharingDenied }
            return HKHealthStore().authorizationStatus(for: HKObjectType.workoutType())
        }.value
        guard !Task.isCancelled else { return }
        healthKitAuthorization = status
    }

    private var mostRecentHealthKitSync: Date? {
        latestSyncedLogs.first?.healthKitSyncedAt
    }

    var activeHealthKitError: String? {
        if let serviceError = hkSyncService?.lastSyncError { return serviceError }
        return unresolvedWriteFailures.first?.errorDescription
    }

    private var healthKitStatusCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: activeHealthKitError == nil ? "heart.text.square.fill" : "exclamationmark.heart.fill")
                    .font(.title2)
                    .foregroundStyle(activeHealthKitError == nil ? Theme.kurenai : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Health").font(.headline)
                    Text(healthKitAuthorizationText)
                        .font(.caption)
                        .foregroundStyle(healthKitAuthorizationColor)
                }
                Spacer()
                if hkSyncService?.isSyncing == true {
                    ProgressView().controlSize(.small)
                }
            }

            if let error = activeHealthKitError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("healthkit.error")
            } else {
                Label(lastSyncText, systemImage: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("healthkit.lastSync")
            }

            HStack {
                Button(healthKitAuthorization == nil || healthKitAuthorization == .notDetermined ? "Connect" : "Sync now") {
                    Task { await requestAndSyncHealthKit() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(hkSyncService?.isSyncing == true)

                if healthKitAuthorization == .sharingDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
        .accessibilityIdentifier("today.healthKitStatus")
    }

    private var healthKitAuthorizationText: String {
        guard HKHealthStore.isHealthDataAvailable() else { return "Unavailable on this device" }
        guard let healthKitAuthorization else { return "Checking access…" }
        switch healthKitAuthorization {
        case .notDetermined: return "Not connected"
        case .sharingDenied: return "Workout write access denied"
        case .sharingAuthorized: return "Workout write access allowed"
        @unknown default: return "Access state unknown"
        }
    }

    private var healthKitAuthorizationColor: Color {
        switch healthKitAuthorization {
        case .sharingAuthorized: return .green
        case .sharingDenied: return .orange
        default: return .secondary
        }
    }

    private var lastSyncText: String {
        guard let date = hkSyncService?.lastSyncedAt ?? mostRecentHealthKitSync else {
            return "Never synced"
        }
        return "Last sync \(date.formatted(.relative(presentation: .named)))"
    }

    private func requestAndSyncHealthKit() async {
        if healthKitAuthorization == nil || healthKitAuthorization == .notDetermined {
            do {
                _ = try await LiveHealthKitService.shared.requestAuthorization()
            } catch {
                // The sync service owns the durable/visible error state after
                // the authorization sheet; denied access is shown above.
            }
        }
        await refreshHealthKitAuthorization()
        guard let service = hkSyncService else { return }
        await service.refreshToday()
        NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
    }
}
