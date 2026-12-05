import XCTest
@testable import Tunerfenster

final class GroupedGridFitTests: XCTestCase {
    func testSmallTwentyTunerMosaicOmitsTilesThatWouldNotFit() {
        for (width, height, capacity) in [(668.0, 352.0, 15), (548.0, 308.0, 8)] {
            let fit = GridFit.calculateMosaic(count: 20, width: width, height: height, preferredColumns: 5)
            XCTAssertGreaterThanOrEqual(fit.width, 120)
            XCTAssertGreaterThanOrEqual(fit.height, 100)
            XCTAssertEqual(fit.capacity, capacity)
            XCTAssertLessThanOrEqual(fit.width * Double(fit.columns) + Double(fit.columns - 1) * GridFit.gap, width + 0.001)
            XCTAssertLessThanOrEqual(fit.height * Double(fit.rows) + Double(fit.rows - 1) * GridFit.gap, height + 0.001)
        }
    }

    func testPreferredColumnsReturnAfterTemporarilyUsingAutomaticFit() {
        let widths = [1208.0, 668, 1208]
        let heights = [560.0, 350, 560]
        let fits = zip(widths, heights).map { width, height in
            GridFit.calculateMosaic(count: 20, width: width, height: height, preferredColumns: 4)
        }
        XCTAssertEqual(fits.map(\.columns), [4, 5, 4])
        XCTAssertFalse(GridFit.canFitMosaic(count: 20, width: 668, height: 350, columns: 5))
    }

    func testRowsAreCalculatedSeparatelyForEachServer() {
        XCTAssertEqual(GridFit.groupedRows(counts: [14, 8], columns: 4), 6)
        XCTAssertEqual(GridFit.groupedRows(counts: [3, 3], columns: 4), 2)
        XCTAssertEqual(GridFit.groupedRows(counts: [0, 3], columns: 4), 1)
    }

    func testLayoutReservesSpaceForEachHeaderAndGrid() {
        let counts = [14, 8]
        let fit = GridFit.calculateGroups(counts: counts, width: 1200, height: 800, preferredColumns: 4)
        XCTAssertEqual(fit.columns, 4)
        XCTAssertEqual(fit.rows, 6)
        XCTAssertEqual(fit.height * 6 + 4 * GridFit.gap + 2 * 40 + 8, 800, accuracy: 0.001)
        XCTAssertTrue(GridFit.canFitGroups(counts: counts, width: 1200, height: 800, columns: 4))
        XCTAssertFalse(GridFit.canFitGroups(counts: counts, width: 1200, height: 400, columns: 4))
    }

    func testEmptyAndOfflineGroupsRemainSafe() {
        let fit = GridFit.calculateGroups(counts: [0, 0], width: 700, height: 400)
        XCTAssertEqual(fit.rows, 0)
        XCTAssertFalse(GridFit.canFitGroups(counts: [0, 0], width: 700, height: 400, columns: 1))
        XCTAssertEqual(GridFit.groupedRows(counts: [2], columns: 0), 0)
    }
}
