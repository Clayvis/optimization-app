import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import os

/// Biomarker dashboard: PhenoAge crest, latest-draw summary, rule-based
/// patterns, and per-category marker list. Entry points for manual draws,
/// PDF parsing, and reference-format JSON import.
struct BiomarkersView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\LabDraw.date, order: .reverse)]) private var draws: [LabDraw]
    @Query private var profiles: [UserProfile]

    @State private var showEditor = false
    @State private var editorPrefill: ParsedLabReport?
    /// What the one file importer is open for. Two `.fileImporter`
    /// modifiers on one view meant only the last worked, so "Parse lab PDF"
    /// did nothing.
    @State private var showImporter = false
    @State private var importKind: ImportKind = .pdf
    @State private var importError: String?
    @State private var importBusy = false
    @State private var interpretation: String?
    @State private var interpretBusy = false
    @State private var interpretError: String?
    /// The missing-key note is an optional setup step, shown calmly.
    @State private var interpretNeedsKey = false
    @State private var showingConsent = false

    private enum ImportKind {
        case pdf, json
        var contentTypes: [UTType] { self == .pdf ? [.pdf] : [.json] }
    }

    private var profile: UserProfile? { profiles.first }
    private var sex: String { BiomarkerCatalog.referenceSex(for: profile?.sex) }
    private var latest: LabDraw? { draws.first }
    var embedded: Bool = false

    @ViewBuilder
    var body: some View {
        if embedded {
            screen
        } else {
            NavigationStack { screen }
        }
    }

    private var screen: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    if let latest {
                        phenoAgeCard(for: latest)
                        summaryRow(for: latest)
                        medicalNote
                        patternsCard(for: latest)
                        interpretationCard(for: latest)
                        categorySections(for: latest)
                        historyCard
                    } else {
                        emptyState
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, Theme.Space.xxl)
        }
        .dojoBackground()
        .navigationTitle(SkinWord.screenLabs.text)
        .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            editorPrefill = nil
                            showEditor = true
                        } label: {
                            Label("Enter values", systemImage: "square.and.pencil")
                        }
                        Button {
                            importKind = .pdf
                            showImporter = true
                        } label: {
                            Label("Parse lab PDF", systemImage: "doc.viewfinder")
                        }
                        Button {
                            importKind = .json
                            showImporter = true
                        } label: {
                            Label("Import JSON export", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(Theme.kurenai)
                    }
                    .accessibilityLabel("Add lab draw")
                }
        }
        .sheet(isPresented: $showEditor) {
                LabDrawEditorView(prefill: editorPrefill, sex: sex)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: importKind.contentTypes) { result in
                switch importKind {
                case .pdf: handlePDF(result)
                case .json: handleJSON(result)
                }
        }
        // A new or changed latest draw makes the AI read stale: clear it so
        // the card offers a fresh read of the draw on screen.
        .onChange(of: latest?.persistentModelID) { _, _ in clearInterpretation() }
        .onChange(of: latest?.values) { _, _ in clearInterpretation() }
        .overlay {
                if importBusy {
                    ProgressView("Parsing…")
                        .padding(Theme.Space.xl)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.inkRaised))
                }
        }
        .sheet(isPresented: $showingConsent) {
            AIConsentSheet {
                Task { await runInterpretation() }
            }
        }
        .alert("Import failed", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    // MARK: - PhenoAge

    @ViewBuilder
    private func phenoAgeCard(for draw: LabDraw) -> some View {
        let chrono = profile.flatMap { PhenoAgeCalculator.chronologicalAge(dob: $0.dob, asOf: draw.date) }
        let pheno = chrono.flatMap { PhenoAgeCalculator.phenoAge(values: draw.values, chronologicalAge: $0) }

        DojoCard(accent: Theme.kurenai) {
            HStack(spacing: Theme.Space.xl) {
                CrestRing(progress: ringProgress(pheno: pheno, chrono: chrono)) {
                    VStack(spacing: 0) {
                        if let pheno {
                            Text(String(format: "%.1f", pheno))
                                .font(Theme.numeral(24))
                                .foregroundStyle(Theme.textPrimary)
                            Text("est. bio age")
                                .font(.caption2)
                                .foregroundStyle(Theme.textSecondary)
                        } else {
                            Image(systemName: "questionmark")
                                .font(.title3)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                .frame(width: 96, height: 96)

                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionEyebrow(title: "PhenoAge estimate")
                    if let pheno, let chrono {
                        let delta = pheno - chrono
                        Text(deltaLabel(delta))
                            .font(.headline)
                            .foregroundStyle(delta <= 0 ? Theme.matcha : Theme.kin)
                        Text("Chronological: \(String(format: "%.1f", chrono))")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                        Text("Estimated with the Levine 2018 PhenoAge method. An estimate, not a diagnosis.")
                            .font(.caption2)
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        let missing = PhenoAgeCalculator.missingMarkers(in: draw.values)
                        if !missing.isEmpty {
                            Text("Needs \(missing.count) more marker\(missing.count == 1 ? "" : "s")")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                            Text(missing.compactMap { BiomarkerCatalog.all[$0]?.name }.joined(separator: ", "))
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(2)
                        } else if chrono == nil {
                            // All nine markers are in; the age is what's missing
                            // (no date of birth, or one after the draw date).
                            Text("Add your date of birth in Settings")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                            Text("PhenoAge compares your markers with your age on the draw date.")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("Couldn't be calculated")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                            Text("These values fall outside the range the PhenoAge formula handles. Check them against your report.")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .accessibilityLabel("Estimated biological age card")
    }

    /// App Review 1.4.1: remind the user to check with a doctor.
    private var medicalNote: some View {
        Label("Ranges, flags and the PhenoAge estimate are for information, not diagnosis. Check with your doctor before making medical decisions.",
              systemImage: "stethoscope")
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("labs.medicalNote")
    }

    private func ringProgress(pheno: Double?, chrono: Double?) -> Double {
        guard let pheno, let chrono, chrono > 0 else { return 0 }
        // Full ring at 10 years younger; empty at 10 years older.
        return min(1, max(0, (chrono - pheno + 10) / 20))
    }

    private func deltaLabel(_ delta: Double) -> String {
        if abs(delta) < 0.05 { return "Matching your age" }
        let years = String(format: "%.1f", abs(delta))
        return delta < 0 ? "\(years) years younger" : "\(years) years older"
    }

    // MARK: - Summary

    @ViewBuilder
    private func summaryRow(for draw: LabDraw) -> some View {
        let summary = BiomarkerInsights.summarize(values: draw.values)
        HStack(spacing: Theme.Space.s) {
            StatChip(systemImage: "checkmark.seal.fill", text: "\(summary.optimal) optimal", tint: Theme.matcha)
            StatChip(systemImage: "minus.circle", text: "\(summary.suboptimal) sub", tint: Theme.kin)
            StatChip(systemImage: "exclamationmark.triangle.fill", text: "\(summary.outOfRange) flagged", tint: Theme.kurenai)
            Spacer()
            Text(draw.date, format: LabDrawStore.dayFormat)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - Patterns

    @ViewBuilder
    private func patternsCard(for draw: LabDraw) -> some View {
        let patterns = BiomarkerInsights.detectPatterns(values: draw.values, sex: sex)
        if !patterns.isEmpty {
            DojoCard(accent: Theme.kin) {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    SectionEyebrow(title: "Signals", tint: Theme.kin)
                    ForEach(patterns) { pattern in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pattern.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Text(pattern.detail)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - AI interpretation (opt-in)

    @ViewBuilder
    private func interpretationCard(for draw: LabDraw) -> some View {
        DojoCard(accent: Theme.murasaki) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                HStack {
                    SectionEyebrow(title: "AI Read", tint: Theme.murasaki)
                    Spacer()
                    if interpretation != nil {
                        Button {
                            requestInterpretation()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .accessibilityLabel("Regenerate interpretation")
                    }
                }

                if let interpretation {
                    Text(interpretation)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("AI-generated. Not medical advice; review it with your doctor.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                } else if interpretBusy {
                    HStack(spacing: Theme.Space.s) {
                        ProgressView().controlSize(.small)
                        Text("Reading your panel…")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    Text("Get a longevity-focused read of this draw from Claude. Sends this draw's marker names, values, units, ranges and flags, your PhenoAge estimate, sex and age to Anthropic with your API key; counts against today's token budget. Your PDF, notes and name are not sent.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    Button("Interpret this draw") {
                        requestInterpretation()
                    }
                    .buttonStyle(BladeButtonStyle())
                }

                if let interpretError {
                    Text(interpretError)
                        .font(.caption)
                        .foregroundStyle(interpretNeedsKey ? Theme.textSecondary : Theme.kurenai)
                }
            }
        }
    }

    private func clearInterpretation() {
        interpretation = nil
        interpretError = nil
        interpretNeedsKey = false
    }

    /// Asks for consent the first time, then interprets.
    private func requestInterpretation() {
        if AIConsent.isGranted() {
            Task { await runInterpretation() }
        } else {
            showingConsent = true
        }
    }

    private func runInterpretation() async {
        guard let profile else { return }
        interpretError = nil
        interpretNeedsKey = false
        interpretBusy = true
        defer { interpretBusy = false }
        do {
            interpretation = try await LabInterpretationService(modelContext: modelContext)
                .interpretLatest(profile: profile)
        } catch LabInterpretationError.missingAPIKey {
            interpretNeedsKey = true
            interpretError = LabInterpretationError.missingAPIKey.localizedDescription
        } catch {
            interpretError = error.localizedDescription
        }
    }

    // MARK: - Categories

    @ViewBuilder
    private func categorySections(for draw: LabDraw) -> some View {
        ForEach(BiomarkerCatalog.categoryOrder, id: \.self) { category in
            let ids = BiomarkerCatalog.ids(inCategory: category, sex: sex)
                .filter { draw.values[$0] != nil }
            if !ids.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionEyebrow(title: category)
                    DojoCard(padding: Theme.Space.s) {
                        VStack(spacing: 0) {
                            ForEach(ids, id: \.self) { id in
                                markerRow(id: id, draw: draw)
                                if id != ids.last {
                                    Divider().overlay(Theme.hairline)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func markerRow(id: String, draw: LabDraw) -> some View {
        if let def = BiomarkerCatalog.all[id], let value = draw.values[id] {
            NavigationLink {
                MarkerDetailView(markerID: id)
            } label: {
                HStack {
                    flagDot(BiomarkerCatalog.evaluate(id, value: value))
                    Text(def.name)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if let trend = BiomarkerInsights.trendPercent(markerID: id, draws: draws) {
                        Text(trend > 0 ? "↑" : (trend < 0 ? "↓" : "→"))
                            .font(.caption)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Text(valueLabel(value))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                    Text(def.unit)
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(.vertical, Theme.Space.s)
                .padding(.horizontal, Theme.Space.s)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(def.name): \(valueLabel(value)) \(def.unit)")
        }
    }

    private func flagDot(_ flag: BiomarkerFlag) -> some View {
        Circle()
            .fill(flagColor(flag))
            .frame(width: 8, height: 8)
            .accessibilityLabel(flag.displayLabel)
    }

    private func flagColor(_ flag: BiomarkerFlag) -> Color {
        switch flag {
        case .optimal: return Theme.matcha
        case .warning: return Theme.kin
        case .high: return Theme.kurenai
        case .low: return Theme.ai
        case .none: return Theme.textTertiary
        }
    }

    private func valueLabel(_ v: Double) -> String {
        if v == v.rounded() { return String(Int(v)) }
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    // MARK: - History

    @ViewBuilder
    private var historyCard: some View {
        if draws.count > 1 {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionEyebrow(title: "Past draws")
                DojoCard(padding: Theme.Space.s) {
                    VStack(spacing: 0) {
                        ForEach(draws.dropFirst()) { draw in
                            HStack {
                                Text(draw.date, format: LabDrawStore.dayFormat)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text("\(draw.values.count) markers")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .padding(Theme.Space.s)
                            if draw.persistentModelID != draws.last?.persistentModelID {
                                Divider().overlay(Theme.hairline)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        DojoCard {
            VStack(spacing: Theme.Space.m) {
                Image(systemName: "testtube.2")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.kurenai)
                Text("No lab draws yet")
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text("Add blood work by entering values, parsing a lab PDF, or importing a JSON export. PhenoAge unlocks once the nine required markers are present.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("Enter first draw") {
                    editorPrefill = nil
                    showEditor = true
                }
                .buttonStyle(BladeButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Space.l)
        }
        .padding(.top, Theme.Space.xxl)
    }

    // MARK: - Import handling

    private func handlePDF(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let url):
            importBusy = true
            let sex = self.sex
            Task {
                defer { importBusy = false }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let report = try await BiomarkerPDFParser.shared.parse(pdfAt: url, sex: sex)
                    if report.values.isEmpty {
                        importError = "No biomarkers recognized in \(url.lastPathComponent)."
                    } else {
                        editorPrefill = report
                        showEditor = true
                    }
                } catch {
                    importError = error.localizedDescription
                }
            }
        }
    }

    private func handleJSON(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let url):
            do {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                let count = try LabDrawStore.importReferenceJSON(data, modelContext: modelContext)
                Logger.parser.info("Imported \(count, privacy: .public) draws from JSON")
            } catch {
                importError = error.localizedDescription
            }
        }
    }
}

#Preview {
    BiomarkersView()
        .modelContainer(biomarkerPreviewContainer)
}

@MainActor
private let biomarkerPreviewContainer: ModelContainer = {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    let ctx = container.mainContext
    let profile = UserProfile(name: "Clay", dob: Calendar.current.date(byAdding: .year, value: -31, to: Date()) ?? .distantPast)
    profile.onboardingCompleted = true
    ctx.insert(profile)
    _ = try? LabDrawStore.upsert(  // MARK: try? justified - preview seed only.
        date: Date(),
        values: [
            "glucose": 100, "hemoglobin": 14.6, "hematocrit": 43.3, "rbc": 4.93,
            "wbc": 5.10, "mcv": 88.0, "rdw": 13.9, "platelets": 228,
            "lymphocyte_pct": 37.2, "albumin": 4.6, "alt": 17, "ast": 22,
            "alk_phos": 56, "creatinine": 1.15, "tsh": 0.425, "magnesium": 1.7
        ],
        notes: "Preview draw",
        modelContext: ctx
    )
    return container
}()
