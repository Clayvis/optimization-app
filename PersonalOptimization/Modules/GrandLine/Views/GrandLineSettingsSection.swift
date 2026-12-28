import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Settings > Look > One Piece skin. Shown only on an install where the skin was
/// unlocked from Settings > Data and about > About (hold the Version row for two seconds).
struct GrandLineSettingsSection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var skin = GrandLineSkin.shared
    @State private var importing = false
    @State private var working = false
    @State private var confirmingRemove = false
    @State private var feedback: String?

    var body: some View {
        if skin.isUnlocked {
            Section {
                Toggle("One Piece skin", isOn: Binding(
                    get: { skin.isEnabled },
                    set: { setEnabled($0) }
                ))
                .accessibilityIdentifier("settings.grandLine.toggle")

                NavigationLink {
                    GrandLineAssetChecklistView()
                } label: {
                    Label("Sprites and clips", systemImage: "photo.stack")
                }
                .accessibilityIdentifier("settings.grandLine.checklist")

                Button {
                    importing = true
                } label: {
                    Label("Import from Files", systemImage: "square.and.arrow.down")
                }
                .disabled(working)

                if working {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Importing")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if hasImportedFiles {
                    Button(role: .destructive) {
                        confirmingRemove = true
                    } label: {
                        Label("Remove imported files", systemImage: "trash")
                    }
                    .disabled(working)
                }

                if let feedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button("Hide this switch") {
                    skin.setUnlocked(false)
                    PhoneSyncCoordinator.shared?.pushNow()
                    refreshOutsideTheApp()
                }
                .foregroundStyle(.secondary)
            } header: {
                Text("One Piece skin")
            } footer: {
                Text("Only on this iPhone, and the Watch follows it. Import a folder with Sprites and Media inside it, named as the checklist shows. Turning the skin off brings back the standard look; no data changes either way.")
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
                handleImport(result)
            }
            .confirmationDialog("Remove the imported sprites and clips from this iPhone?",
                                isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove imported files", role: .destructive) { removeImported() }
            }
        }
    }

    private var hasImportedFiles: Bool {
        guard let root = GrandLineAssets.importedRoot else { return false }
        return FileManager.default.fileExists(atPath: root.path)
    }

    private func setEnabled(_ enabled: Bool) {
        skin.setEnabled(enabled)
        // The Watch takes the skin from the next snapshot.
        PhoneSyncCoordinator.shared?.pushNow()
        refreshOutsideTheApp()
    }

    /// The Home Screen widget and the Lock Screen status show the captain
    /// with the skin on and the standard mascot and ring with it off. They
    /// are drawn outside the app, so they are told as soon as the switch or
    /// the imported files change.
    private func refreshOutsideTheApp() {
        GrandLineWidgetBridge.sync(modelContext: modelContext, reloadWidget: true)
        Task { await ActiveStatusService.refresh(context: modelContext, startIfNeeded: false) }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard let root = GrandLineAssets.importedRoot else {
            feedback = GrandLineImporter.ImportError.noDestination.localizedDescription
            return
        }
        let folder: URL
        do {
            folder = try result.get()
        } catch {
            feedback = error.localizedDescription
            return
        }
        working = true
        feedback = nil
        Task {
            // Off the main thread: a file still in iCloud downloads while it is read.
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try GrandLineImporter.importFolder(folder, into: root) }
            }.value
            GrandLineAssets.shared.reload()
            refreshOutsideTheApp()
            working = false
            switch outcome {
            case .success(let summary): feedback = Self.message(for: summary)
            case .failure(let error): feedback = error.localizedDescription
            }
        }
    }

    /// What the import did, with the names of files that need attention.
    static func message(for summary: GrandLineImporter.Summary) -> String {
        var lines = [String(localized: "Imported \(summary.sprites) sprite frames and \(summary.media) media files.")]
        if !summary.unrecognized.isEmpty {
            lines.append(String(localized: "\(summary.unrecognized.count) PNG files fit no slot name and were left out: \(shortList(summary.unrecognized))."))
        }
        if !summary.invalidSlots.isEmpty {
            lines.append(String(localized: "Kept previous sprites for \(shortList(summary.invalidSlots)). Use one still or frames numbered from 01 with no gaps or duplicate names."))
        }
        if !summary.failed.isEmpty {
            lines.append(String(localized: "\(summary.failed.count) files couldn't be copied (they may still be in iCloud): \(shortList(summary.failed)). Download the folder in Files and import again."))
        }
        return lines.joined(separator: " ")
    }

    private static func shortList(_ names: [String], limit: Int = 4) -> String {
        let shown = names.prefix(limit).joined(separator: ", ")
        return names.count > limit ? String(localized: "\(shown) and \(names.count - limit) more") : shown
    }

    private func removeImported() {
        guard let root = GrandLineAssets.importedRoot else { return }
        do {
            try GrandLineImporter.removeImported(at: root)
            GrandLineAssets.shared.reload()
            refreshOutsideTheApp()
            feedback = String(localized: "Imported files removed.")
        } catch {
            feedback = error.localizedDescription
        }
    }
}

/// Every sprite slot and media slot, with how many files the app found.
struct GrandLineAssetChecklistView: View {
    private let assets = GrandLineAssets.shared

    var body: some View {
        List {
            Section {
                ForEach(SpriteSlot.captainSlots) { row($0) }
            } header: {
                Text("Captain")
            } footer: {
                Text("Name frames like captain_idle_01.png, captain_idle_02.png. Any number of frames plays in order.")
            }
            Section("Crew") {
                ForEach(SpriteSlot.crewSlots) { row($0) }
            }
            Section("Props and Haki") {
                ForEach(SpriteSlot.propSlots) { row($0) }
            }
            Section {
                ForEach(GrandLineMedia.allCases, id: \.self) { media in
                    HStack {
                        if media.kind == .picture, let picture = assets.image(media) {
                            Image(uiImage: picture)
                                .resizable().interpolation(.none).scaledToFill()
                                .frame(width: 54, height: 34)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .accessibilityHidden(true)
                        }
                        Text(media.title)
                        Spacer()
                        if let url = assets.mediaURL(media) {
                            Text(url.lastPathComponent).foregroundStyle(.secondary)
                        } else {
                            Text("\(media.rawValue).\(media.kind.extensions[0])").foregroundStyle(.tertiary)
                        }
                    }
                    .font(.subheadline)
                }
                if assets.fileURL("visitors.json", in: GrandLineAssets.mediaFolder) != nil {
                    let sheets = GrandLineProgress.islands.filter { island in
                        assets.fileURL("visitor_\(island.daysNeeded).png", in: GrandLineAssets.mediaFolder) != nil
                    }
                    LabeledContent("Port guide", value: "\(sheets.count) visitor sheets")
                }
            } header: {
                Text("Media")
            } footer: {
                Text("Pictures: PNG, JPEG or HEIC. Clips: MP4, MOV or M4V.")
            }
        }
        .navigationTitle("Sprites and clips")
    }

    private func row(_ slot: SpriteSlot) -> some View {
        let found = assets.frameURLs(for: slot).count
        let decoded = assets.frames(for: slot).count
        return HStack(spacing: 12) {
            SpriteAnimationView(slot: slot)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(slot.baseName).font(.subheadline.monospaced())
                Group {
                    if found == 0 {
                        Text("No frames yet").foregroundStyle(.orange)
                    } else if decoded != found {
                        Text("\(found - decoded) unreadable frames").foregroundStyle(.orange)
                    } else if found == 1 {
                        Text("Still image").foregroundStyle(.secondary)
                    } else {
                        Text("\(found) frames · \(Int(slot.fps)) fps").foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
