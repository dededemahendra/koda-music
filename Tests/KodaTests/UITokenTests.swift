import Testing
import Foundation
import CoreGraphics
@testable import KodaUI
import KodaCore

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
        // Seven visible rows: the fade starts one row's worth (1/7) from the bottom,
        // not a fixed 0.86 that only happens to approximate that at this row count.
        #expect(UpNextList.fadeStart(visibleRows: 7, fadeRows: 1) == 1 - 1.0 / 7.0)
        // Three visible rows: a fixed 0.86 would fade only a sliver of the last row.
        // Deriving it from visibleRows keeps it covering the whole trailing row.
        #expect(UpNextList.fadeStart(visibleRows: 3, fadeRows: 1) == 1 - 1.0 / 3.0)
        // Two visible rows, the narrowest ordinary case.
        #expect(UpNextList.fadeStart(visibleRows: 2, fadeRows: 1) == 0.5)
    }

    @Test func upNextRoundsDownAtSingleRowBoundary() {
        let chrome: CGFloat = 48
        let row: CGFloat = 56

        // 48 + 1*56 = 104: exactly one row's worth of space. Must stay one, not round up
        // to two, guarding the same `.rounded(.down)` behaviour at the smallest boundary.
        #expect(UpNextList.wholeRowCount(maxHeight: 104, rowHeight: row, chrome: chrome) == 1)
    }

    @Test func everyQueueRowIsTheSameSize() {
        let track = Track(id: 1, url: URL(fileURLWithPath: "/a.flac"), title: "t", artist: "a",
                          albumArtist: "a", album: "al", duration: 100,
                          sampleRate: 44100, codec: .flac)
        let row = QueueRow(track: track, isCurrent: false, play: { })
        #expect(row.height == Theme.queueRowHeight)
        #expect(row.artSide == Theme.queueArtSide)
        #expect(row.artCorner == Theme.cornerMedium)
    }
}
