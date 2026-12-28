import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import os

/// Settings > Data and about > Restore from export. The user picks a file that Share
/// export wrote, sees what it holds, and confirms before
/// JSONImportService.restore replaces the current data with it. A backup of
/// the current data is saved first, the same way Reset saves one.
struct RestoreDataView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var file: PickedFile?
    @State private var errorText: String?
    @State private var restoreErrorText: String?
    @State private var resultText: String?
    @State private var working = false

    /// The file's bytes are read once, inside the security-scoped access,
    /// and kept so restore needs no second access to the file.
    private struct PickedFile {
        let name: String
        let data: Data
        let summary: RestoreFileSummary
    }

    var body: some View {
        NavigationStack {
            Form {
                if let resultText {
                    Section {
                        Label(resultText, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .accessibilityIdentifier("restore.result")
                    }
                } else {
                    chooseSection
                    if let file {
                        summarySection(file)
                        confirmSection(file)
                    }
                }
            }
            .navigationTitle("Restore from export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if resultText == nil {
                        Button("Cancel") { dismiss() }
                            .disabled(working)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if resultText != nil {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
                handlePick(result)
            }
        }
        .interactiveDismissDisabled(working)
    }

    private var chooseSection: some View {
        Section {
            Button {
                errorText = nil
                restoreErrorText = nil
                picking = true
            } label: {
                Label(file == nil ? "Choose export file" : "Choose a different file", systemImage: "doc")
            }
            .disabled(working)
            .accessibilityIdentifier("restore.chooseFile")
        } footer: {
            if let errorText {
                Text(errorText)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("restore.fileError")
            } else if file == nil {
                Text("Pick a PersonalOptimization-export.json file saved from Prepare export. You'll see what it holds before anything changes.")
            }
        }
    }

    private func summarySection(_ file: PickedFile) -> some View {
        let summary = file.summary
        return Section {
            LabeledContent("Exported", value: summary.exportedAt.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("Profile", value: summary.hasProfile ? "Included" : "Not in file")
            ForEach(summary.lines) { line in
                LabeledContent(line.label, value: line.count.formatted())
            }
            if summary.lines.isEmpty {
                Text("No logged records in this file.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("In this file")
        } footer: {
            Text("\(file.name), format version \(summary.version).")
        }
    }

    @ViewBuilder
    private func confirmSection(_ file: PickedFile) -> some View {
        let summary = file.summary
        if summary.isSupportedVersion {
            Section {
                Text(Self.replaceWarning(exportedAt: summary.exportedAt))
                if !summary.keptTypes.isEmpty {
                    Text("This file comes from an older version of the app, so these stay as they are now: \(summary.keptTypes.joined(separator: ", ")).")
                }
                if summary.showsSetupAfterRestore {
                    Text("The file does not mark setup as done, so setup shows after the restore.")
                }
                if PartnerStore.shared.journal?.confirmed == true {
                    Text("Partner sharing will pause. Your local partner history stays separate.")
                }
                Text("A backup of your current data is saved first in Files > On My iPhone > PersonalOptimization > Backups. Your API key and your Apple Health data are not touched.")
                    .foregroundStyle(.secondary)
            } header: {
                Text("What restoring does")
            }
            Section {
                Button(role: .destructive) {
                    Task { await restore(file) }
                } label: {
                    HStack {
                        Text("Replace my data with this file")
                        if working {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(working)
                .accessibilityIdentifier("restore.confirm")
            } footer: {
                if let restoreErrorText {
                    Text(restoreErrorText)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("restore.error")
                }
            }
        } else {
            Section {
                Text(RestoreFileSummary.plainMessage(for: JSONImportError.unsupportedVersion(summary.version)))
                    .foregroundStyle(.red)
            }
        }
    }

    /// The confirmation's first paragraph: restore replaces, it does not merge.
    private static func replaceWarning(exportedAt: Date) -> String {
        let date = exportedAt.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Restoring replaces what is on this iPhone. Your profile, schedule, daily logs, workouts, labs and other history are erased, then the file's copy is loaded. Anything you logged after \(date) is lost. Your Apple Watch then gets the restored data.")
    }

    private func handlePick(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            errorText = error.localizedDescription
        case .success(let url):
            do {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                let summary = try RestoreFileSummary.read(data)
                file = PickedFile(name: url.lastPathComponent, data: data, summary: summary)
                errorText = nil
                Logger.persistence.info("Restore file read: version \(summary.version, privacy: .public), \(summary.totalRecords, privacy: .public) records")
            } catch {
                file = nil
                errorText = RestoreFileSummary.plainMessage(for: error)
                Logger.persistence.error("Restore file unreadable: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    private func restore(_ file: PickedFile) async {
        guard !working else { return }
        working = true
        defer { working = false }
        restoreErrorText = nil
        await SettingsView.letSpinnerDraw()
        do {
            try Self.saveBackup(modelContext: modelContext)
        } catch {
            restoreErrorText = String(localized: "Nothing was restored. A backup of your current data could not be saved first: \(error.localizedDescription)")
            Logger.persistence.error("Restore stopped, backup failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        do {
            if PartnerStore.shared.journal?.confirmed == true {
                PartnerStore.shared.change { $0.pause(true, day: PartnerCalendar.day()) }
                guard PartnerStore.shared.journal?.paused == true else { throw PartnerError.paused }
            }
            try JSONImportService.restore(data: file.data, modelContext: modelContext)
            // Same as Reset: reminders, Live Activities and widgets were built
            // from the replaced data. This touches no stored data. The app
            // then rebuilds them from the restored data.
            DataResetService.clearSystemState()
            NotificationCenter.default.post(name: .userStateChanged, object: nil)
            let date = file.summary.exportedAt.formatted(date: .abbreviated, time: .shortened)
            resultText = String(localized: "Restored \(file.summary.totalRecords) records from the export made \(date).")
            Logger.persistence.notice("Restore finished: \(file.summary.totalRecords, privacy: .public) records")
        } catch {
            restoreErrorText = String(localized: "Restore failed: \(RestoreFileSummary.plainMessage(for: error))")
            Logger.persistence.error("Restore failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Writes a JSON export of the current data next to the backups Reset
    /// saves, so a restore of the wrong file can be undone by restoring this.
    private static func saveBackup(modelContext: ModelContext, now: Date = Date()) throws {
        guard let directory = DataResetService.defaultBackupDirectory() else {
            throw CocoaError(.fileNoSuchFile)
        }
        let data = try JSONExportService.export(modelContext: modelContext, exportedAt: now)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        let url = directory.appendingPathComponent("Before restore \(formatter.string(from: now)).json")
        try data.write(to: url, options: .atomic)
        Logger.persistence.info("Backup before restore saved")
    }
}

#Preview("Restore") {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    return RestoreDataView().modelContainer(container)
}
