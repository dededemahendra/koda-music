import Foundation
import GRDB
import KodaCore

/// The library, on disk, as one SQLite table.
///
/// GRDB provides the connection, the migrator and transaction scoping. The two
/// loops that touch every row — importing a scan and loading the whole library at
/// launch — bind and read columns through the SQLite C API instead, which the
/// persistence probe measured at about a third of the cost of GRDB's Codable path
/// (100k rows: 204 ms vs 640 ms to insert, 46 ms vs 158 ms to fetch).
public final class LibraryStore: LibraryStoring {

    /// Where the database lives. Fixed at construction so tests and benchmarks can
    /// point somewhere disposable.
    public let fileURL: URL

    private var dbQueue: DatabaseQueue?

    /// Prepared statements, keyed by SQL. A `DatabaseQueue` has exactly one
    /// connection and serialises every access to it, so this needs no lock of its
    /// own — but it must be emptied before the connection goes away.
    private var statements: [String: RawStatement] = [:]

    public init(fileURL: URL = LibraryStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    deinit {
        statements.removeAll()
    }

    // MARK: - Location

    /// `~/Library/Application Support/co.sistercreatives.koda/library.sqlite`.
    public static var defaultFileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)

        // Unbundled dev builds have no bundle identifier at all, and under the test
        // runner the identifier belongs to xctest, not to us. Only trust it when it
        // is actually ours.
        let bundleID = Bundle.main.bundleIdentifier
        let folder = (bundleID?.hasPrefix("co.sistercreatives.") == true)
            ? bundleID! : "co.sistercreatives.koda"

