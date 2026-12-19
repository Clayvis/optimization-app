import SwiftUI
import SwiftData

/// CoachInsightCard sits below the master metric on TodayView. Identity-framed copy,
/// minimum friction, low-affordance refresh.
@MainActor
struct CoachInsightCard: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @Query(sort: [SortDescriptor(\CoachInsight.generatedAt, order: .reverse)])
    private var insights: [CoachInsight]
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var apiKeyMissing = false
    /// The insight whose detail sheet is open. Bound to the model so the
    /// sheet can never open blank.
    @State private var detailInsight: CoachInsight?
    @State private var refreshCount = 0
    @State private var viewVisibleSince: Date?
    /// True while the card is on screen (scroll visibility).
    @State private var onScreen = false
    @State private var feedbackTrigger = 0
    /// Consent to send data to Anthropic (AIConsent). Read through AppStorage
    /// so a change in Settings or on the consent sheet redraws the card.
    @AppStorage(AIConsent.grantedVersionKey) private var consentVersion = 0
    @State private var showingConsent = false

    private var profile: UserProfile? { profiles.first }
    private var aiConsentGranted: Bool { consentVersion >= AIConsent.currentVersion }
    private var latest: CoachInsight? { insights.first }

    var body: some View {
        // A container, not a Button: a Button label is one accessibility
        // element, so VoiceOver could not reach the refresh and feedback
        // buttons inside. Tapping the card keeps its old behavior; VoiceOver
        // gets the same through the insight text and the consent prompt.
        cardBody
            .contentShape(Rectangle())
            .onTapGesture { cardTapped() }
            .accessibilityElement(children: .contain)
            .onAppear {
                // Re-check key status whenever the card appears so a Settings-side
                // change is reflected without restart.
                apiKeyMissing = !keychainHasApiKey()
                // No call before consent: the card shows a calm prompt instead.
                if !apiKeyMissing, aiConsentGranted, onScreen {
                    Task { await loadIfNeeded() }
                }
            }
            // Today builds every card in one stack, so appearing is not being
            // seen: the daily insight loads, and is marked viewed, only once the
            // card is actually on screen.
            .onScrollVisibilityChange(threshold: 0.3) { visible in
                onScreen = visible
                if visible {
                    startVisibilityTimer()
                    if !apiKeyMissing, aiConsentGranted { Task { await loadIfNeeded() } }
                } else {
                    viewVisibleSince = nil
                }
            }
            .sheet(item: $detailInsight, onDismiss: {
                // Treat closing the detail sheet as a "dismissed" signal, but only
                // when the user hasn't already given a stronger signal.
                if let latest, latest.userInteraction.precedence < CoachInsightInteraction.dismissed.precedence {
                    latest.userInteraction = .dismissed
                    modelContext.saveOrLog()
                }
            }) { insight in
                CoachInsightDetailSheet(insight: insight)
            }
            .sheet(isPresented: $showingConsent) {
                AIConsentSheet {
                    Task { await loadIfNeeded() }
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: refreshCount)
            .sensoryFeedback(.selection, trigger: feedbackTrigger)
            .onDisappear {
                viewVisibleSince = nil
                onScreen = false
            }
    }

    /// API key entry lives in Settings only. The card stays passive when the
    /// key is missing (no sheet from here). With an insight, opens its detail
    /// sheet; without consent, opens the consent sheet.
    private func cardTapped() {
        if !apiKeyMissing, let latest {
            detailInsight = latest
        } else if !apiKeyMissing, !aiConsentGranted {
            showingConsent = true
        }
    }

    @ViewBuilder
    private func feedbackButtons(for insight: CoachInsight) -> some View {
        let current = insight.userInteraction
        HStack(spacing: 12) {
            Button {
                record(.markedHelpful, on: insight)
            } label: {
                Image(systemName: current == .markedHelpful ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .font(.subheadline)
                    .foregroundStyle(current == .markedHelpful ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark insight helpful")

            Button {
                record(.markedUnhelpful, on: insight)
            } label: {
                Image(systemName: current == .markedUnhelpful ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(.subheadline)
                    .foregroundStyle(current == .markedUnhelpful ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark insight unhelpful")
        }
    }

    private func record(_ interaction: CoachInsightInteraction, on insight: CoachInsight) {
        // Toggle off if same button tapped twice; otherwise overwrite.
        if insight.userInteraction == interaction {
            insight.userInteraction = .viewed
        } else {
            insight.userInteraction = interaction
        }
        modelContext.saveOrLog()
        feedbackTrigger &+= 1
    }

    /// Starts a 1.5s window. If the card stays on screen the full duration,
    /// auto-mark `.viewed` (only if the row is currently `.ignored`, so we
    /// never demote a stronger signal).
    private func startVisibilityTimer() {
        viewVisibleSince = Date()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)  // MARK: try? justified - best-effort; failure logged inside the called function.
            guard let started = viewVisibleSince,
                  Date().timeIntervalSince(started) >= 1.5,
                  let latest else { return }
            if latest.userInteraction == .ignored {
                latest.userInteraction = .viewed
                modelContext.saveOrLog()
            }
        }
    }

    private func keychainHasApiKey() -> Bool {
        do {
            let key = try KeychainService.shared.getApiKey()
            return !key.isEmpty
        } catch {
            return false
        }
    }

    @ViewBuilder
    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "brain.head.profile")
                    .foregroundStyle(.tint)
                Text("COACH")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    if aiConsentGranted {
                        Task { await refresh() }
                    } else {
                        showingConsent = true
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline)
                        .rotationEffect(loading ? .degrees(360) : .zero)
                        .animation(loading ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: loading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Refresh coach insight")
                .disabled(loading || apiKeyMissing)
            }

            if apiKeyMissing {
                Text("Optional: add your Anthropic API key in Settings for a daily Coach note. Everything else works without it.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let latest {
                Text(latest.insightText)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Shows the insight details")
                    .accessibilityAction { detailInsight = latest }
                HStack(spacing: 8) {
                    Text(timeAgo(latest.generatedAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    feedbackButtons(for: latest)
                }
            } else if loading {
                ProgressView()
                    .controlSize(.small)
            } else if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } else if !aiConsentGranted {
                consentPrompt
            } else {
                Text("Today's insight is on the way.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    /// Shown instead of calling the API until the user allows sharing.
    private var consentPrompt: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Coach writes a daily insight from your health and training data. It sends that data to Anthropic only after you allow it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Review and allow")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { showingConsent = true }
        .accessibilityIdentifier("coach.consentPrompt")
    }

    private func loadIfNeeded(force: Bool = false) async {
        guard !loading, AIConsent.isGranted() else { return }
        loading = true
        defer { loading = false }
        let service = CoachService(modelContext: modelContext)
        do {
            _ = try await (force ? service.refresh() : service.todayInsight())
            errorMessage = nil
        } catch CoachServiceError.missingAPIKey {
            apiKeyMissing = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refresh() async {
        await loadIfNeeded(force: true)
        refreshCount &+= 1
    }

    private func timeAgo(_ date: Date) -> String {
        let interval = Date().timeIntervalSince(date)
        if interval < 60 { return "just now" }
        if interval < 3600 { return "\(Int(interval / 60))m ago" }
        if interval < 86400 { return "\(Int(interval / 3600))h ago" }
        return "\(Int(interval / 86400))d ago"
    }
}

private struct CoachInsightDetailSheet: View {
    let insight: CoachInsight
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(insight.insightText)
                        .font(.title3)
                        .foregroundStyle(.primary)

                    Divider()

                    Text("CONTEXT")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(insight.contextSummary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Divider()

                    HStack {
                        Text("Tokens used: \(insight.tokenUsage)")
                        Spacer()
                        Text("Refreshes today: \(insight.refreshCount)")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Text("Coach insights are general wellness information, not medical advice. Check with your doctor before making medical decisions.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("coach.medicalNote")
                }
                .padding()
            }
            .navigationTitle("Coach")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct APIKeyEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]
    @State private var apiKey: String = ""
    @State private var error: String?
    let onSaved: (String) -> Void

    private var iCloudSync: Bool {
        profiles.first?.apiKeyICloudSync ?? true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Anthropic API key") {
                    SecureField("sk-ant-...", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(.red)
                    }
                }
                Section {
                    Text(iCloudSync
                        ? "Stored in iOS Keychain and synced via iCloud Keychain to your other Apple devices."
                        : "Stored in iOS Keychain on this device only. Never synced.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("API key")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                    }
                    .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        let trimmed = apiKey.trimmingCharacters(in: .whitespaces)
        do {
            try KeychainService.shared.setApiKey(trimmed, iCloudSync: iCloudSync)
            onSaved(trimmed)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
