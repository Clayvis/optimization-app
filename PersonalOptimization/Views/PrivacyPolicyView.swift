import SwiftUI

/// The privacy policy as bundled with the app (docs/PRIVACY_POLICY.md, copied
/// into the app bundle as a resource). Settings > Data and about > About opens it when
/// `AppLinks.privacyPolicy` is empty, so the policy is always reachable
/// in the app, even offline.
struct PrivacyPolicyView: View {
    enum Block: Hashable {
        case title(String)
        case heading(String)
        case bullet(String)
        case paragraph(String)
    }

    nonisolated static let resourceName = "PRIVACY_POLICY"

    private let blocks: [Block]

    init(text: String? = PrivacyPolicyView.bundledText()) {
        blocks = Self.parse(text ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if blocks.isEmpty {
                    Text("The privacy policy could not be loaded.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    row(block)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Privacy policy")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("about.privacyPolicyText")
    }

    @ViewBuilder
    private func row(_ block: Block) -> some View {
        switch block {
        case .title(let text):
            Text(text).font(.title2.weight(.bold))
        case .heading(let text):
            Text(text).font(.headline).padding(.top, 8)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                Text(Self.inline(text))
            }
            .font(.subheadline)
        case .paragraph(let text):
            Text(Self.inline(text)).font(.subheadline)
        }
    }

    /// The bundled policy text, or nil when the resource is missing.
    nonisolated static func bundledText(bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: resourceName, withExtension: "md") else { return nil }
        // MARK: try? justified - an unreadable resource shows the "could not be loaded" line instead.
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Splits the small Markdown subset the policy uses: `#` title, `##`
    /// headings, `- ` bullets and paragraphs (consecutive lines joined).
    nonisolated static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph = []
            }
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("## ") {
                flush()
                blocks.append(.heading(String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                flush()
                blocks.append(.title(String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") {
                flush()
                blocks.append(.bullet(String(line.dropFirst(2))))
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }

    /// Inline Markdown (bold, links) when it parses; plain text otherwise.
    private nonisolated static func inline(_ text: String) -> AttributedString {
        // MARK: try? justified - malformed inline Markdown falls back to the plain text.
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}

#Preview {
    NavigationStack {
        PrivacyPolicyView(text: """
        # Optimization Privacy Policy

        Plain-language summary.

        ## Apple Health

        - Reads sleep and heart rate.
        """)
    }
}