        return support
            .appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent("library.sqlite", isDirectory: false)
    }

    // MARK: - Lifecycle

    public func open() throws {
        guard dbQueue == nil else { return }

        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)

        var config = Configuration()
        config.journalMode = .wal
        config.prepareDatabase { db in
            // Load-bearing: ON DELETE CASCADE on playlist_items.track_id (LibrarySchema.swift)
            // only fires when foreign keys are enforced on this connection. GRDB 7.11.1
            // already defaults Configuration.foreignKeysEnabled to true and issues this
            // pragma itself, but it is stated explicitly here so it survives a future change
            // to Configuration.
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            // NORMAL is the right durability trade for a media library in WAL mode:
            // a power cut can cost the last commit, never the database.
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
            try db.execute(sql: "PRAGMA cache_size = -20000")
            try db.execute(sql: "PRAGMA temp_store = MEMORY")
        }

        let queue = try DatabaseQueue(path: fileURL.path, configuration: config)
        try LibrarySchema.migrator.migrate(queue)
        dbQueue = queue
    }

    /// Closes the database. Safe to call twice; `open()` will reopen.
    public func close() {
        statements.removeAll()  // finalise every statement before the connection dies
        dbQueue = nil
    }

    // MARK: - Writing

    @discardableResult
    public func upsert(url: URL, metadata: RawMetadata, artworkKey: String?,
                       fileSize: Int64, modifiedAt: Date, fileID: String?) throws -> Track {
        let track = Self.makeTrack(id: 0, url: url, metadata: metadata, artworkKey: artworkKey,
                                   fileSize: fileSize, modifiedAt: modifiedAt, fileID: fileID)
        let path = url.path

        let id: Int64 = try write { db in
            let st = try statement(LibrarySchema.upsert, db)
            defer { st.reset() }

            st.bind(1, text: path)
            st.bind(2, text: track.title)
            st.bind(3, text: track.artist)
            st.bind(4, text: track.albumArtist)
            st.bind(5, text: track.album)
            st.bind(6, text: track.albumKey)
            st.bind(7, text: track.albumArtist.lowercased())
            st.bind(8, int: track.trackNumber)
            st.bind(9, int: track.discNumber)
            st.bind(10, int: track.year)
            st.bind(11, text: track.genre)
            st.bind(12, double: track.duration)
            st.bind(13, double: track.sampleRate)
            st.bind(14, int: track.bitDepth)
            st.bind(15, int: Int64(track.channels))
            st.bind(16, text: track.codec.rawValue)
            st.bind(17, text: track.artworkKey)
            st.bind(18, double: track.replayGainTrackGain)
            st.bind(19, double: track.replayGainTrackPeak)
            st.bind(20, int: track.fileSize)
            st.bind(21, double: track.modifiedAt.timeIntervalSince1970)
            st.bind(22, text: track.fileID)
            st.bind(23, text: kodaSortKey(track.title))
            st.bind(24, text: kodaSortKey(track.albumArtist))
            st.bind(25, text: kodaSortKey(track.album))
            st.bind(26, text: kodaSearchText(title: track.title, artist: track.artist,
                                             albumArtist: track.albumArtist, album: track.album))
            st.bind(27, double: track.replayGainAlbumGain)
            st.bind(28, double: track.replayGainAlbumPeak)

            guard try st.step() else { throw LibraryError.upsertReturnedNoRow(path: path) }
            let id = st.int64(0)
            try st.run()  // drain RETURNING so the statement completes
            return id
        }

        var stored = track
        stored.id = id
        return stored
    }

    /// Runs `body` inside a single transaction.
    ///
    /// A scan should wrap its batch in this: 500 files then cost one commit instead
    /// of 500. Calls to `upsert` (and every other method here) made inside `body`
    /// join the open transaction rather than starting their own.
    @discardableResult
    public func performBatch<T>(_ body: () throws -> T) throws -> T {
        guard let dbQueue else { throw LibraryError.notOpen }
        return try dbQueue.write { _ in try body() }
    }

    public func deleteTracks(urls: [URL]) throws {
        guard !urls.isEmpty else { return }
        try write { db in
            try db.inSavepoint {
                let st = try self.statement("DELETE FROM tracks WHERE path = ?1", db)
                defer { st.reset() }
                for url in urls {
                    st.reset()
                    st.bind(1, text: url.path)
                    try st.run()
                }
                return .commit
            }
        }
    }

    // MARK: - Reading

    public func allTracks() throws -> [Track] {
        let sql = """
        SELECT \(LibrarySchema.trackColumns) FROM tracks
        ORDER BY sort_artist, sort_album, disc_number, track_number, sort_title
        """
        return try read { db in
            let st = try self.statement(sql, db)
            defer { st.reset() }
            var out: [Track] = []
            out.reserveCapacity(4096)
            while try st.step() { out.append(Self.decodeTrack(st)) }
            return out
        }
    }

    public func tracks(inAlbum albumKey: String) throws -> [Track] {
        let sql = """
        SELECT \(LibrarySchema.trackColumns) FROM tracks
        WHERE album_key = ?1
        ORDER BY IFNULL(disc_number, 1), IFNULL(track_number, 0), sort_title
        """
        return try read { db in
            let st = try self.statement(sql, db)
            defer { st.reset() }
            st.bind(1, text: albumKey)
            var out: [Track] = []
            while try st.step() { out.append(Self.decodeTrack(st)) }
            return out
        }
    }

    public func albums() throws -> [Album] {
        // Derived, never stored. MIN() over the group picks a stable representative
        // for the display text and skips NULLs, which is what we want for year and
        // artwork: one untagged track must not blank out the album.
        let sql = """
        SELECT album_key, MIN(album), MIN(album_artist), MIN(year),
               COUNT(*), SUM(duration), MIN(artwork_key)
        FROM tracks
        GROUP BY album_key
        ORDER BY MIN(sort_artist), MIN(year), MIN(sort_album)
        """
        return try read { db in
            let st = try self.statement(sql, db)
            defer { st.reset() }
            var out: [Album] = []
            while try st.step() {
                out.append(Album(id: st.text(0),
                                 title: st.text(1),
                                 artist: st.text(2),
                                 year: st.intOrNil(3),
                                 artworkKey: st.textOrNil(6),
                                 trackCount: st.int(4),
                                 duration: st.double(5)))
            }
            return out
        }
    }

    public func artists() throws -> [Artist] {
        let sql = """
        SELECT artist_key, MIN(album_artist), COUNT(DISTINCT album_key), COUNT(*)
        FROM tracks
        GROUP BY artist_key
        ORDER BY MIN(sort_artist)
        """
        return try read { db in
            let st = try self.statement(sql, db)
            defer { st.reset() }
            var out: [Artist] = []
            while try st.step() {
                out.append(Artist(id: st.text(0), name: st.text(1),
                                  albumCount: st.int(2), trackCount: st.int(3)))
            }
            return out
        }
    }

    public func search(_ query: String, limit: Int) throws -> [Track] {
        let terms = kodaSearchTerms(query)
        guard !terms.isEmpty, limit > 0 else { return [] }

        // Two phases on purpose.
        //
        // Phase one only ever touches ix_tracks_search, so it is a covering scan the
        // planner can stop the moment it has `limit` ids. Selecting the whole row here
        // instead, and sorting in SQL, is what makes a search slow: an ORDER BY that
        // walks the browse index has to read the entire library before it can know
        // which hundred rows come first, and a query like "zephyr" whose matches all
        // sort last then costs 85 ms instead of 1 ms.
        //
        // search_text is already folded, so the match is a plain byte substring test.
        // instr() rather than LIKE: nothing in what the user typed needs escaping.
        let predicate = (1...terms.count)
            .map { "instr(search_text, ?\($0)) > 0" }
            .joined(separator: " AND ")
        let idSQL = """
        SELECT id FROM tracks INDEXED BY ix_tracks_search
        WHERE \(predicate)
        LIMIT ?\(terms.count + 1)
        """
        let rowSQL = "SELECT \(LibrarySchema.trackColumns) FROM tracks WHERE id = ?1"

        let hits: [Track] = try read { db in
            let ids = try self.statement(idSQL, db)
            var found: [Int64] = []
            do {
                defer { ids.reset() }
                for (i, term) in terms.enumerated() { ids.bind(Int32(i + 1), text: term) }
                ids.bind(Int32(terms.count + 1), int: Int64(limit))
                while try ids.step() { found.append(ids.int64(0)) }
            }
            guard !found.isEmpty else { return [] }

            // Phase two: at most `limit` primary key lookups.
            let row = try self.statement(rowSQL, db)
            defer { row.reset() }
            var out: [Track] = []
            out.reserveCapacity(found.count)
            for id in found {
                row.reset()
                row.bind(1, int: id)
                if try row.step() { out.append(Self.decodeTrack(row)) }
            }
            return out
        }

        // Sorted here rather than in SQL — it is at most `limit` rows, and it puts the
        // results in the same order as allTracks().
        return hits
            .map { (key: SearchSortKey($0), track: $0) }
            .sorted { $0.key < $1.key }
            .map(\.track)
    }

    /// The browse order, recomputed for a handful of search hits.
    private struct SearchSortKey: Comparable {
        let artist: String
        let album: String
        let disc: Int
        let number: Int
        let title: String

        init(_ t: Track) {
            artist = kodaSortKey(t.albumArtist)
            album = kodaSortKey(t.album)
            disc = t.discNumber ?? 1
            number = t.trackNumber ?? 0
            title = kodaSortKey(t.title)
        }

        static func < (a: Self, b: Self) -> Bool {
            if a.artist != b.artist { return a.artist < b.artist }
            if a.album != b.album { return a.album < b.album }
            if a.disc != b.disc { return a.disc < b.disc }
            if a.number != b.number { return a.number < b.number }
            return a.title < b.title
        }
    }

    public func fileStamps() throws -> [String: FileStamp] {
        try read { db in
            let st = try self.statement(
                "SELECT id, path, file_size, modified_at, file_id FROM tracks", db)
            defer { st.reset() }
            var out: [String: FileStamp] = [:]
            out.reserveCapacity(4096)
            while try st.step() {
                out[st.text(1)] = FileStamp(
                    trackID: st.int64(0),
                    size: st.int64(2),
                    modifiedAt: Date(timeIntervalSince1970: st.double(3)),
                    fileID: st.textOrNil(4))
            }
            return out
        }
    }

    public func trackCount() throws -> Int {
        try read { db in
            let st = try self.statement("SELECT COUNT(*) FROM tracks", db)
            defer { st.reset() }
            return try st.step() ? st.int(0) : 0
        }
    }

    // MARK: - Plumbing

    // internal, not private: PlaylistStore.swift is the other half of this type.
    func write<T>(_ body: (Database) throws -> T) throws -> T {
        guard let dbQueue else { throw LibraryError.notOpen }
        return try dbQueue.unsafeReentrantWrite(body)
    }

    func read<T>(_ body: (Database) throws -> T) throws -> T {
        guard let dbQueue else { throw LibraryError.notOpen }
        return try dbQueue.unsafeReentrantRead(body)
    }

    /// Only ever called from inside a `write`/`read` block, i.e. on GRDB's
    /// serialised connection queue.
    func statement(_ sql: String, _ db: Database) throws -> RawStatement {
        if let cached = statements[sql] {
            cached.reset()
            return cached
        }
        guard let connection = db.sqliteConnection else { throw LibraryError.notOpen }
        let prepared = try RawStatement(connection: connection, sql: sql)
        statements[sql] = prepared
        return prepared
    }

    // MARK: - Row <-> model

    // internal, not private: PlaylistStore.swift decodes the same rows.
    static func decodeTrack(_ st: RawStatement) -> Track {
        Track(
            id: st.int64(0),
            // isDirectory is spelled out on purpose: without it URL(fileURLWithPath:)
            // stats every path, which is 100k syscalls on a full library load.
            url: URL(fileURLWithPath: st.text(1), isDirectory: false),
            title: st.text(2),
            artist: st.text(3),
            albumArtist: st.text(4),
            album: st.text(5),
            trackNumber: st.intOrNil(6),
            discNumber: st.intOrNil(7),
            year: st.intOrNil(8),
            genre: st.textOrNil(9),
            duration: st.double(10),
            sampleRate: st.double(11),
            bitDepth: st.intOrNil(12),
            channels: st.int(13),
            codec: Codec(rawValue: st.text(14)) ?? .unknown,
            artworkKey: st.textOrNil(15),
            replayGainTrackGain: st.doubleOrNil(16),
            replayGainTrackPeak: st.doubleOrNil(17),
            fileSize: st.int64(18),
            modifiedAt: Date(timeIntervalSince1970: st.double(19)),
            fileID: st.textOrNil(20),
            replayGainAlbumGain: st.doubleOrNil(21),
            replayGainAlbumPeak: st.doubleOrNil(22))
    }

    /// Fills in the gaps a reader is allowed to leave. Files with no tags at all are
    /// normal, and the library is where the display fallbacks are decided so that
    /// every view agrees on them.
    static func makeTrack(id: Int64, url: URL, metadata: RawMetadata, artworkKey: String?,
                          fileSize: Int64, modifiedAt: Date, fileID: String?) -> Track {
        let title = metadata.title?.tidied ?? url.deletingPathExtension().lastPathComponent
        let artist = metadata.artist?.tidied ?? metadata.albumArtist?.tidied ?? "Unknown Artist"
        let albumArtist = metadata.albumArtist?.tidied ?? artist
        let album = metadata.album?.tidied ?? "Unknown Album"

        return Track(
            id: id, url: url, title: title, artist: artist, albumArtist: albumArtist,
            album: album, trackNumber: metadata.trackNumber, discNumber: metadata.discNumber,
            year: metadata.year, genre: metadata.genre?.tidied, duration: metadata.duration,
            sampleRate: metadata.sampleRate, bitDepth: metadata.bitDepth,
            channels: metadata.channels, codec: metadata.codec, artworkKey: artworkKey,
            replayGainTrackGain: metadata.replayGainTrackGain,
            replayGainTrackPeak: metadata.replayGainTrackPeak,
            fileSize: fileSize, modifiedAt: modifiedAt, fileID: fileID,
            replayGainAlbumGain: metadata.replayGainAlbumGain,
            replayGainAlbumPeak: metadata.replayGainAlbumPeak)
    }
}

private extension String {
    /// Trimmed, or nil when nothing is left. Tags full of padding whitespace are common.
    var tidied: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
