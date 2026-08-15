import Foundation
import GRDB
import KodaCore

// The library is one table. Albums and artists are grouped out of it on demand:
// they carry no state of their own, so storing them would mean a second table to
// keep in step every time a single tag is edited.

enum LibrarySchema {

    // MARK: - Migrations

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_tracks") { db in
            try db.execute(sql: createTracks)
            try db.execute(sql: createIndices)
        }

        migrator.registerMigration("v2_playlists") { db in
            try db.execute(sql: createPlaylists)
        }

        migrator.registerMigration("v3_album_replaygain") { db in
            try db.execute(sql: "ALTER TABLE tracks ADD COLUMN rg_album_gain REAL")
            try db.execute(sql: "ALTER TABLE tracks ADD COLUMN rg_album_peak REAL")
        }

        return migrator
    }

    private static let createTracks = """
    CREATE TABLE tracks (
        id            INTEGER PRIMARY KEY AUTOINCREMENT,
        path          TEXT    NOT NULL,
        title         TEXT    NOT NULL,
        artist        TEXT    NOT NULL,
        album_artist  TEXT    NOT NULL,
        album         TEXT    NOT NULL,
        album_key     TEXT    NOT NULL,
        artist_key    TEXT    NOT NULL,
        track_number  INTEGER,
        disc_number   INTEGER,
        year          INTEGER,
        genre         TEXT,
        duration      REAL    NOT NULL,
        sample_rate   REAL    NOT NULL,
        bit_depth     INTEGER,
        channels      INTEGER NOT NULL,
        codec         TEXT    NOT NULL,
        artwork_key   TEXT,
        rg_track_gain REAL,
        rg_track_peak REAL,
        file_size     INTEGER NOT NULL,
        modified_at   REAL    NOT NULL,
        file_id       TEXT,
        sort_title    TEXT    NOT NULL,
        sort_artist   TEXT    NOT NULL,
        sort_album    TEXT    NOT NULL,
        search_text   TEXT    NOT NULL
    );
    """

    // ux_tracks_path also backs the upsert conflict target and the delete-by-url path.
    // ix_tracks_album covers both the album grouping and the track list inside one album.
    // ix_tracks_browse is the order allTracks() returns, so the full load never sorts.
    // ix_tracks_search cannot answer a substring test, but it makes the scan a covering
    // one: 8 MB of index instead of 77 MB of table, which is the difference between a
    // 60 ms and an 8 ms worst case on a query that matches nothing.
    private static let createIndices = """
    CREATE UNIQUE INDEX ux_tracks_path   ON tracks(path);
    CREATE INDEX ix_tracks_album         ON tracks(album_key, disc_number, track_number);
    CREATE INDEX ix_tracks_artist        ON tracks(artist_key);
    CREATE INDEX ix_tracks_browse        ON tracks(sort_artist, sort_album, disc_number, track_number, sort_title);
    CREATE INDEX ix_tracks_search        ON tracks(search_text);
    """

    // Playlists cannot be derived from anything — they are the one piece of state the
    // user creates — so, unlike Album and Artist, they get real tables.
    //
    // ON DELETE CASCADE on track_id is safe because the scanner never deletes a track for
    // a missing volume: NSCocoaErrorDomain 260 means both "deleted" and "ejected", so the
    // volume is checked first and the scan aborts. A row only disappears when the file
    // really did.
    //
    // No UNIQUE(playlist_id, track_id): a playlist is allowed to hold the same track twice,
    // so items are addressed by position, never by track.
    private static let createPlaylists = """
    CREATE TABLE playlists (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        name       TEXT    NOT NULL,
        position   INTEGER NOT NULL,
        created_at REAL    NOT NULL
    );
    CREATE TABLE playlist_items (
        playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
        track_id    INTEGER NOT NULL REFERENCES tracks(id)    ON DELETE CASCADE,
        position    INTEGER NOT NULL
    );
    CREATE INDEX ix_playlists_order   ON playlists(position);
    CREATE INDEX ix_playlist_items    ON playlist_items(playlist_id, position);
    CREATE INDEX ix_playlist_by_track ON playlist_items(track_id);
    """

    // MARK: - Column lists

    /// Every column a `Track` needs, in the order `LibraryStore.decodeTrack` reads them.
    /// Appended to, never reordered: decodeTrack indexes this list positionally.
    static let trackColumns = """
    id, path, title, artist, album_artist, album, track_number, disc_number, year, genre,
    duration, sample_rate, bit_depth, channels, codec, artwork_key, rg_track_gain,
    rg_track_peak, file_size, modified_at, file_id, rg_album_gain, rg_album_peak
    """

    /// The same list with every column qualified by a table alias, for a query that joins
    /// a table carrying a column of the same name — `playlist_items` also has an `id`.
    ///
    /// Built by splitting the list, not by substring replacement. "file_id" contains "id",
    /// so a replace of "id," qualified the wrong column the moment anything was appended
    /// after it, and the query failed with "no such column: file_t.id".
    static func trackColumns(qualifiedBy alias: String) -> String {
        trackColumns
            .split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { "\(alias).\($0.trimmingCharacters(in: .whitespaces))" }
            .joined(separator: ", ")
    }

    /// The same, plus the stored fold of the three columns the browse order sorts on,
    /// at indices 23, 24 and 25.
    static let trackColumnsWithSortKeys = trackColumns + ", sort_artist, sort_album, sort_title"

    /// One statement, both halves of an import: new file inserts, known file updates.
    /// `path` is the identity, so re-importing a file can never duplicate it.
    static let upsert = """
    INSERT INTO tracks (
        path, title, artist, album_artist, album, album_key, artist_key,
        track_number, disc_number, year, genre, duration, sample_rate, bit_depth,
        channels, codec, artwork_key, rg_track_gain, rg_track_peak,
        file_size, modified_at, file_id, sort_title, sort_artist, sort_album, search_text,
        rg_album_gain, rg_album_peak
    ) VALUES (
        ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13,
        ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21, ?22, ?23, ?24, ?25, ?26, ?27, ?28
    )
    ON CONFLICT(path) DO UPDATE SET
        title = excluded.title,
        artist = excluded.artist,
        album_artist = excluded.album_artist,
        album = excluded.album,
        album_key = excluded.album_key,
        artist_key = excluded.artist_key,
        track_number = excluded.track_number,
        disc_number = excluded.disc_number,
        year = excluded.year,
        genre = excluded.genre,
        duration = excluded.duration,
        sample_rate = excluded.sample_rate,
        bit_depth = excluded.bit_depth,
        channels = excluded.channels,
        codec = excluded.codec,
        artwork_key = excluded.artwork_key,
        rg_track_gain = excluded.rg_track_gain,
        rg_track_peak = excluded.rg_track_peak,
        rg_album_gain = excluded.rg_album_gain,
        rg_album_peak = excluded.rg_album_peak,
        file_size = excluded.file_size,
        modified_at = excluded.modified_at,
        file_id = excluded.file_id,
        sort_title = excluded.sort_title,
        sort_artist = excluded.sort_artist,
        sort_album = excluded.sort_album,
        search_text = excluded.search_text
    RETURNING id
    """
}

