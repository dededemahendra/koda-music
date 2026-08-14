import Testing
import Foundation
import GRDB
@testable import KodaCore
@testable import KodaLibrary

// A migration that only ever runs against a brand new database is not verified: real
// users have a `tracks` table already on disk. These tests simulate that by migrating
// only partway with the real migrator, the way an install that predates v2_playlists
// would actually look, then opening the result with the current code.

@Suite("Schema migration")
struct LibrarySchemaMigrationTests {

    @Test func upgradingFromV1PreservesTracksAndAddsPlaylistTables() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent("library.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Stand in for an existing install: migrate only up to v1_tracks (the real
        // migrator, stopped early), then insert a track the way a real library would.
        do {
            let queue = try DatabaseQueue(path: fileURL.path)
            try LibrarySchema.migrator.migrate(queue, upTo: "v1_tracks")
            try queue.write { db in
                try db.execute(sql: """
                    INSERT INTO tracks (
                        path, title, artist, album_artist, album, album_key, artist_key,
                        duration, sample_rate, channels, codec, file_size, modified_at,
                        sort_title, sort_artist, sort_album, search_text
                    ) VALUES (
                        '/m/old.flac', 'Old Track', 'Old Artist', 'Old Artist', 'Old Album',
                        'old artist\u{1F}old album', 'old artist', 180, 44100, 2, 'flac',
                        1, 0, 'old track', 'old artist', 'old album', 'old track old artist old album'
                    )
                    """)
            }
        }

        // Open with the current code, which also registers v2_playlists.
        let store = LibraryStore(fileURL: fileURL)
        try store.open()
        defer { store.close() }

        let tracks = try store.allTracks()
        #expect(tracks.map(\.title) == ["Old Track"])

        // The playlist tables must now exist and be usable, without disturbing the track.
        #expect(try store.playlists().isEmpty)
        let list = try store.createPlaylist(name: "New")
        #expect(list.name == "New")
        #expect(try store.allTracks().map(\.title) == ["Old Track"])
    }
}
