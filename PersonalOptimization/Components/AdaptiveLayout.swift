import SwiftUI

// Size-class layouts for the iPhone Duo. The outer display is compact width
// like any iPhone; the inner display is regular width, and folding resizes
// the running app. Every helper here keeps the same view tree in both size
// classes and only changes layout values, so folding never recreates a card
// (its @State, a running timer, an open sheet). The math lives in
// AdaptiveLayoutMetrics.swift.

// MARK: - Two columns

/// Two columns in regular width, one stacked column in compact width, with
/// the same children either way. Tag each child with `.adaptiveColumn(_:order:)`:
/// compact width stacks children by `order` (then position); regular width
/// puts each child in its column, keeping that sequence.
struct AdaptiveColumns<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    var spacing: CGFloat
    var columnSpacing: CGFloat
    var leadingFraction: CGFloat
    let content: Content

    init(spacing: CGFloat = Theme.Space.l,
         columnSpacing: CGFloat = Theme.Space.l,
         leadingFraction: CGFloat = 0.5,
         @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.columnSpacing = columnSpacing
        self.leadingFraction = leadingFraction
        self.content = content()
    }

    var body: some View {
        AdaptiveColumnsLayout(twoColumns: sizeClass == .regular,
                              spacing: spacing,
                              columnSpacing: columnSpacing,
                              leadingFraction: leadingFraction) {
            content
        }
    }
}

extension View {
    /// Places this view in AdaptiveColumns: its column in regular width and
    /// its position (`order`, lower first) when stacked in compact width.
    func adaptiveColumn(_ column: AdaptiveColumn, order: Int = 0) -> some View {
        layoutValue(key: AdaptiveColumnKey.self, value: AdaptiveColumnsPlan.Item(column: column, order: order))
    }
}

private struct AdaptiveColumnKey: LayoutValueKey {
    static let defaultValue = AdaptiveColumnsPlan.Item(column: .leading)
}

/// One layout type in both size classes (never an if/else between stacks),
/// so SwiftUI keeps every child's identity when the width class changes.
struct AdaptiveColumnsLayout: Layout {
    var twoColumns: Bool
    var spacing: CGFloat
    var columnSpacing: CGFloat
    var leadingFraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // An unspecified or unbounded width (an ideal-size query) falls back
        // to the children's ideal width; a vertical ScrollView proposes its own.
        let proposed = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        return plan(width: proposed ?? idealWidth(subviews), subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = plan(width: bounds.width, subviews: subviews)
        for index in subviews.indices {
            let frame = plan.frames[index]
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                  anchor: .topLeading,
                                  proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func plan(width: CGFloat, subviews: Subviews) -> AdaptiveColumnsPlan {
        AdaptiveColumnsPlan.make(items: subviews.map { $0[AdaptiveColumnKey.self] },
                                 width: width,
                                 twoColumns: twoColumns,
                                 spacing: spacing,
                                 columnSpacing: columnSpacing,
                                 leadingFraction: leadingFraction) { index, columnWidth in
            subviews[index].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
        }
    }

    /// Used only when the parent proposes no finite width.
    private func idealWidth(_ subviews: Subviews) -> CGFloat {
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return twoColumns ? widest * 2 + columnSpacing : widest
    }
}

// MARK: - Readable width

extension View {
    /// Holds a ScrollView, List or Form's content to `maxWidth`, centered, in
    /// regular width by adding safe-area padding on both sides. The scroll
    /// view and its background still fill the screen, and nothing changes in
    /// compact width. Apply it to the scroll container, inside its
    /// NavigationStack, so the navigation bar keeps the full width.
    func readableWidth(_ maxWidth: CGFloat = AdaptiveLayoutMetrics.readableWidth) -> some View {
        modifier(ReadableWidthModifier(maxWidth: maxWidth))
    }
}

private struct ReadableWidthModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var containerWidth: CGFloat = 0
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.horizontal, AdaptiveLayoutMetrics.readableInset(containerWidth: containerWidth,
                                                                             maxContentWidth: maxWidth,
                                                                             isRegular: sizeClass == .regular))
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                containerWidth = width
            }
    }
}

// MARK: - Tile grid

/// A grid of tiles: two columns in compact width (the phone layout), three to
/// five in regular width depending on the space. Only the column count
/// changes, so tiles keep their identity when the device folds.
struct AdaptiveTileGrid<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 0
    var spacing: CGFloat
    var minimumTileWidth: CGFloat
    let content: Content

    init(spacing: CGFloat = Theme.Space.m,
         minimumTileWidth: CGFloat = AdaptiveLayoutMetrics.minimumTileWidth,
         @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.minimumTileWidth = minimumTileWidth
        self.content = content()
    }

    var body: some View {
        let count = AdaptiveLayoutMetrics.tileColumns(width: width, isRegular: sizeClass == .regular,
                                                      minimumTileWidth: minimumTileWidth, spacing: spacing)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: count),
                  spacing: spacing) {
            content
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            width = newWidth
        }
    }
}

// MARK: - Charts

extension View {
    /// The phone's fixed chart height in compact width; in regular width a
    /// height that follows the chart's width, so a wide chart is not a flat
    /// strip. See AdaptiveLayoutMetrics.chartHeight.
    func adaptiveChartHeight(_ compactHeight: CGFloat,
                             aspectRatio: CGFloat = 2.4,
                             maxHeight: CGFloat = 320) -> some View {
        modifier(AdaptiveChartHeightModifier(compactHeight: compactHeight, aspectRatio: aspectRatio,
                                             maxHeight: maxHeight))
    }
}

private struct AdaptiveChartHeightModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 0
    let compactHeight: CGFloat
    let aspectRatio: CGFloat
    let maxHeight: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(height: AdaptiveLayoutMetrics.chartHeight(width: width, compactHeight: compactHeight,
                                                             isRegular: sizeClass == .regular,
                                                             aspectRatio: aspectRatio, maxHeight: maxHeight))
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                width = newWidth
            }
    }
}

#Preview("Adaptive columns") {
    ScrollView {
        AdaptiveColumns {
            DojoCard { Text("Workout") }.adaptiveColumn(.leading, order: 1)
            DojoCard { Text("Nutrition") }.adaptiveColumn(.trailing, order: 0)
            DojoCard { Text("Plan") }.adaptiveColumn(.leading, order: 2)
        }
        .padding()
        AdaptiveTileGrid {
            ForEach(0..<6, id: \.self) { index in
                DojoCard { Text("Tile \(index)") }
            }
        }
        .padding()
    }
    .readableWidth()
    .dojoBackground()
}
