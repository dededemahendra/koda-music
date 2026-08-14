import Testing
import Foundation
@testable import KodaCore

private func t(_ id: Int64) -> Track {
    Track(id: id, url: URL(fileURLWithPath: "/m/\(id).flac"), title: "T\(id)",
          artist: "A", albumArtist: "A", album: "AL", duration: 100, sampleRate: 44100)
}
private func ids(_ tracks: [Track]) -> [Int64] { tracks.map(\.id) }

@Suite("PlayQueue")
struct PlayQueueTests {

    @Test func loadUnshuffledKeepsNaturalOrderAndStartsWhereAsked() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3)], startingAt: 1, shuffled: false)
        #expect(q.order == [0, 1, 2])
        #expect(q.position == 1)
        #expect(q.current?.id == 2)
        #expect(ids(q.upNext) == [3])
    }

    @Test func loadShuffledPutsTheChosenTrackFirst() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3), t(4)], startingAt: 2, shuffled: true)
        #expect(q.position == 0)
        #expect(q.current?.id == 3, "the track you clicked plays first, shuffle or not")
        #expect(Set(q.order) == Set(0..<4))
        #expect(q.order.count == 4)
    }

    @Test func followingPositionHonoursRepeat() {
        var q = PlayQueue()
        q.load([t(1), t(2)], startingAt: 1, shuffled: false)
        #expect(q.followingPosition(repeatMode: .off, honourRepeatOne: true) == nil)
        #expect(q.followingPosition(repeatMode: .all, honourRepeatOne: true) == 0)
        #expect(q.followingPosition(repeatMode: .one, honourRepeatOne: true) == 1)
        // A deliberate skip moves on even under repeat-one.
        #expect(q.followingPosition(repeatMode: .one, honourRepeatOne: false) == nil)
    }

    @Test func insertNextLandsAfterTheCurrentTrack() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3)], startingAt: 0, shuffled: false)
        q.insertNext([t(9)])
        #expect(ids(q.orderedTracks) == [1, 9, 2, 3])
        #expect(q.current?.id == 1, "inserting must not move the playhead")
        #expect(ids(q.upNext) == [9, 2, 3])
    }

    @Test func appendGoesToTheEnd() {
        var q = PlayQueue()
        q.load([t(1), t(2)], startingAt: 0, shuffled: false)
        q.append([t(8), t(9)])
        #expect(ids(q.orderedTracks) == [1, 2, 8, 9])
    }

    @Test func removeCompactsAndKeepsPlayingTheSameTrack() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3), t(4)], startingAt: 2, shuffled: false)
        let lostCurrent = q.remove(orderedIndices: IndexSet([0, 1]))
        #expect(!lostCurrent)
        #expect(ids(q.orderedTracks) == [3, 4])
        #expect(q.current?.id == 3)
        #expect(q.order == [0, 1], "indices must be remapped, not left dangling")
    }

    @Test func removingTheCurrentTrackSaysSo() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3)], startingAt: 1, shuffled: false)
        let lostCurrent = q.remove(orderedIndices: IndexSet(integer: 1))
        #expect(lostCurrent)
        #expect(ids(q.orderedTracks) == [1, 3])
        #expect(q.current?.id == 3, "the playhead lands on what took its place")
    }

    @Test func removingATrackAfterTheCurrentPositionLeavesThePlayheadUntouched() {
        // The brief's own coverage only removes tracks before, or at, the playing
        // position. Removing one after it must not shift the playhead at all.
        var q = PlayQueue()
        q.load([t(1), t(2), t(3), t(4)], startingAt: 1, shuffled: false)
        let lostCurrent = q.remove(orderedIndices: IndexSet(integer: 3))
        #expect(!lostCurrent)
        #expect(ids(q.orderedTracks) == [1, 2, 3])
        #expect(q.current?.id == 2)
        #expect(q.position == 1, "removing something later must not move the playhead")
    }

    @Test func removingEverythingEmptiesTheQueue() {
        var q = PlayQueue()
        q.load([t(1), t(2)], startingAt: 0, shuffled: false)
        let lostCurrent = q.remove(orderedIndices: IndexSet([0, 1]))
        #expect(lostCurrent)
        #expect(q.isEmpty)
        #expect(q.position == -1)
        #expect(q.current == nil)
    }

    @Test func moveKeepsThePlayheadOnItsTrack() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3), t(4)], startingAt: 0, shuffled: false)
        q.move(orderedIndices: IndexSet(integer: 3), to: 1)
        #expect(ids(q.orderedTracks) == [1, 4, 2, 3])
        #expect(q.current?.id == 1)

        q.move(orderedIndices: IndexSet(integer: 0), to: 3)
        #expect(ids(q.orderedTracks) == [4, 2, 1, 3])
        #expect(q.current?.id == 1, "the playhead follows the track, not the index")
    }

    @Test func reshuffleOffRestoresTheOrderTracksWereQueuedIn() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3), t(4)], startingAt: 0, shuffled: true)
        q.reshuffle(false)
        #expect(q.order == [0, 1, 2, 3])
        #expect(q.current?.id == 1, "turning shuffle off must not change what is playing")
    }

    @Test func refreshSwapsStaleCopiesWithoutDisturbingOrder() {
        var q = PlayQueue()
        q.load([t(1), t(2)], startingAt: 0, shuffled: false)
        var renamed = t(2)
        renamed.title = "Retagged"
        q.refresh(from: [renamed.url: renamed])
        #expect(q.tracks[1].title == "Retagged")
        #expect(q.order == [0, 1])
        #expect(q.position == 0)
    }

    @Test func restoreRejectsAnOrderThatIsNotAPermutation() {
        var q = PlayQueue()
        let rejected = q.restore(tracks: [t(1), t(2)], order: [0, 0], position: 0)
        #expect(!rejected)
        let accepted = q.restore(tracks: [t(1), t(2)], order: [1, 0], position: 1)
        #expect(accepted)
        #expect(q.current?.id == 1)
    }

    @Test func movedHelperMatchesTheOrderPeopleExpect() {
        #expect(kodaMoved([0, 1, 2, 3], from: IndexSet(integer: 0), to: 2) == [1, 0, 2, 3])
        #expect(kodaMoved([0, 1, 2, 3], from: IndexSet(integer: 3), to: 0) == [3, 0, 1, 2])
        #expect(kodaMoved([0, 1, 2, 3], from: IndexSet([0, 1]), to: 4) == [2, 3, 0, 1])
    }

    // MARK: - Shuffle determinism

    // Shuffle involves randomness, so these two tests inject a fixed, known permutation
    // (reverse the rest of the queue) instead of calling the real `.shuffled()`. That
    // way the assertions pin an exact result rather than a property that might pass by
    // luck even if the shuffle logic were subtly wrong.

    @Test func shuffleVisitsEveryTrackExactlyOnceBeforeRepeating() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3), t(4), t(5)], startingAt: 0, shuffled: true,
                shuffledBy: { $0.reverse() })
        #expect(q.order == [0, 4, 3, 2, 1], "fixed shuffle must produce a known permutation")

        var visitedTrackIndices: [Int] = [q.order[q.position]]
        while let next = q.followingPosition(repeatMode: .all, honourRepeatOne: true),
              next != 0 {
            q.seekPosition(to: next)
            visitedTrackIndices.append(q.order[q.position])
        }
        #expect(visitedTrackIndices == [0, 4, 3, 2, 1],
                "walking forward under repeat-all must retrace the fixed shuffle exactly once")
        #expect(Set(visitedTrackIndices) == Set(0..<5))
    }

    @Test func steppingBackwardRetracesTheShuffledOrderNotTheNaturalOrder() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3), t(4)], startingAt: 0, shuffled: true,
                shuffledBy: { $0.reverse() })
        // order == [0, 3, 2, 1] -> heard as ids [1, 4, 3, 2].
        #expect(ids(q.orderedTracks) == [1, 4, 3, 2])

        q.seekPosition(to: 2)
        #expect(q.current?.id == 3)

        q.seekPosition(to: q.position - 1)
        #expect(q.current?.id == 4,
                "previous must retrace the shuffled order (id 4), not the natural id order (id 2)")
    }

    @Test func seekPositionClampsAtTheBoundariesOfANonEmptyQueue() {
        var q = PlayQueue()
        q.load([t(1), t(2), t(3)], startingAt: 1, shuffled: false)

        q.seekPosition(to: -1)
        #expect(q.position == 0, "seeking below the start clamps to the first position")
        #expect(q.current?.id == 1)

        q.seekPosition(to: 99)
        #expect(q.position == 2, "seeking past the end clamps to the last position")
        #expect(q.current?.id == 3)
    }

    // MARK: - Empty queue

    @Test func emptyQueueOperationsAreSafeNoOps() {
        var q = PlayQueue()
        #expect(q.isEmpty)
        #expect(q.current == nil)
        #expect(q.upNext.isEmpty)
        #expect(q.orderedTracks.isEmpty)
        #expect(q.followingPosition(repeatMode: .all, honourRepeatOne: true) == nil)

        q.seekPosition(to: 5)
        #expect(q.position == -1)

        let removed = q.remove(orderedIndices: IndexSet(integer: 0))
        #expect(!removed)
        q.move(orderedIndices: IndexSet(integer: 0), to: 1)
        #expect(q.isEmpty)

        q.reshuffle(true)
        #expect(q.isEmpty, "reshuffling nothing must stay nothing")

        q.refresh(from: [:])
        #expect(q.isEmpty)
    }
}
