import SwiftUI
import SwiftData
import HealthKit
import CoreTransferable
import UniformTypeIdentifiers

// MARK: - M4.2 Data section

extension SettingsView {

    var dataSection: some View {
        Section {
            Button {
                Task { await refreshFromHealthKit() }
            } label: {
                HStack {
                    Label("Refresh from HealthKit", systemImage: "heart.text.square")
                    Spacer()
                    if hkSyncBusy { ProgressView() }
                }
            }
            .disabled(hkSyncBusy)

            if exportData == nil {
                Button {
                    Task { await prepareExport() }
                } label: {
                    HStack {
                        Label("Prepare export", systemImage: "square.and.arrow.up")
                        Spacer()
                        if exportBusy { ProgressView() }
                    }
                }
                .disabled(exportBusy)
            } else if let data = exportData {
                ShareLink(item: ExportFile(data: data),
                          preview: SharePreview("PersonalOptimization-export.json")) {
                    Label("Share export (\(formattedSize(data.count)))", systemImage: "square.and.arrow.up.fill")
                }
            }

            Button {
                showingRestoreSheet = true
            } label: {
                Label("Restore from export", systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier("settings.restoreData")

            if let lastSyncDate {
                HStack {
                    Label("Last HealthKit sync", systemImage: "clock")
                    Spacer()
                    Text(relativeText(lastSyncDate))
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
            }

            if let hkSyncFeedback {
                Text(hkSyncFeedback)
                    .font(.caption)
                    .foregroundStyle(hkSyncFailed ? Color.secondary : Color.green)
            }
            if let exportFeedback {
                Text(exportFeedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Data")
        } footer: {
            Text("Your data stays on this iPhone and your Apple Watch, which sync with each other directly, not through iCloud. Deleting the app deletes it, so keep an export to move to a new iPhone or reinstall.")
        }
        .task {
            await loadDataSectionState()
        }
    }

    /// Erasing everything sits alone at the end of the screen, away from the
    /// export and restore rows.
    var resetSection: some View {
        Section {
            Button(role: .destructive) {
                showingResetSheet = true
            } label: {
                Label("Reset app and start fresh", systemImage: "arrow.counterclockwise")
            }
            .accessibilityIdentifier("settings.reset")
        } footer: {
            Text("Erases this app's data and returns to setup. The next screen asks you to confirm.")
        }
    }

    private func loadDataSectionState() async {
        // Most recent DailyLog timestamp tells us when HK last wrote.
        let logs = modelContext.fetchOrEmpty(FetchDescriptor<DailyLog>())
        let mostRecentSync = logs.compactMap(\.healthKitSyncedAt).max()
        lastSyncDate = mostRecentSync
    }

    /// Says "Refreshed." only when today's sync ran and reported no error.
    private func refreshFromHealthKit() async {
        hkSyncBusy = true
        hkSyncFeedback = nil
        hkSyncFailed = false
        defer { hkSyncBusy = false }

        guard HKHealthStore.isHealthDataAvailable() else {
            reportHealthRefresh(failed: "Apple Health is not available on this device.")
            return
        }
        // Shows the permission sheet the first time; a no-op after that.
        do {
            _ = try await LiveHealthKitService.shared.requestAuthorization()
        } catch {
            reportHealthRefresh(failed: "Apple Health did not connect: \(error.localizedDescription)")
            return
        }
        guard await LiveHealthKitService.shared.healthAccessRequested() else {
            reportHealthRefresh(failed: "Apple Health is not connected. Allow access in the Health app, then try again.")
            return
        }
        let service = HealthKitSyncService(modelContext: modelContext)
        await service.refreshToday()
        if let error = service.lastSyncError {
            reportHealthRefresh(failed: "Could not refresh from Apple Health: \(error)")
            return
        }
        lastSyncDate = service.lastSyncedAt ?? Date()
        hkSyncFeedback = "Refreshed."
    }

    private func reportHealthRefresh(failed message: String) {
        hkSyncFailed = true
        hkSyncFeedback = message
    }

    private func prepareExport() async {
        exportBusy = true
        defer { exportBusy = false }
        await SettingsView.letSpinnerDraw()
        do {
            let data = try JSONExportService.export(modelContext: modelContext)
            exportData = data
            exportFeedback = "Ready. Tap Share export above."
        } catch {
            exportFeedback = "Export failed: \(error.localizedDescription)"
        }
    }

    /// Drops a prepared export and its note, so the next share is prepared
    /// from the data as it is then.
    func clearPreparedExport() {
        exportData = nil
        exportFeedback = nil
    }

    /// The export, restore and reset run on the main actor in one go; a
    /// short pause first lets SwiftUI draw the spinner that was just turned
    /// on. A plain yield does not always reach a screen update.
    static func letSpinnerDraw() async {
        try? await Task.sleep(for: .milliseconds(50))  // MARK: try? justified - sleep only throws on cancellation, which just skips the pause.
    }

    private func relativeText(_ date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        let day: TimeInterval = 86_400
        switch elapsed {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(elapsed / 60))m ago"
        case ..<day:  return "\(Int(elapsed / 3600))h ago"
        case ..<(7 * day): return "\(Int(elapsed / day))d ago"
        default:
            let f = DateFormatter()
            f.dateFormat = "MMM d"
            return f.string(from: date)
        }
    }

    private func formattedSize(_ byteCount: Int) -> String {
        ByteCountFormatter().string(fromByteCount: Int64(byteCount))
    }
}

/// Transferable wrapper for ShareLink. ExportFile wraps the JSON Data with
/// the correct UTI + filename so the iOS share sheet treats it as a
/// downloadable .json file rather than raw text.
struct ExportFile: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            file.data
        }
        .suggestedFileName("PersonalOptimization-export.json")
    }
}
