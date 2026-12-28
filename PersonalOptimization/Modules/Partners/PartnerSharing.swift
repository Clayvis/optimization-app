import SwiftUI
import CoreImage.CIFilterBuiltins
import VisionKit
import UserNotifications
import UniformTypeIdentifiers
import CoreTransferable

struct PartnerPairing: View {
    let store: PartnerStore
    @State private var name = ""
    @State private var invitation = ""
    @State private var candidate: Data?
    @State private var verification = ""
    @State private var scanning = false
    @State private var ownCode = ""
    @State private var qrImage: CGImage?
    @State private var agreed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if store.journal == nil {
                PartnerScene(level: 1, sea: GrandLineSkin.isActive)
                Text(GrandLineSkin.isActive ? "Build a crew of two" : "Build a dojo together").font(.title2.bold())
                Text("Train at your own pace. Earn a home together, take on a weekly boss and compete on personal goals.")
                DojoCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Choose a nickname").font(.headline)
                        TextField("Your name", text: $name).textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("partners.nickname")
                        Button("Create my invitation") { store.begin(name) }
                            .buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("partners.create")
                        Text("Do this on both iPhones. Your theme, private artwork and personal records stay on this phone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else if let journal = store.journal {
                Text("Pair with one person").font(.title2.bold())
                Text("On each phone, scan the other invitation or exchange the text using Messages. Keep both codes private.")
                DojoCard {
                    VStack(spacing: 10) {
                        Text("\(journal.mine.name)’s invitation").font(.headline)
                        if let image = qrImage {
                            Image(decorative: image, scale: 1).resizable().interpolation(.none)
                                .frame(width: 162, height: 162).padding(16).background(.white)
                        }
                        ShareLink(item: ownCode) { Label("Share invitation", systemImage: "square.and.arrow.up") }
                            .disabled(ownCode.isEmpty)
                    }.frame(maxWidth: .infinity)
                }
                if let candidate {
                    Text("Compare on both phones").font(.headline)
                    Text(verification).font(.largeTitle.bold().monospaced()).tracking(3)
                    disclosure
                    Toggle("The codes match and I agree to share", isOn: $agreed)
                    Button("Confirm partner") { store.confirm(candidate) }
                        .buttonStyle(.borderedProminent).disabled(!agreed)
                        .accessibilityIdentifier("partners.confirm")
                    Button("Use another invitation") { self.candidate = nil; agreed = false; invitation = "" }
                } else {
                    Button("Scan partner’s code", systemImage: "qrcode.viewfinder") {
                        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable { scanning = true }
                        else { store.error = "The camera is unavailable. Paste the invitation below." }
                    }.buttonStyle(.borderedProminent)
                    TextField("Paste partner’s invitation", text: $invitation)
                        .autocorrectionDisabled().textInputAutocapitalization(.never).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("partners.invitation")
                    Button("Check invitation") { verify(journal) }.disabled(invitation.isEmpty)
                }
            }
        }
        .task(id: store.journal?.localID) {
            guard let value = store.journal else { return }
            do {
                ownCode = try value.invitation
                let filter = CIFilter.qrCodeGenerator()
                filter.message = Data(ownCode.utf8)
                if let output = filter.outputImage {
                    qrImage = CIContext().createCGImage(output, from: output.extent)
                }
            } catch { store.error = error.localizedDescription }
        }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                BarcodeScannerView(invitationOnly: true) { text, _ in
                    scanning = false
                    invitation = text
                    if let value = store.journal { verify(value) }
                }
                .navigationTitle("Scan invitation")
                .toolbar { Button("Cancel") { scanning = false } }
            }
        }
    }

    private var disclosure: some View {
        Text("Confirming shares your nickname, weekly training target, workout days and counts, protected weeks and posts. "
             + "Totals can include Apple Health workouts from today onward. Both apps exchange updates when open nearby. "
             + "Your partner keeps received updates. Additional sharing is off by default.")
            .font(.footnote)
    }

    private func verify(_ entry: PartnerJournal) {
        do {
            let other = try entry.candidate(invitation)
            verification = try entry.verification(other)
            candidate = other
            store.error = nil
        } catch { store.error = PartnerError.invitation.localizedDescription }
    }
}

struct PartnerSharing: View {
    let store: PartnerStore
    @Environment(\.dismiss) private var dismiss
    @State private var imported = ""
    @State private var outgoing = ""
    @State private var importing = false
    @State private var erase = false

