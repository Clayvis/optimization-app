import Foundation

/// The column a view takes when the width is regular (the iPhone Duo's inner
/// display). In compact width every view stacks in one column.
enum AdaptiveColumn: Sendable, Equatable {
    case leading
    case trailing
}

/// Pure geometry behind the size-class layouts in AdaptiveLayout.swift.
/// Foundation only, so it is unit-tested and checked on macOS without SwiftUI.
/// Nothing here reads the device or the screen: every input is the width the
/// view was given and its size class, as Apple asks for the iPhone Duo.
enum AdaptiveLayoutMetrics {
    /// Widest comfortable column for lists and forms, close to the system's
    /// readable content width at the default text size.
    static let readableWidth: CGFloat = 720
    /// Card hubs and two-column screens (Today, Train, Dojo) use more of a
    /// wide display before their content is held to the center.
    static let wideReadableWidth: CGFloat = 1100
    /// Smallest tile width before an adaptive grid drops a column.
    static let minimumTileWidth: CGFloat = 170

    /// Extra inset on each side that keeps content at most `maxContentWidth`
    /// wide. Zero in compact width, so phone layouts are unchanged.
    static func readableInset(containerWidth: CGFloat, maxContentWidth: CGFloat, isRegular: Bool) -> CGFloat {
        guard isRegular, containerWidth.isFinite, maxContentWidth > 0, containerWidth > maxContentWidth else {
            return 0
        }
        return ((containerWidth - maxContentWidth) / 2).rounded(.down)
    }

    /// Chart height: the fixed phone height in compact width; in regular
    /// width a height that follows the chart's width (width / aspectRatio),
    /// never shorter than the phone height and never taller than `maxHeight`.
    static func chartHeight(width: CGFloat,
                            compactHeight: CGFloat,
                            isRegular: Bool,
                            aspectRatio: CGFloat = 2.4,
                            maxHeight: CGFloat = 320) -> CGFloat {
        guard isRegular, width.isFinite, width > 0, aspectRatio > 0 else { return compactHeight }
        let fitted = (width / aspectRatio).rounded()
        return min(max(fitted, compactHeight), max(compactHeight, maxHeight))
    }

    /// Tile grid columns: two in compact width (the phone layout); in regular
    /// width as many tiles of at least `minimumTileWidth` as fit, kept within
    /// `regularRange` (3 to 5).
    static func tileColumns(width: CGFloat,
                            isRegular: Bool,
                            minimumTileWidth: CGFloat = minimumTileWidth,
                            spacing: CGFloat = 12,
                            compactColumns: Int = 2,
                            regularRange: ClosedRange<Int> = 3...5) -> Int {
        guard isRegular else { return max(1, compactColumns) }
        guard width.isFinite, width > 0, minimumTileWidth > 0 else { return regularRange.lowerBound }
        let fit = Int(((width + max(0, spacing)) / (minimumTileWidth + max(0, spacing))).rounded(.down))
        return min(max(fit, regularRange.lowerBound), regularRange.upperBound)
    }
}

/// Frames for the children of AdaptiveColumns. Children are visited by
/// `order`, then by their position. In one column (compact) they stack in
/// that sequence at full width; in two columns each child goes to its own
/// column, keeping the sequence within the column. Children with zero height
/// (a card with nothing to show) take no spacing.
struct AdaptiveColumnsPlan {
    struct Item: Equatable, Sendable {
        var column: AdaptiveColumn
        var order: Int

        init(column: AdaptiveColumn, order: Int = 0) {
            self.column = column
            self.order = order
        }
    }

    /// One frame per item, in the items' original positions, relative to the
    /// container's top-leading corner.
    var frames: [CGRect]
    var size: CGSize

