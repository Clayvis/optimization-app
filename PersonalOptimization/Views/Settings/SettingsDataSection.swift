import SwiftUI
import SwiftData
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
                    prepareExport()
                } label: {
                    Label("Prepare export", systemImage: "square.and.arrow.up")
                }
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
                    .foregroundStyle(.green)
            }
            if let exportFeedback {
                Text(exportFeedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button(role: .destructive) {
                showingResetSheet = true
            } label: {
                Label("Reset app and start fresh", systemImage: "arrow.counterclockwise")
            }
            .accessibilityIdentifier("settings.reset")
        } header: {
            Text("Data")
        } footer: {
            Text("Your data stays on this iPhone and your Apple Watch, which sync with each other directly, not through iCloud. Deleting the app deletes it, so keep an export to move to a new iPhone or reinstall.")
        }
        .task {
            await loadDataSectionState()
        }
    }

    private func loadDataSectionState() async {
        // Most recent DailyLog timestamp tells us when HK last wrote.
        let logs = modelContext.fetchOrEmpty(FetchDescriptor<DailyLog>())
        let mostRecentSync = logs.compactMap(\.healthKitSyncedAt).max()
        lastSyncDate = mostRecentSync
    }

    private func refreshFromHealthKit() async {
        hkSyncBusy = true
        hkSyncFeedback = nil
        defer { hkSyncBusy = false }

        // Request auth (no-op if already granted) then sync today.
        _ = try? await LiveHealthKitService.shared.requestAuthorization()  // MARK: try? justified - best-effort; failure logged inside the called function.
        let service = HealthKitSyncService(modelContext: modelContext)
        _ = await service.syncToday()

        lastSyncDate = Date()
        hkSyncFeedback = "Refreshed."
    }

    private func prepareExport() {
        do {
            let data = try JSONExportService.export(modelContext: modelContext)
            exportData = data
            exportFeedback = "Ready to share — tap above."
        } catch {
            exportFeedback = "Export failed: \(error.localizedDescription)"
        }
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
