import SwiftUI

/// A Today section folded behind one header card. The header is a single
/// button (so `today.trainingPlan` and friends stay one tappable element);
/// the content cards follow it when expanded. The content is built only
/// when expanded, as DisclosureGroup did: a folded section runs none of its
/// cards' fetches on Today's renders.
struct TodayDisclosureSection<Header: View, Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isExpanded: Bool
    let identifier: String
    let header: Header
    let content: () -> Content

    init(isExpanded: Binding<Bool>,
         identifier: String,
         @ViewBuilder header: () -> Header,
         @ViewBuilder content: @escaping () -> Content) {
        _isExpanded = isExpanded
        self.identifier = identifier
        self.header = header()
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: Theme.Space.m) {
                    header
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tint)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .padding(Theme.Space.m)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .dojoCardSurface()
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(isExpanded ? "Hides the details" : "Shows the details")

            if isExpanded {
                content()
            }
        }
    }
}
