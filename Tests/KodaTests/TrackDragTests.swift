import Testing
@testable import KodaCore
@testable import KodaUI

@Suite("Selection and drag")
struct TrackDragTests {

    private let list: [Int64] = [10, 20, 30, 40, 50]

    @Test func clickReplacesTheSelection() {
        var s = TrackSelection()
        s.replace(with: 30, in: list)
        #expect(s.ids == [30])
        s.replace(with: 10, in: list)
        #expect(s.ids == [10])
    }

    @Test func commandClickTogglesOneRow() {
        var s = TrackSelection()
        s.replace(with: 20, in: list)
        s.toggle(40, in: list)
        #expect(s.ids == [20, 40])
        s.toggle(20, in: list)
        #expect(s.ids == [40])
        // Toggling a non-anchor row off leaves the anchor untouched.
        #expect(s.anchor == 40)
    }

    @Test func commandClickingTheAnchorOffClearsTheAnchor() {
        var s = TrackSelection()
        s.replace(with: 20, in: list)
        s.toggle(40, in: list)
        #expect(s.anchor == 40)
        // 40 is the anchor; toggling it off must not re-elect a survivor from the
        // (unordered) remaining set, since that would be arbitrary.
        s.toggle(40, in: list)
        #expect(s.ids == [20])
        #expect(s.anchor == nil)
    }

    @Test func shiftClickAfterTheAnchorWasClearedStartsAFreshAnchorAtTheClickedRow() {
        var s = TrackSelection()
        s.replace(with: 20, in: list)
        s.toggle(40, in: list)
        s.toggle(40, in: list)
        #expect(s.anchor == nil)
        // With no anchor, a shift-click behaves like a plain click: it selects only the
        // clicked row and establishes that row as the new anchor, rather than extending
        // from an anchor that no longer exists.
        s.extend(to: 30, in: list)
        #expect(s.ids == [30])
        #expect(s.anchor == 30)
        // The new anchor is real and further shift-clicks extend from it correctly.
        s.extend(to: 50, in: list)
        #expect(s.ids == [30, 40, 50])
    }

    @Test func shiftClickExtendsFromTheAnchor() {
        var s = TrackSelection()
        s.replace(with: 20, in: list)
        s.extend(to: 40, in: list)
        #expect(s.ids == [20, 30, 40])
        // Extending backwards from the same anchor replaces, it does not accumulate.
        s.extend(to: 10, in: list)
        #expect(s.ids == [10, 20])
    }

    @Test func aDragInsideTheSelectionCarriesTheWholeSelectionInScreenOrder() {
        var s = TrackSelection()
        s.replace(with: 40, in: list)
        s.toggle(10, in: list)
        s.toggle(30, in: list)
        #expect(s.expanded(dragged: 30) == [10, 30, 40])
    }

    @Test func aDragOutsideTheSelectionCarriesOnlyItself() {
        var s = TrackSelection()
        s.replace(with: 20, in: list)
        #expect(s.expanded(dragged: 50) == [50])
    }

    @Test func anEmptySelectionDragCarriesOnlyTheDraggedRow() {
        let s = TrackSelection()
        #expect(s.isEmpty)
        #expect(s.expanded(dragged: 20) == [20])
    }

    @Test func trackPayloadRoundTrips() {
        let encoded = TrackDrag.encode(tracks: [10, 30, 40])
        #expect(TrackDrag.decodeTracks(encoded) == [10, 30, 40])
    }

    @Test func aForeignStringIsNotATrackDrag() {
        #expect(TrackDrag.decodeTracks("https://example.com") == nil)
        #expect(TrackDrag.decodeTracks("koda-tracks:") == nil)
        #expect(TrackDrag.decodeTracks("koda-tracks:1,not-a-number") == nil)
    }

    // Decode has no notion of "the library": it is a pure string parse. A track ID that
    // no longer exists (the source row was deleted between drag and drop) decodes fine
    // here — rejecting it is `appendToPlaylist`/`setPlaylistItems`'s job, atomically, not
    // this layer's. This test pins that division of responsibility.
    @Test func decodedTracksCanContainAnIDNoLongerInTheLibrary() {
        let library: Set<Int64> = [10, 20]
        let decoded = TrackDrag.decodeTracks(TrackDrag.encode(tracks: [10, 999, 20]))
        #expect(decoded == [10, 999, 20])
        #expect(decoded?.contains { !library.contains($0) } == true)
    }

    @Test func malformedOrTruncatedPayloadsDecodeToNilRatherThanCrash() {
        #expect(TrackDrag.decodeTracks("") == nil)
        #expect(TrackDrag.decodeTracks("koda-tracks") == nil)
        // A doubled delimiter is tolerated, not rejected: String.split(separator:) omits
        // the empty subsequence between the two commas by default, so this decodes to
        // [10, 20] rather than failing. Pinned here so that behaviour stays intentional.
        #expect(TrackDrag.decodeTracks("koda-tracks:10,,20") == [10, 20])
        #expect(TrackDrag.decodeTracks("koda-tracks:99999999999999999999999999") == nil)
        #expect(TrackDrag.decodePlaylist("") == nil)
        #expect(TrackDrag.decodePlaylist("koda-playlist:") == nil)
        #expect(TrackDrag.decodePlaylist("koda-playlist:not-a-number") == nil)
        #expect(TrackDrag.decodePlaylist("koda-tracks:7") == nil)
    }

    @Test func playlistPayloadRoundTrips() {
        #expect(TrackDrag.decodePlaylist(TrackDrag.encode(playlist: 7)) == 7)
        #expect(TrackDrag.decodePlaylist(TrackDrag.encode(tracks: [7])) == nil)
    }

    @Test func queuePositionPayloadRoundTrips() {
        #expect(TrackDrag.decodeQueuePosition(TrackDrag.encode(queuePosition: 3)) == 3)
        #expect(TrackDrag.decodeQueuePosition(TrackDrag.encode(queuePosition: 0)) == 0)
        #expect(TrackDrag.decodeQueuePosition("koda-queue-position:") == nil)
        #expect(TrackDrag.decodeQueuePosition("koda-queue-position:x") == nil)
    }

    // The three payloads are mutually unreadable. A queue row carries a position, and a
    // position that reached a playlist drop target as if it were a track id would add
    // whichever tracks happened to have those ids.
    @Test func noPayloadDecodesAsAnotherKind() {
        let position = TrackDrag.encode(queuePosition: 2)
        #expect(TrackDrag.decodeTracks(position) == nil)
        #expect(TrackDrag.decodePlaylist(position) == nil)

        let tracks = TrackDrag.encode(tracks: [2])
        #expect(TrackDrag.decodeQueuePosition(tracks) == nil)

        let playlist = TrackDrag.encode(playlist: 2)
        #expect(TrackDrag.decodeQueuePosition(playlist) == nil)
    }
}
