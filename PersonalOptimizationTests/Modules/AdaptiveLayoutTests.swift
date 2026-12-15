import XCTest
import CoreGraphics
@testable import PersonalOptimization

/// Pure geometry behind the iPhone Duo layouts: readable width, chart
/// heights, tile columns, the identity-preserving two-column plan and the
/// Journey heat map fitted to a phone screen.
final class AdaptiveLayoutTests: XCTestCase {
    private typealias Item = AdaptiveColumnsPlan.Item

    // MARK: - Readable width

    func test_readableInset_isZeroInCompactWidth() {
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: 375, maxContentWidth: 720, isRegular: false), 0)
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: 2000, maxContentWidth: 720, isRegular: false), 0)
    }

    func test_readableInset_centersContentInRegularWidth() {
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: 950, maxContentWidth: 720, isRegular: true), 115)
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: 951, maxContentWidth: 720, isRegular: true), 115)
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: 700, maxContentWidth: 720, isRegular: true), 0)
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: 950,
                                                           maxContentWidth: AdaptiveLayoutMetrics.wideReadableWidth,
                                                           isRegular: true), 0, "Hubs use the whole inner display")
    }

    func test_readableInset_ignoresUnmeasuredOrInvalidWidths() {
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: 0, maxContentWidth: 720, isRegular: true), 0)
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: .infinity, maxContentWidth: 720, isRegular: true), 0)
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: .nan, maxContentWidth: 720, isRegular: true), 0)
        XCTAssertEqual(AdaptiveLayoutMetrics.readableInset(containerWidth: 950, maxContentWidth: 0, isRegular: true), 0)
    }

    // MARK: - Charts

    func test_chartHeight_keepsPhoneHeightInCompactWidth() {
        XCTAssertEqual(AdaptiveLayoutMetrics.chartHeight(width: 343, compactHeight: 120, isRegular: false), 120)
        XCTAssertEqual(AdaptiveLayoutMetrics.chartHeight(width: 900, compactHeight: 170, isRegular: false), 170)
    }

    func test_chartHeight_followsWidthInRegularWidth() {
        XCTAssertEqual(AdaptiveLayoutMetrics.chartHeight(width: 650, compactHeight: 120, isRegular: true), 271)
        XCTAssertEqual(AdaptiveLayoutMetrics.chartHeight(width: 600, compactHeight: 120, isRegular: true,
                                                         aspectRatio: 3, maxHeight: 260), 200)
        XCTAssertEqual(AdaptiveLayoutMetrics.chartHeight(width: 200, compactHeight: 120, isRegular: true), 120,
                       "Never shorter than on the phone")
        XCTAssertEqual(AdaptiveLayoutMetrics.chartHeight(width: 2000, compactHeight: 120, isRegular: true), 320,
                       "Capped")
        XCTAssertEqual(AdaptiveLayoutMetrics.chartHeight(width: 2000, compactHeight: 400, isRegular: true), 400)
        XCTAssertEqual(AdaptiveLayoutMetrics.chartHeight(width: 0, compactHeight: 170, isRegular: true), 170)
        XCTAssertEqual(AdaptiveLayoutMetrics.chartHeight(width: 600, compactHeight: 150, isRegular: true,
                                                         aspectRatio: 0), 150)
    }

    // MARK: - Tile grid

    func test_tileColumns_twoOnPhoneThreeToFiveUnfolded() {
        XCTAssertEqual(AdaptiveLayoutMetrics.tileColumns(width: 343, isRegular: false), 2)
        XCTAssertEqual(AdaptiveLayoutMetrics.tileColumns(width: 2000, isRegular: false), 2)
        XCTAssertEqual(AdaptiveLayoutMetrics.tileColumns(width: 918, isRegular: true), 5)
        XCTAssertEqual(AdaptiveLayoutMetrics.tileColumns(width: 740, isRegular: true), 4)
        XCTAssertEqual(AdaptiveLayoutMetrics.tileColumns(width: 688, isRegular: true), 3)
        XCTAssertEqual(AdaptiveLayoutMetrics.tileColumns(width: 400, isRegular: true), 3)
        XCTAssertEqual(AdaptiveLayoutMetrics.tileColumns(width: 3000, isRegular: true), 5)
        XCTAssertEqual(AdaptiveLayoutMetrics.tileColumns(width: 0, isRegular: true), 3)
        XCTAssertEqual(AdaptiveLayoutMetrics.tileColumns(width: 500, isRegular: false, compactColumns: 0), 1)
    }

    // MARK: - Two columns

    /// Today's tags with nutrition targets set: nutrition leads the phone stack.
    private let todayItems: [Item] = [
        Item(column: .trailing, order: 0),  // nutrition
        Item(column: .leading, order: 1),   // workout hero
        Item(column: .trailing, order: 3),  // Health
        Item(column: .leading, order: 4),   // plan
        Item(column: .trailing, order: 5)   // insights
    ]
    private let todayHeights: [CGFloat] = [140, 420, 60, 60, 60]

    func test_columnsPlan_compactStacksByOrderAtFullWidth() {
        let plan = AdaptiveColumnsPlan.make(items: todayItems, width: 343, twoColumns: false,
                                            spacing: 16, columnSpacing: 16) { index, _ in todayHeights[index] }
        XCTAssertEqual(plan.frames.map(\.minY), [0, 156, 592, 668, 744])
        XCTAssertTrue(plan.frames.allSatisfy { $0.minX == 0 && $0.width == 343 })
        XCTAssertEqual(plan.size, CGSize(width: 343, height: 804))
    }

    func test_columnsPlan_regularSplitsIntoColumnsKeepingSequence() {
        var proposedWidths: [CGFloat] = []
        let plan = AdaptiveColumnsPlan.make(items: todayItems, width: 916, twoColumns: true,
                                            spacing: 16, columnSpacing: 16) { index, width in
            proposedWidths.append(width)
            return todayHeights[index]
        }
        XCTAssertTrue(proposedWidths.allSatisfy { $0 == 450 }, "Each card is measured at its column's width")
        // Leading: hero, then plan.
        XCTAssertEqual(plan.frames[1], CGRect(x: 0, y: 0, width: 450, height: 420))
        XCTAssertEqual(plan.frames[3], CGRect(x: 0, y: 436, width: 450, height: 60))
        // Trailing: nutrition, Health, insights.
        XCTAssertEqual(plan.frames[0], CGRect(x: 466, y: 0, width: 450, height: 140))
        XCTAssertEqual(plan.frames[2], CGRect(x: 466, y: 156, width: 450, height: 60))
        XCTAssertEqual(plan.frames[4], CGRect(x: 466, y: 232, width: 450, height: 60))
        XCTAssertEqual(plan.size, CGSize(width: 916, height: 496), "The taller column sets the height")
    }

    func test_columnsPlan_sameChildrenInBothSizeClasses() {
        let compact = AdaptiveColumnsPlan.make(items: todayItems, width: 343, twoColumns: false,
                                               spacing: 16, columnSpacing: 16) { index, _ in todayHeights[index] }
        let regular = AdaptiveColumnsPlan.make(items: todayItems, width: 916, twoColumns: true,
                                               spacing: 16, columnSpacing: 16) { index, _ in todayHeights[index] }
        XCTAssertEqual(compact.frames.count, todayItems.count)
        XCTAssertEqual(regular.frames.count, todayItems.count, "Folding moves cards; it never adds or drops one")
    }

    func test_columnsPlan_emptyChildTakesNoSpacing() {
        let items = [Item(column: .leading), Item(column: .leading), Item(column: .leading)]
        let heights: [CGFloat] = [50, 0, 30]
        let plan = AdaptiveColumnsPlan.make(items: items, width: 300, twoColumns: false,
                                            spacing: 16, columnSpacing: 16) { index, _ in heights[index] }
        XCTAssertEqual(plan.frames.map(\.minY), [0, 50, 66])
        XCTAssertEqual(plan.size.height, 96)
    }

    func test_columnsPlan_equalOrdersKeepPosition() {
        let items = [Item(column: .leading), Item(column: .leading), Item(column: .leading)]
        let plan = AdaptiveColumnsPlan.make(items: items, width: 100, twoColumns: false,
                                            spacing: 10, columnSpacing: 10) { _, _ in 10 }
        XCTAssertEqual(plan.frames.map(\.minY), [0, 20, 40])
    }

    func test_columnsPlan_leadingFractionIsClamped() {
        let items = [Item(column: .leading), Item(column: .trailing)]
        let wide = AdaptiveColumnsPlan.make(items: items, width: 1016, twoColumns: true, spacing: 0,
                                            columnSpacing: 16, leadingFraction: 0.6) { _, _ in 10 }
        XCTAssertEqual(wide.frames[0].width, 600)
        XCTAssertEqual(wide.frames[1].minX, 616)
        XCTAssertEqual(wide.frames[1].width, 400)
        let clamped = AdaptiveColumnsPlan.make(items: items, width: 1000, twoColumns: true, spacing: 0,
                                               columnSpacing: 0, leadingFraction: 0.99) { _, _ in 10 }
        XCTAssertEqual(clamped.frames[0].width, 800)
    }

    func test_columnsPlan_invalidInputsCollapseToZero() {
        let items = [Item(column: .leading), Item(column: .leading)]
        let plan = AdaptiveColumnsPlan.make(items: items, width: .infinity, twoColumns: false, spacing: 10,
                                            columnSpacing: 10) { index, _ in index == 0 ? .nan : -5 }
        XCTAssertEqual(plan.size, .zero)
        let empty = AdaptiveColumnsPlan.make(items: [], width: 300, twoColumns: true, spacing: 10,
                                             columnSpacing: 10) { _, _ in 10 }
        XCTAssertTrue(empty.frames.isEmpty)
        XCTAssertEqual(empty.size, CGSize(width: 300, height: 0))
    }

    // MARK: - Journey heat map

    func test_heatmap_fitsAWholeYearOnA375PointPhone() {
        // 375 pt screen, 16 pt scroll padding and 12 pt card padding a side.
        let grid = FittedSquareGrid.fit(availableWidth: 319, maxColumns: 53)
        XCTAssertEqual(grid.columns, 53, "Every week, so today stays visible")
        XCTAssertEqual(grid.cellSize, 5)
        XCTAssertEqual(grid.spacing, 1)
        XCTAssertLessThanOrEqual(grid.width, 319)
    }

    func test_heatmap_usesRoomierSquaresWhenTheyFit() {
        let largePhone = FittedSquareGrid.fit(availableWidth: 384, maxColumns: 53)
        XCTAssertEqual(largePhone.columns, 53)
        XCTAssertEqual(largePhone.spacing, 2)
        XCTAssertEqual(largePhone.cellSize, 5.25)
        let original = FittedSquareGrid.fit(availableWidth: 475, maxColumns: 53)
        XCTAssertEqual(original, FittedSquareGrid(columns: 53, cellSize: 7, spacing: 2), "The old fixed size where it fits")
        XCTAssertEqual(FittedSquareGrid.fit(availableWidth: 2000, maxColumns: 53).cellSize, 12, "Capped on wide screens")
    }

    func test_heatmap_keepsNewestWeeksWhenAYearCannotFit() {
        let grid = FittedSquareGrid.fit(availableWidth: 200, maxColumns: 53)
        XCTAssertEqual(grid.columns, 40)
        XCTAssertGreaterThanOrEqual(grid.cellSize, 4)
        XCTAssertLessThanOrEqual(grid.width, 200)
    }

    func test_heatmap_neverWiderThanTheCard() {
        for width in stride(from: CGFloat(60), through: 1200, by: 7) {
            let grid = FittedSquareGrid.fit(availableWidth: width, maxColumns: 53)
            XCTAssertLessThanOrEqual(grid.width, width + 0.0001, "width \(width)")
            XCTAssertTrue((1...53).contains(grid.columns), "width \(width)")
        }
        XCTAssertEqual(FittedSquareGrid.fit(availableWidth: 0, maxColumns: 53).cellSize, 0)
        XCTAssertEqual(FittedSquareGrid.fit(availableWidth: .nan, maxColumns: 53).columns, 1)
    }
}