// MARK: - Folding

/// Fold a string for substring search: lowercase, diacritics stripped.
///
/// This is `kodaSortKey` without its leading-article rule. Dropping "the" is right
/// for sorting and wrong for searching, and it buys nothing anyway: the stripped
/// form is always a substring of the unstripped one.
func kodaSearchFold(_ s: String) -> String {
    s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
}

/// The haystack stored on every row. Kept as one column so a search is one
/// `instr()` per row rather than three.
func kodaSearchText(title: String, artist: String, albumArtist: String, album: String) -> String {
    var parts = [title, artist, album]
    if albumArtist.caseInsensitiveCompare(artist) != .orderedSame { parts.append(albumArtist) }
    return kodaSearchFold(parts.joined(separator: "\u{1F}"))
}

/// Split what the user typed into terms that must all appear. Word-at-a-time
/// matching is what makes "bjork joga" find "Björk — Jóga": the punctuation
/// between the words never has to line up.
func kodaSearchTerms(_ query: String, limit: Int = 6) -> [String] {
    var seen = Set<String>()
    var terms: [String] = []
    for raw in kodaSearchFold(query).split(whereSeparator: { $0.isWhitespace }) {
        let term = String(raw)
        if seen.insert(term).inserted { terms.append(term) }
        if terms.count == limit { break }
    }
    return terms
}
