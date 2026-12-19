import SwiftUI
import SwiftData

/// V11 Settings surface for editing the user's daily anchors after
/// onboarding. Reuses ScheduleAnchorDraft from OnboardingView so both
/// surfaces speak the same shape. On save, offers to re-apply the template
/// the schedule was last built from (recorded by ScheduleTemplateApplier)
/// against the new anchors. Without a recorded template it offers to keep
/// the current blocks rather than guessing one. Custom blocks survive the
/// re-apply because ScheduleSeed preserves `isCustom == true` rows.
@MainActor
struct ScheduleAnchorEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]

    @State private var draft: ScheduleAnchorDraft = .init()
    @State private var didLoadDraft = false
    @State private var showReapplyPrompt = false
    @State private var feedback: String?
    /// The offer the save made; drives the dialog's title and buttons.
    @State private var pendingOffer: ScheduleTemplateApplier.AnchorReapplyOffer = .nothing

    private var profile: UserProfile? { profiles.first }

    var body: some View {
        Form {
            Section {
                Text("Templates resolve against these anchors. Move them here when your routine shifts. You can re-apply your template right after saving, and your custom blocks survive.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Daily anchors") {
                DatePicker(
                    "Wake time",
                    selection: $draft.wakeDate,
                    displayedComponents: .hourAndMinute
                )
                DatePicker(
                    "Bedtime",
                    selection: $draft.bedtimeDate,
                    displayedComponents: .hourAndMinute
                )
            }
            Section {
                Toggle("I do a school run", isOn: $draft.hasSchoolRun)
                    .accessibilityIdentifier("anchors.schoolRun")
                if draft.hasSchoolRun {
                    DatePicker(
                        "Drop off",
                        selection: $draft.kidDropDate,
                        displayedComponents: .hourAndMinute
                    )
                    DatePicker(
                        "Pickup",
                        selection: $draft.kidPickupDate,
                        displayedComponents: .hourAndMinute
                    )
                }
            } header: {
                Text("School run")
            } footer: {
                Text("Off: templates place morning and afternoon blocks around your wake time and bedtime instead.")
            }
            Section("Training") {
                Picker("Preferred window", selection: $draft.preferredTrainingTimeOfDay) {
                    ForEach(TimeOfDayPreference.allCases) { pref in
                        Text(pref.displayName).tag(pref)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if draft.preferredTrainingTimeOfDay == .custom {
                    DatePicker(
                        "Training starts",
                        selection: $draft.trainingStartDate,
                        displayedComponents: .hourAndMinute
                    )
                }
            }
            Section("Learning") {
                DatePicker(
                    "Evening learning starts",
                    selection: $draft.learningStartDate,
                    displayedComponents: .hourAndMinute
                )
            }
            if draft.isValid == false {
                Section {
                    Text(draft.hasSchoolRun
                         ? "Wake must be before bedtime and drop-off must be before pickup."
                         : "Wake must be before bedtime.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            Section {
                Button {
                    save()
                } label: {
                    Label("Save anchors", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.isValid == false)
                // On the button, so a regular-width popover points at it.
                // In a popover the cancel-role button is not shown, so the
                // real choice ("Save anchors only") gets the default role and
                // Cancel is its own button. Anchors are already saved here.
                .confirmationDialog(
                    reapplyTitle,
                    isPresented: $showReapplyPrompt,
                    titleVisibility: .visible
                ) {
                    if case .reapply(let template) = pendingOffer {
                        Button("Re-apply \(template.displayName) (keep custom blocks)", role: .destructive) { reapply() }
                    }
                    Button("Save anchors only") { keepAnchorsOnly() }
                    Button("Cancel", role: .cancel) { keepAnchorsOnly() }
                } message: {
                    Text(reapplyMessage)
                }
            }
            if let feedback {
                Section {
                    Text(feedback)
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }
        }
        .readableWidth()
        .navigationTitle("Time anchors")
        .task { loadDraftIfNeeded() }
    }

    private var reapplyTitle: String {
        if case .reapply(let template) = pendingOffer {
            return "Re-apply \(template.displayName) with the new anchors?"
        }
        return "Keep your current schedule blocks?"
    }

    private var reapplyMessage: String {
        if case .reapply = pendingOffer {
            return "Your custom blocks survive. Seeded blocks are replaced using the new anchors."
        }
        return resetsToBundledWeek
            ? "Your schedule is the default week, which keeps its own times. To use the new anchors, apply a template in Schedule templates."
            : "Your schedule wasn't built from a template the app recorded, so its blocks keep their times. To use the new anchors, apply a template in Schedule templates."
    }

    /// Same rule as the schedule editor's reset (ScheduleSeedGate).
    private var resetsToBundledWeek: Bool {
        guard let profile else { return false }
        return ScheduleSeedGate.resetsToBundledWeek(
            onboardingCompleted: profile.onboardingCompleted,
            quickProfileCompleted: profile.metadata("quickProfile.completed", as: Bool.self) == true)
    }

    /// The anchors were saved before the prompt; this only skips the re-apply.
    private func keepAnchorsOnly() {
        feedback = "Anchors saved."
        pendingOffer = .nothing
    }

    private func loadDraftIfNeeded() {
        guard !didLoadDraft, let profile else { return }
        draft = ScheduleAnchorDraft.from(profile: profile)
        didLoadDraft = true
    }

    private func save() {
        guard draft.isValid, let profile else { return }
        draft.writeTo(profile: profile)
        do {
            try modelContext.save()
        } catch {
            feedback = "Save failed: \(error.localizedDescription)"
            return
        }
        // Offer the recorded template, or keeping the current blocks when no
        // template is recorded. With nothing seeded, just confirm the save.
        let offer = ScheduleTemplateApplier.anchorReapplyOffer(
            recorded: ScheduleTemplateApplier.lastApplied(profile: profile),
            hasSeededBlocks: hasSeededBlocks())
        if offer == .nothing {
            feedback = "Anchors saved."
        } else {
            pendingOffer = offer
            showReapplyPrompt = true
        }
    }

    private func reapply() {
        guard case .reapply(let template) = pendingOffer, let profile else { return }
        let anchors = SchedulePlanner.AnchorSet.from(profile: profile)
        do {
            try ScheduleTemplateApplier.apply(
                template,
                modelContext: modelContext,
                anchors: anchors
            )
            feedback = "Re-applied: \(template.displayName)"
        } catch {
            feedback = "Re-apply failed: \(error.localizedDescription)"
        }
        pendingOffer = .nothing
    }

    /// True when the schedule has seeded (non-custom, non-override) blocks.
    /// An empty or fully custom schedule gets no prompt, so the editor
    /// doesn't bug a user who built every block by hand.
    private func hasSeededBlocks() -> Bool {
        let descriptor = FetchDescriptor<ScheduleBlock>(
            predicate: #Predicate<ScheduleBlock> { $0.isCustom == false && $0.isOverride == false }
        )
        return modelContext.fetchCountOrZero(descriptor) > 0
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        ScheduleAnchorEditorView()
            .modelContainer(for: [UserProfile.self, ScheduleBlock.self], inMemory: true)
    }
}
#endif