    /// - Parameters:
    ///   - leadingFraction: share of the width (after the gap) given to the
    ///     leading column, clamped to 0.2...0.8.
    ///   - height: the item's height when given the column width.
    static func make(items: [Item],
                     width: CGFloat,
                     twoColumns: Bool,
                     spacing: CGFloat,
                     columnSpacing: CGFloat,
                     leadingFraction: CGFloat = 0.5,
                     height: (_ index: Int, _ width: CGFloat) -> CGFloat) -> AdaptiveColumnsPlan {
        let width = width.isFinite ? max(0, width) : 0
        let sequence = items.indices.sorted { lhs, rhs in
            (items[lhs].order, lhs) < (items[rhs].order, rhs)
        }
        var frames = Array(repeating: CGRect.zero, count: items.count)

        func stack(_ indices: [Int], x: CGFloat, columnWidth: CGFloat) -> CGFloat {
            var y: CGFloat = 0
            var placedVisible = false
            for index in indices {
                let measured = height(index, columnWidth)
                let itemHeight = measured.isFinite ? max(0, measured) : 0
                if itemHeight > 0 && placedVisible { y += spacing }
                frames[index] = CGRect(x: x, y: y, width: columnWidth, height: itemHeight)
                if itemHeight > 0 {
                    y += itemHeight
                    placedVisible = true
                }
            }
            return y
        }

        guard twoColumns else {
            let total = stack(sequence, x: 0, columnWidth: width)
            return AdaptiveColumnsPlan(frames: frames, size: CGSize(width: width, height: total))
        }

        let fraction = min(max(leadingFraction.isFinite ? leadingFraction : 0.5, 0.2), 0.8)
        let usable = max(0, width - max(0, columnSpacing))
        let leadingWidth = (usable * fraction).rounded(.down)
        let trailingWidth = usable - leadingWidth
        let leading = stack(sequence.filter { items[$0].column == .leading }, x: 0, columnWidth: leadingWidth)
        let trailing = stack(sequence.filter { items[$0].column == .trailing },
                             x: leadingWidth + max(0, columnSpacing), columnWidth: trailingWidth)
        return AdaptiveColumnsPlan(frames: frames, size: CGSize(width: width, height: max(leading, trailing)))
    }
}

/// A row-major grid of equal squares fitted to a width, newest column last
/// (Journey's year heat map). Keeps every column it can at a readable cell
/// size; when even the tight spacing cannot fit them all, it keeps the most
/// recent columns so today stays on screen.
struct FittedSquareGrid: Equatable, Sendable {
    var columns: Int
    var cellSize: CGFloat
    var spacing: CGFloat

    var width: CGFloat {
        CGFloat(columns) * cellSize + CGFloat(max(0, columns - 1)) * spacing
    }

    /// - Parameters:
    ///   - preferredSpacing: gap used while cells stay at least `comfortableCell`.
    ///   - tightSpacing: gap used on narrow widths.
    ///   - minCell: smallest cell drawn; narrower widths drop old columns.
    ///   - maxCell: largest cell, so a wide display does not draw huge squares.
    static func fit(availableWidth: CGFloat,
                    maxColumns: Int,
                    preferredSpacing: CGFloat = 2,
                    tightSpacing: CGFloat = 1,
                    comfortableCell: CGFloat = 5,
                    minCell: CGFloat = 4,
                    maxCell: CGFloat = 12) -> FittedSquareGrid {
        let maxColumns = max(1, maxColumns)
        let width = availableWidth.isFinite ? max(0, availableWidth) : 0

        func cell(_ columns: Int, _ spacing: CGFloat) -> CGFloat {
            (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        }
        // Quarter points: the squares never add up to more than the width.
        func snapped(_ value: CGFloat) -> CGFloat {
            min(maxCell, (value * 4).rounded(.down) / 4)
        }

        let preferred = cell(maxColumns, preferredSpacing)
        if preferred >= comfortableCell {
            return FittedSquareGrid(columns: maxColumns, cellSize: snapped(preferred), spacing: preferredSpacing)
        }
        let tight = cell(maxColumns, tightSpacing)
        if tight >= minCell {
            return FittedSquareGrid(columns: maxColumns, cellSize: snapped(tight), spacing: tightSpacing)
        }
        let fitting = Int(((width + tightSpacing) / (minCell + tightSpacing)).rounded(.down))
        let columns = min(maxColumns, max(1, fitting))
        let size = max(0, snapped(cell(columns, tightSpacing)))
        return FittedSquareGrid(columns: columns, cellSize: size, spacing: tightSpacing)
    }
}
