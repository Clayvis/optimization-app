import SwiftUI
import UniformTypeIdentifiers

/// Settings > One Piece skin. Shown only on an install where the skin was
/// unlocked from Settings > About (hold the Version row for two seconds).
struct GrandLineSettingsSection: View {
    @State private var skin = GrandLineSkin.shared
    @State private var importing = false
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

                if hasImportedFiles {
                    Button(role: .destructive) {
                        confirmingRemove = true
                    } label: {
                        Label("Remove imported files", systemImage: "trash")
                    }
                }

                if let feedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button("Hide this switch") {
                    skin.setUnlocked(false)
                    PhoneSyncCoordinator.shared?.pushNow()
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
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard let root = GrandLineAssets.importedRoot else {
            feedback = GrandLineImporter.ImportError.noDestination.localizedDescription
            return
        }
        do {
            let folder = try result.get()
            let summary = try GrandLineImporter.importFolder(folder, into: root)
            GrandLineAssets.shared.reload()
            feedback = String(localized: "Imported \(summary.sprites) sprite frames and \(summary.media) pictures or clips.")
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func removeImported() {
        guard let root = GrandLineAssets.importedRoot else { return }
        do {
            try GrandLineImporter.removeImported(at: root)
            GrandLineAssets.shared.reload()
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
            } header: {
                Text("Media")
            } footer: {
                Text("Pictures: PNG, JPEG or HEIC. Clips: MP4, MOV or M4V.")
            }
        }
        .navigationTitle("Sprites and clips")
    }

    private func row(_ slot: SpriteSlot) -> some View {
        let found = assets.frameFileNames(for: slot).count
        return HStack(spacing: 12) {
            SpriteAnimationView(slot: slot)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(slot.baseName).font(.subheadline.monospaced())
                Text(found == 0 ? String(localized: "No frames yet")
                                : String(localized: "\(found) of \(slot.expectedFrames) frames"))
                    .font(.caption)
                    .foregroundStyle(found == 0 ? .orange : .secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
