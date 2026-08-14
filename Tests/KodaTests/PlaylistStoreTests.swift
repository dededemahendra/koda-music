import Testing
import Foundation
@testable import KodaCore
@testable import KodaLibrary

/// A throwaway database per test. The store's default location is the real library.
func makeTempStore() throws -> (LibraryStore, URL) {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("koda-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let store = LibraryStore(fileURL: dir.appendingPathComponent("library.sqlite"))
    try store.open()
    return (store, dir)
}

@Suite("Playlist store")
struct PlaylistStoreTests {

    // MARK: - Playlist CRUD (Task 10's public interface)

    @Test func createRenameAndDelete() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        #expect(try store.playlists().isEmpty)

        let evening = try store.createPlaylist(name: "Evening")
        #expect(evening.name == "Evening")
        #expect(evening.position == 0)
        #expect(evening.trackCount == 0)

        let morning = try store.createPlaylist(name: "Morning")
        #expect(morning.position == 1)
        #expect(try store.playlists().map(\.name) == ["Evening", "Morning"])

        try store.renamePlaylist(id: evening.id, to: "Late night")
        #expect(try store.playlists().map(\.name) == ["Late night", "Morning"])

        try store.deletePlaylist(id: evening.id)
        #expect(try store.playlists().map(\.name) == ["Morning"])
    }

    @Test func orderIsWhateverTheSidebarSaysItIs() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        let a = try store.createPlaylist(name: "A")
        let b = try store.createPlaylist(name: "B")
        let c = try store.createPlaylist(name: "C")

        try store.setPlaylistOrder([c.id, a.id, b.id])
        #expect(try store.playlists().map(\.name) == ["C", "A", "B"])
        #expect(try store.playlists().map(\.position) == [0, 1, 2])
    }

    @Test func orderSurvivesReopening() throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = try store.createPlaylist(name: "A")
        let b = try store.createPlaylist(name: "B")
        try store.setPlaylistOrder([b.id, a.id])
        store.close()

        let reopened = LibraryStore(fileURL: dir.appendingPathComponent("library.sqlite"))
        try reopened.open()
        defer { reopened.close() }
        #expect(try reopened.playlists().map(\.name) == ["B", "A"])
    }

    @Test func emptyPlaylistReportsZeroTracksAndZeroDuration() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        let list = try store.createPlaylist(name: "Empty")
        let stored = try #require(try store.playlists().first)
        #expect(stored.id == list.id)
        #expect(stored.trackCount == 0)
        #expect(stored.duration == 0)

        // Deleting an already-empty playlist must not throw.
        try store.deletePlaylist(id: list.id)
        #expect(try store.playlists().isEmpty)
    }

    // MARK: - Track membership (Task 11's public add/remove API)

    /// Three real rows in `tracks`, because playlist_items has a foreign key to them.
    private func seedTracks(_ store: LibraryStore) throws -> [Track] {
        try (1...3).map { n in
            var meta = RawMetadata()
            meta.title = "Track \(n)"
            meta.artist = "Marion Vale"
            meta.album = "Late Night"
            meta.duration = Double(n) * 60
            meta.sampleRate = 44100
            meta.codec = .flac
            return try store.upsert(url: URL(fileURLWithPath: "/m/\(n).flac"),
                                    metadata: meta, artworkKey: nil,
                                    fileSize: 1, modifiedAt: Date(timeIntervalSince1970: 0),
                                    fileID: nil)
        }
    }

    @Test func appendKeepsTheOrderItWasGiven() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let tracks = try seedTracks(store)
        let list = try store.createPlaylist(name: "Evening")

        try store.appendToPlaylist(id: list.id, trackIDs: [tracks[2].id, tracks[0].id])
        #expect(try store.playlistTracks(id: list.id).map(\.title) == ["Track 3", "Track 1"])

        try store.appendToPlaylist(id: list.id, trackIDs: [tracks[1].id])
        #expect(try store.playlistTracks(id: list.id).map(\.title)
                == ["Track 3", "Track 1", "Track 2"])
    }

    @Test func aPlaylistMayHoldTheSameTrackTwice() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let tracks = try seedTracks(store)
        let list = try store.createPlaylist(name: "Evening")

        try store.appendToPlaylist(id: list.id, trackIDs: [tracks[0].id, tracks[0].id])
        #expect(try store.playlistTracks(id: list.id).count == 2)
    }

    @Test func setItemsIsHowReorderAndRemovalAreExpressed() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let tracks = try seedTracks(store)
        let list = try store.createPlaylist(name: "Evening")
        try store.appendToPlaylist(id: list.id, trackIDs: tracks.map(\.id))

        try store.setPlaylistItems(id: list.id, trackIDs: [tracks[2].id, tracks[0].id])
        #expect(try store.playlistTracks(id: list.id).map(\.title) == ["Track 3", "Track 1"])

        try store.setPlaylistItems(id: list.id, trackIDs: [])
        #expect(try store.playlistTracks(id: list.id).isEmpty)
    }

    @Test func countAndDurationFollowTheItems() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let tracks = try seedTracks(store)
        let list = try store.createPlaylist(name: "Evening")
        try store.appendToPlaylist(id: list.id, trackIDs: [tracks[0].id, tracks[1].id])

        let stored = try #require(try store.playlists().first)
        #expect(stored.trackCount == 2)
        #expect(stored.duration == 180)      // 60 + 120
    }

    // playlistTracks INNER JOINs tracks, so it would silently exclude an orphaned
    // playlist_items row even if the ON DELETE CASCADE never fired — asserting through it
    // proves nothing about the cascade. Assert against playlist_items directly (via
    // playlistItemTrackIDs) instead, which has no JOIN to hide a surviving stale row.
    @Test func deletingTheTrackTakesItsPlaylistEntryWithIt() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let tracks = try seedTracks(store)
        let list = try store.createPlaylist(name: "Evening")
        try store.appendToPlaylist(id: list.id, trackIDs: tracks.map(\.id))

        try store.deleteTracks(urls: [tracks[1].url])
        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [tracks[0].id, tracks[2].id])
        #expect(try store.playlistTracks(id: list.id).map(\.title) == ["Track 1", "Track 3"])
    }

    // The exact sequence that produces a gap under the corrected invariant: a cascade
    // delete removes the middle item's row without renumbering ({0,1,2} -> {0,2}), then
    // appendToPlaylist's MAX(position)+1 continues from the surviving max, landing on 3
    // rather than closing the gap ({0,2,3}). Positions stay unique and strictly increasing
    // in play order, which is all playlistTracks (ORDER BY position) requires - density is
    // not asserted here because the corrected ruling says it is not guaranteed.
    @Test func appendAfterACascadeDeleteLeavesUniqueStrictlyIncreasingPositions() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let tracks = try seedTracks(store)
        let list = try store.createPlaylist(name: "Evening")
        try store.appendToPlaylist(id: list.id, trackIDs: tracks.map(\.id))

        // Delete the middle track from the library; its playlist_items row goes with it
        // via ON DELETE CASCADE, which PlaylistStore never observes or renumbers for.
        try store.deleteTracks(urls: [tracks[1].url])

        let fourth = try store.upsert(url: URL(fileURLWithPath: "/m/4.flac"),
                                       metadata: {
                                           var meta = RawMetadata()
                                           meta.title = "Track 4"
                                           meta.artist = "Marion Vale"
                                           meta.album = "Late Night"
                                           meta.duration = 240
                                           meta.sampleRate = 44100
                                           meta.codec = .flac
                                           return meta
                                       }(), artworkKey: nil, fileSize: 1,
                                       modifiedAt: Date(timeIntervalSince1970: 0), fileID: nil)
        try store.appendToPlaylist(id: list.id, trackIDs: [fourth.id])

        // Fetched in position order, so a strictly-increasing check here is a direct
        // check on the stored values, not an artefact of re-sorting them first.
        let ordered = try orderedPlaylistItemPositions(store, playlistID: list.id)
        #expect(ordered.count == 3)
        #expect(zip(ordered, ordered.dropFirst()).allSatisfy(<))   // strictly increasing
        #expect(Set(ordered).count == ordered.count)               // unique (implied above,
                                                                     // asserted directly too)
        #expect(try store.playlistTracks(id: list.id).map(\.title)
                == ["Track 1", "Track 3", "Track 4"])
    }

    @Test func aFreshPlaylistHasNoTracks() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let list = try store.createPlaylist(name: "Empty")
        #expect(try store.playlistTracks(id: list.id).isEmpty)
    }

    // A stale track ID (deleted from the library, or simply never valid) makes the
    // playlist_items FK insert throw. Both mutators run inside db.inSavepoint, which
    // rolls back on throw, so this proves the playlist is left exactly as it was rather
    // than half-applied. Tasks 12-16 feed this API IDs sourced from the UI, which can be
    // stale by the time the call lands, so this is not a hypothetical.
    @Test func appendToPlaylistWithAStaleTrackIDThrowsAndLeavesThePlaylistUnchanged() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let tracks = try seedTracks(store)
        let list = try store.createPlaylist(name: "Evening")
        try store.appendToPlaylist(id: list.id, trackIDs: [tracks[0].id])

        let staleID = tracks.map(\.id).max()! + 1000
        #expect(throws: (any Error).self) {
            try store.appendToPlaylist(id: list.id, trackIDs: [tracks[1].id, staleID])
        }

        // Rolled back atomically: not even the valid track from the failed call landed.
        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [tracks[0].id])
    }

    @Test func setPlaylistItemsWithAStaleTrackIDThrowsAndLeavesThePlaylistUnchanged() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let tracks = try seedTracks(store)
        let list = try store.createPlaylist(name: "Evening")
        try store.appendToPlaylist(id: list.id, trackIDs: [tracks[0].id, tracks[2].id])

        let staleID = tracks.map(\.id).max()! + 1000
        #expect(throws: (any Error).self) {
            try store.setPlaylistItems(id: list.id, trackIDs: [tracks[1].id, staleID])
        }

        // Rolled back atomically: the old membership survives, not a half-cleared table.
        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [tracks[0].id, tracks[2].id])
    }

    // playlist_items has no UNIQUE(playlist_id, position) (see LibrarySchema), so the dense
    // 0..n-1 scheme is a guarantee the public API itself has to uphold, not the schema.
    // This drives every mutator through appendToPlaylist and setPlaylistItems — append,
    // reorder, and a removal that closes the gap it leaves — and checks the raw positions
    // underneath, the same way itemPositionsStayContiguousAfterInsertReorderAndRemove
    // checked it through internal plumbing before this API existed.
    @Test func itemPositionsStayContiguousThroughThePublicAPI() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let tracks = try seedTracks(store)
        let list = try store.createPlaylist(name: "Evening")

        try store.appendToPlaylist(id: list.id, trackIDs: tracks.map(\.id))
        var positions = try playlistItemPositions(store, playlistID: list.id)
        #expect(positions.sorted() == Array(0..<positions.count))
        #expect(Set(positions).count == positions.count)

        // Reorder, expressed as setPlaylistItems with the same tracks in a new order.
        try store.setPlaylistItems(id: list.id, trackIDs: [tracks[2].id, tracks[0].id, tracks[1].id])
        positions = try playlistItemPositions(store, playlistID: list.id)
        #expect(positions.sorted() == Array(0..<positions.count))
        #expect(Set(positions).count == positions.count)

        // Removal from the middle, expressed the same way: hand back the list minus one.
        try store.setPlaylistItems(id: list.id, trackIDs: [tracks[2].id, tracks[1].id])
        positions = try playlistItemPositions(store, playlistID: list.id)
        #expect(positions.sorted() == [0, 1])
        #expect(Set(positions).count == positions.count)
        #expect(try store.playlistTracks(id: list.id).map(\.title) == ["Track 3", "Track 2"])

        // A second append after the removal must continue from a clean, contiguous base.
        try store.appendToPlaylist(id: list.id, trackIDs: [tracks[0].id])
        positions = try playlistItemPositions(store, playlistID: list.id)
        #expect(positions.sorted() == [0, 1, 2])
        #expect(Set(positions).count == positions.count)
    }

    // MARK: - playlist_items schema (Task 11 owns the public add/remove API; these tests
    // exercise the table itself through the store's internal write/read/statement plumbing,
    // because the schema this task ships is load-bearing for six later tasks and a
    // migration-only smoke test is not enough coverage for it.)

    @Test func deletingAPlaylistTakesItsItemsWithIt() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        let track = try makeTestTrack(store, title: "One", path: "/m/1.flac")
        let list = try store.createPlaylist(name: "Evening")
        try insertPlaylistItem(store, playlistID: list.id, trackID: track.id, position: 0)
        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [track.id])

        try store.deletePlaylist(id: list.id)
        #expect(try playlistItemTrackIDs(store, playlistID: list.id).isEmpty)
    }

    // Named for what it tests at the schema level (duplicate rows in playlist_items,
    // reached through internal plumbing) rather than reusing Task 11's name for the
    // equivalent public-API test — two @Test methods with the same name and signature
    // in this struct would be a compile error once Task 11 appends its own.
    @Test func duplicateTrackRowsAreAllowedInPlaylistItems() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        let track = try makeTestTrack(store, title: "One", path: "/m/1.flac")
        let list = try store.createPlaylist(name: "Evening")
        try insertPlaylistItem(store, playlistID: list.id, trackID: track.id, position: 0)
        try insertPlaylistItem(store, playlistID: list.id, trackID: track.id, position: 1)

        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [track.id, track.id])
        let stored = try #require(try store.playlists().first)
        #expect(stored.trackCount == 2)
    }

    @Test func itemOrderSurvivesReopening() throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = try makeTestTrack(store, title: "A", path: "/m/a.flac")
        let b = try makeTestTrack(store, title: "B", path: "/m/b.flac")
        let c = try makeTestTrack(store, title: "C", path: "/m/c.flac")
        let list = try store.createPlaylist(name: "Evening")
        try insertPlaylistItem(store, playlistID: list.id, trackID: c.id, position: 0)
        try insertPlaylistItem(store, playlistID: list.id, trackID: a.id, position: 1)
        try insertPlaylistItem(store, playlistID: list.id, trackID: b.id, position: 2)
        store.close()

        let reopened = LibraryStore(fileURL: dir.appendingPathComponent("library.sqlite"))
        try reopened.open()
        defer { reopened.close() }
        #expect(try playlistItemTrackIDs(reopened, playlistID: list.id) == [c.id, a.id, b.id])
    }

    @Test func reorderingItemsChangesTheirPositions() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        let a = try makeTestTrack(store, title: "A", path: "/m/a.flac")
        let b = try makeTestTrack(store, title: "B", path: "/m/b.flac")
        let list = try store.createPlaylist(name: "Evening")
        try insertPlaylistItem(store, playlistID: list.id, trackID: a.id, position: 0)
        try insertPlaylistItem(store, playlistID: list.id, trackID: b.id, position: 1)
        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [a.id, b.id])

        // Swap by rewriting positions directly, the same shape of statement the eventual
        // drag-and-drop reorder will issue.
        try store.write { db in
            let st = try store.statement("""
                UPDATE playlist_items SET position = ?1 WHERE playlist_id = ?2 AND track_id = ?3
                """, db)
            defer { st.reset() }
            st.bind(1, int: Int64(0)); st.bind(2, int: list.id); st.bind(3, int: b.id)
            try st.run()
            st.reset()
            st.bind(1, int: Int64(1)); st.bind(2, int: list.id); st.bind(3, int: a.id)
            try st.run()
        }
        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [b.id, a.id])
    }

    @Test func removingAnItemFromTheMiddleLeavesTheOthersInOrder() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        let a = try makeTestTrack(store, title: "A", path: "/m/a.flac")
        let b = try makeTestTrack(store, title: "B", path: "/m/b.flac")
        let c = try makeTestTrack(store, title: "C", path: "/m/c.flac")
        let list = try store.createPlaylist(name: "Evening")
        try insertPlaylistItem(store, playlistID: list.id, trackID: a.id, position: 0)
        try insertPlaylistItem(store, playlistID: list.id, trackID: b.id, position: 1)
        try insertPlaylistItem(store, playlistID: list.id, trackID: c.id, position: 2)

        try store.write { db in
            let st = try store.statement(
                "DELETE FROM playlist_items WHERE playlist_id = ?1 AND track_id = ?2", db)
            defer { st.reset() }
            st.bind(1, int: list.id)
            st.bind(2, int: b.id)
            try st.run()
        }
        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [a.id, c.id])
    }

    @Test func deletingATrackTakesItsPlaylistEntryWithIt() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        let a = try makeTestTrack(store, title: "A", path: "/m/a.flac")
        let b = try makeTestTrack(store, title: "B", path: "/m/b.flac")
        let list = try store.createPlaylist(name: "Evening")
        try insertPlaylistItem(store, playlistID: list.id, trackID: a.id, position: 0)
        try insertPlaylistItem(store, playlistID: list.id, trackID: b.id, position: 1)

        try store.deleteTracks(urls: [a.url])
        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [b.id])
        let stored = try #require(try store.playlists().first)
        #expect(stored.trackCount == 1)
    }

    // playlist_items has no UNIQUE(playlist_id, position): SQLite checks uniqueness per
    // statement, so a bulk position shift during a reorder would transiently collide with
    // one. The dense 0..n-1 scheme therefore has to be a guarantee upheld by whatever code
    // mutates the table, not by the schema — this asserts it holds after an insert, a
    // reorder and a removal that closes the gap it leaves, all in one transaction, which is
    // cheap because playlists are small.
    @Test func itemPositionsStayContiguousAfterInsertReorderAndRemove() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        let a = try makeTestTrack(store, title: "A", path: "/m/a.flac")
        let b = try makeTestTrack(store, title: "B", path: "/m/b.flac")
        let c = try makeTestTrack(store, title: "C", path: "/m/c.flac")
        let d = try makeTestTrack(store, title: "D", path: "/m/d.flac")
        let list = try store.createPlaylist(name: "Evening")
        try insertPlaylistItem(store, playlistID: list.id, trackID: a.id, position: 0)
        try insertPlaylistItem(store, playlistID: list.id, trackID: b.id, position: 1)
        try insertPlaylistItem(store, playlistID: list.id, trackID: c.id, position: 2)
        try insertPlaylistItem(store, playlistID: list.id, trackID: d.id, position: 3)

        // Reorder: swap the first two, the same shape of statement a drag-and-drop
        // reorder will issue.
        try store.write { db in
            let st = try store.statement("""
                UPDATE playlist_items SET position = ?1 WHERE playlist_id = ?2 AND track_id = ?3
                """, db)
            defer { st.reset() }
            st.bind(1, int: Int64(0)); st.bind(2, int: list.id); st.bind(3, int: b.id)
            try st.run()
            st.reset()
            st.bind(1, int: Int64(1)); st.bind(2, int: list.id); st.bind(3, int: a.id)
            try st.run()
        }

        // Remove the item now at position 2 and close the gap it leaves, in the same
        // write (GRDB's own transaction), rather than leaving a hole for a later insert
        // to land on.
        try store.write { db in
            let delete = try store.statement(
                "DELETE FROM playlist_items WHERE playlist_id = ?1 AND track_id = ?2", db)
            delete.reset()
            delete.bind(1, int: list.id)
            delete.bind(2, int: c.id)
            try delete.run()
            delete.reset()

            let compact = try store.statement("""
                UPDATE playlist_items SET position = position - 1
                WHERE playlist_id = ?1 AND position > ?2
                """, db)
            compact.reset()
            compact.bind(1, int: list.id)
            compact.bind(2, int: Int64(2))
            try compact.run()
            compact.reset()
        }

        let positions = try playlistItemPositions(store, playlistID: list.id)
        #expect(positions.sorted() == Array(0..<positions.count))
        #expect(Set(positions).count == positions.count)
        #expect(try playlistItemTrackIDs(store, playlistID: list.id) == [b.id, a.id, d.id])
    }
}

