import Testing
import CoreGraphics
@testable import KodaUI

@Suite("UI metrics")
@MainActor
struct UITokenTests {

    @Test func upNextShowsWholeRowsOnly() {
        let chrome: CGFloat = 48
        let row: CGFloat = 56

        // 480pt cover: 432pt for rows, which is 7.71 rows. Seven, never seven and a bit.
        #expect(UpNextList.wholeRowCount(maxHeight: 480, rowHeight: row, chrome: chrome) == 7)
        #expect(UpNextList.panelHeight(rowCount: 20, visibleRows: 7,
                                       rowHeight: row, chrome: chrome) == chrome + row * 7)
    }

    @Test func upNextShrinksToItsContent() {
        let chrome: CGFloat = 48
        let row: CGFloat = 56
        // Two tracks in a tall window give a two-row card, not a seven-row one.
        #expect(UpNextList.panelHeight(rowCount: 2, visibleRows: 7,
                                       rowHeight: row, chrome: chrome) == chrome + row * 2)
    }

    @Test func upNextNeverCollapsesToNothing() {
        // A very short window still shows one row rather than a headline over a sliver.
        #expect(UpNextList.wholeRowCount(maxHeight: 40, rowHeight: 56, chrome: 48) == 1)
    }
}