    var body: some View {
        Form {
            if let journal = store.journal {
                if let error = store.error { ErrorBanner(message: error) { store.error = nil } }
                if let notice = store.notice { Text(notice).foregroundStyle(.secondary) }
                if journal.confirmed {
                    if journal.other == nil {
                        Text("Check that both phones have confirmed the match. You can exchange an encrypted update here while apart.")
                    }
                    Section {
                        Toggle("Pause sharing", isOn: Binding(get: { journal.paused }, set: { on in
                            store.change { $0.pause(on, day: PartnerCalendar.day()) }
                            outgoing = ""
                        })).accessibilityIdentifier("partners.pause")
                        Toggle("Nearby sync", isOn: option(\.nearby)).disabled(journal.paused)
                        if journal.settings.nearby && !journal.paused {
                            Button("Reconnect nearby") { store.reconnect() }
                            Text(store.connection).font(.caption)
                        }
                    } header: { Text("Connection") } footer: {
                        Text("Open both apps nearby and allow Local Network access. Pausing stops exchange and hides glances. "
                            + "On resume, posts sync immediately. Workout sharing restarts tomorrow.")
                    }
                    if !journal.paused {
                        exchange
                        Section {
                            Toggle("Daily completion percentage", isOn: option(\.daily))
                            Toggle("Training status", isOn: option(\.status))
                            Toggle("Weekly training minutes", isOn: option(\.minutes))
                            Toggle("Scheduled training weekdays", isOn: option(\.schedule))
                            Toggle("New achievement counts", isOn: option(\.awards))
                        } header: { Text("Extra details to share") } footer: {
                            Text("You always share your nickname, goal, workout days and counts, protected weeks and posts. "
                                + "Totals can include Apple Health. Changes affect future updates. Previously received copies may remain.")
                        }
                        Section("Your devices") {
                            Toggle("Home Screen widget", isOn: option(\.widget))
                            Toggle("Apple Watch and high fives", isOn: option(\.watch))
                            Text("Show names, weekly percentages, level and latest sync. Your Watch can send and receive high fives.")
                                .font(.caption)
                        }
                        Section {
                            Toggle("Messages and invitations", isOn: alert(\.alerts))
                            Toggle("Workout starts and finishes", isOn: alert(\.workoutAlerts))
                            if journal.settings.alerts || journal.settings.workoutAlerts {
                                hour("Quiet from", \.quietStart)
                                hour("Until", \.quietEnd)
                            }
                        } header: { Text("Notifications") } footer: {
                            Text("Alerts arrive on exchange, at most once per kind per day. Equal times disable quiet hours.")
                        }
                    }
                }
                Section {
                    Button(journal.confirmed ? "Disconnect and erase partner history" : "Cancel invitation", role: .destructive) {
                        erase = true
                    }
                } footer: {
                    Text("This removes your local partnership, key and rewards. Personal logs and your partner’s copy stay intact.")
                }
            }
        }
        .navigationTitle("Partner sharing")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText]) { result in
            do {
                let file = try result.get()
                let access = file.startAccessingSecurityScopedResource()
                defer { if access { file.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: file)
                let bytes = try handle.read(upToCount: PartnerNearby.limit * 2)
                try handle.close()
                guard let bytes, let text = String(data: bytes, encoding: .utf8) else { throw PartnerError.update }
                store.importString(text)
            } catch { store.error = error.localizedDescription }
        }
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Erase this partnership on this phone?", isPresented: $erase) {
            Button("Erase partnership", role: .destructive) {
                do { try store.erase(); dismiss() }
                catch { store.error = error.localizedDescription }
            }
        }
    }

    private var exchange: some View {
        Section {
            if outgoing.isEmpty {
                Button("Prepare encrypted update") {
                    do { outgoing = try store.updateString() }
                    catch { store.error = error.localizedDescription }
                }.accessibilityIdentifier("partners.export")
            } else {
                ShareLink(item: outgoing) { Label("Send as text", systemImage: "message.fill") }
                ShareLink(item: PartnerFile(value: outgoing), preview: SharePreview("Encrypted partner update")) {
                    Label("Send as a file", systemImage: "doc.fill")
                }
            }
            Button("Open partner’s update file", systemImage: "folder") { importing = true }
            TextField("Paste partner’s encrypted update", text: $imported)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityIdentifier("partners.incoming")
            Button("Read update") { store.notice = nil; store.error = nil; store.importString(imported); imported = "" }
                .disabled(imported.isEmpty)
        } header: { Text("While apart") } footer: {
            Text("Both people send an update. Use a file for longer histories. Your partner can read the shared history.")
        }
    }

    private func option(_ path: WritableKeyPath<PartnerOptions, Bool>) -> Binding<Bool> {
        Binding(get: { store.journal?.settings[keyPath: path] ?? false }, set: { value in
            outgoing = ""
            store.change { $0.settings[keyPath: path] = value }
        })
    }

    private func alert(_ path: WritableKeyPath<PartnerOptions, Bool>) -> Binding<Bool> {
        Binding(get: { option(path).wrappedValue }, set: { on in
            guard on else { option(path).wrappedValue = false; return }
            Task {
                do {
                    guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) else {
                        store.error = "Allow notifications in iPhone Settings first."
                        return
                    }
                    option(path).wrappedValue = true
                } catch { store.error = error.localizedDescription }
            }
        })
    }

    private func hour(_ title: String, _ key: WritableKeyPath<PartnerOptions, Int>) -> some View {
        Picker(title, selection: Binding(get: { store.journal?.settings[keyPath: key] ?? 0 },
                                        set: { value in store.change { $0.settings[keyPath: key] = value } })) {
            ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)) }
        }
    }
}

private struct PartnerFile: Transferable {
    let value: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { Data($0.value.utf8) }
            .suggestedFileName("Training-partner-update.txt")
    }
}

#Preview { NavigationStack { PartnerPairing(store: .shared) } }