// MARK: - Test helpers for the playlist_items schema

/// A minimal real track, because playlist_items has a foreign key to tracks(id).
func makeTestTrack(_ store: LibraryStore, title: String, path: String) throws -> Track {
    var meta = RawMetadata()
    meta.title = title
    meta.artist = "Test Artist"
    meta.album = "Test Album"
    meta.duration = 60
    meta.sampleRate = 44100
    meta.codec = .flac
    return try store.upsert(url: URL(fileURLWithPath: path), metadata: meta, artworkKey: nil,
                            fileSize: 1, modifiedAt: Date(timeIntervalSince1970: 0), fileID: nil)
}

/// Inserts one row straight into playlist_items. Task 11 adds the public
/// `appendToPlaylist`/`setPlaylistItems` API this stands in for.
func insertPlaylistItem(_ store: LibraryStore, playlistID: Int64, trackID: Int64,
                        position: Int) throws {
    try store.write { db in
        let st = try store.statement("""
            INSERT INTO playlist_items (playlist_id, track_id, position) VALUES (?1, ?2, ?3)
            """, db)
        defer { st.reset() }
        st.bind(1, int: playlistID)
        st.bind(2, int: trackID)
        st.bind(3, int: Int64(position))
        try st.run()
    }
}

/// The raw membership of a playlist, in stored order.
func playlistItemTrackIDs(_ store: LibraryStore, playlistID: Int64) throws -> [Int64] {
    try store.read { db in
        let st = try store.statement(
            "SELECT track_id FROM playlist_items WHERE playlist_id = ?1 ORDER BY position", db)
        defer { st.reset() }
        st.bind(1, int: playlistID)
        var out: [Int64] = []
        while try st.step() { out.append(st.int64(0)) }
        return out
    }
}

/// The raw position values of a playlist's items, unordered — for asserting the dense
/// 0..n-1 scheme holds, since nothing at the schema level enforces it.
func playlistItemPositions(_ store: LibraryStore, playlistID: Int64) throws -> [Int] {
    try store.read { db in
        let st = try store.statement(
            "SELECT position FROM playlist_items WHERE playlist_id = ?1", db)
        defer { st.reset() }
        st.bind(1, int: playlistID)
        var out: [Int] = []
        while try st.step() { out.append(st.int(0)) }
        return out
    }
}

/// The raw position values of a playlist's items, in position order — for asserting
/// unique-and-strictly-increasing directly on the stored values (not on a sorted copy).
func orderedPlaylistItemPositions(_ store: LibraryStore, playlistID: Int64) throws -> [Int] {
    try store.read { db in
        let st = try store.statement(
            "SELECT position FROM playlist_items WHERE playlist_id = ?1 ORDER BY position", db)
        defer { st.reset() }
        st.bind(1, int: playlistID)
        var out: [Int] = []
        while try st.step() { out.append(st.int(0)) }
        return out
    }
}
