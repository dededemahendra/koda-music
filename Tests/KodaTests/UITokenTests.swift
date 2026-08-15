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

    @Test func upNextRoundsDownAtExactRowMultiple() {
        let chrome: CGFloat = 48
        let row: CGFloat = 56

        // 48 + 7*56 = 440: exactly seven rows' worth of space, no remainder to round away.
        #expect(UpNextList.wholeRowCount(maxHeight: 440, rowHeight: row, chrome: chrome) == 7)
        // One point under: must round down to six, not up to seven.
        #expect(UpNextList.wholeRowCount(maxHeight: 439, rowHeight: row, chrome: chrome) == 6)
    }

    @Test func upNextFadeCoversOneRowAtAnyVisibleCount() {
        // The expected values are bound to typed CGFloat constants rather than written
        // inline. An unannotated literal expression inside #expect is evaluated at more
        // than Double precision, so `computed == 1 - 1.0 / 7.0` fails against a value
        // that is bit-identical to it. Naming the constant pins it to CGFloat.
        let sevenRows: CGFloat = 1 - 1.0 / 7.0
        let threeRows: CGFloat = 1 - 1.0 / 3.0
        let twoRows: CGFloat = 0.5

        // Seven visible rows: the fade starts one row's worth (1/7) from the bottom,
        // not a fixed 0.86 that only happens to approximate that at this row count.
        #expect(UpNextList.fadeStart(visibleRows: 7, fadeRows: 1) == sevenRows)
        // Three visible rows: a fixed 0.86 would fade only a sliver of the last row.
        // Deriving it from visibleRows keeps it covering the whole trailing row.
        #expect(UpNextList.fadeStart(visibleRows: 3, fadeRows: 1) == threeRows)
        // Two visible rows, the narrowest ordinary case.
        #expect(UpNextList.fadeStart(visibleRows: 2, fadeRows: 1) == twoRows)
    }

    @Test func upNextRoundsDownAtSingleRowBoundary() {
        let chrome: CGFloat = 48
        let row: CGFloat = 56

        // 48 + 1*56 = 104: exactly one row's worth of space. Must stay one, not round up
        // to two, guarding the same `.rounded(.down)` behaviour at the smallest boundary.
        #expect(UpNextList.wholeRowCount(maxHeight: 104, rowHeight: row, chrome: chrome) == 1)
    }

    // `everyQueueRowIsTheSameSize` (previously here) asserted that `QueueRow`'s stored
    // defaults equalled the Theme tokens. That guard was removed by the Task 7 review
    // finding: `QueueRow` no longer has `artSide`/`artCorner`/`height` initialiser
    // parameters at all, so there is nothing left for a call site to override and
    // nothing left for a runtime test to usefully assert — the two views drawing at
    // one size is now a compile-time fact (`QueueRow(track:isCurrent:play:)` has no
    // size parameter to pass), not a runtime one. Re-adding a divergent size at either
    // call site is a compile error, which is a stronger guarantee than this test gave.
}
