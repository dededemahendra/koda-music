import Foundation
import KodaCore

// The playlist half of LibraryStore. Kept in its own file because it is the only part
// of the library that is stored rather than derived, and it reads nothing like the
// track queries next door.

extension LibraryStore {

    public func playlists() throws -> [Playlist] {
        // LEFT JOIN so a brand new empty playlist still comes back, with a count of zero.
        let sql = """
        SELECT p.id, p.name, p.position, COUNT(i.track_id), IFNULL(SUM(t.duration), 0)
        FROM playlists p
        LEFT JOIN playlist_items i ON i.playlist_id = p.id
        LEFT JOIN tracks t         ON t.id = i.track_id
        GROUP BY p.id
        ORDER BY p.position, p.id
        """
        return try read { db in
            let st = try self.statement(sql, db)
            defer { st.reset() }
            var out: [Playlist] = []
            while try st.step() {
                out.append(Playlist(id: st.int64(0),
                                    name: st.text(1),
                                    position: st.int(2),
                                    trackCount: st.int(3),
                                    duration: st.double(4)))
            }
            return out
        }
    }

    @discardableResult
    public func createPlaylist(name: String) throws -> Playlist {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "New playlist" : trimmed
        let sql = """
        INSERT INTO playlists (name, position, created_at)
        VALUES (?1, (SELECT IFNULL(MAX(position), -1) + 1 FROM playlists), ?2)
        RETURNING id, position
        """
        let (id, position): (Int64, Int) = try write { db in
            let st = try self.statement(sql, db)
            defer { st.reset() }
            st.bind(1, text: finalName)
            st.bind(2, double: Date().timeIntervalSince1970)
            guard try st.step() else {
                throw LibraryError.createPlaylistReturnedNoRow(name: finalName)
            }
            let pair = (st.int64(0), st.int(1))
            try st.run()   // drain RETURNING so the statement completes
            return pair
        }
        return Playlist(id: id, name: finalName, position: position)
    }

    public func renamePlaylist(id: Int64, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try write { db in
            let st = try self.statement("UPDATE playlists SET name = ?1 WHERE id = ?2", db)
            defer { st.reset() }
            st.bind(1, text: trimmed)
            st.bind(2, int: id)
            try st.run()
        }
    }

    public func deletePlaylist(id: Int64) throws {
        try write { db in
            try db.inSavepoint {
                // Explicit rather than trusting the cascade: it costs one statement and
                // it cannot be undone by a future Configuration change.
                let items = try self.statement(
                    "DELETE FROM playlist_items WHERE playlist_id = ?1", db)
                items.reset()
                items.bind(1, int: id)
                try items.run()
                items.reset()

                let list = try self.statement("DELETE FROM playlists WHERE id = ?1", db)
                list.reset()
                list.bind(1, int: id)
                try list.run()
                list.reset()
                return .commit
            }
        }
    }

    public func setPlaylistOrder(_ ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try write { db in
            try db.inSavepoint {
                let st = try self.statement(
                    "UPDATE playlists SET position = ?1 WHERE id = ?2", db)
                defer { st.reset() }
                for (index, id) in ids.enumerated() {
                    st.reset()
                    st.bind(1, int: Int64(index))
                    st.bind(2, int: id)
                    try st.run()
                }
                return .commit
            }
        }
    }

    // MARK: - Membership (Task 11)
    //
    // Items are addressed by position, never by track: playlist_items has no
    // UNIQUE(playlist_id, track_id), so the same track may appear twice.
    //
    // The invariant that actually matters: positions within a playlist are unique and
    // strictly increasing in play order. That's all playlistTracks needs — it sorts by
    // position and is perfectly happy with gaps. Density (0..n-1) is NOT that invariant;
    // it's a stronger property this type's own mutators happen to maintain when they're
    // the only thing touching the table (appendToPlaylist continues from MAX(position)+1,
    // setPlaylistItems rewrites 0..n-1 from scratch on every call). It is not guaranteed
    // globally: deleting a track from the library removes its playlist_items row via
    // ON DELETE CASCADE, a mutation path this type never observes and so cannot renumber
    // for. {0,1,2} can become {0,2} that way, and a later appendToPlaylist correctly
    // continues from MAX(position)+1 = 3, leaving {0,2,3} — unique and strictly increasing,
    // but not dense. That's fine: nothing in the app depends on density, only on order.

    public func playlistTracks(id: Int64) throws -> [Track] {
        let sql = """
        SELECT \(LibrarySchema.trackColumns.replacingOccurrences(of: "id,", with: "t.id,"))
        FROM playlist_items i
        JOIN tracks t ON t.id = i.track_id
        WHERE i.playlist_id = ?1
        ORDER BY i.position
        """
        return try read { db in
            let st = try self.statement(sql, db)
            defer { st.reset() }
            st.bind(1, int: id)
            var out: [Track] = []
            while try st.step() { out.append(Self.decodeTrack(st)) }
            return out
        }
    }

    public func appendToPlaylist(id: Int64, trackIDs: [Int64]) throws {
        guard !trackIDs.isEmpty else { return }
        let sql = """
        INSERT INTO playlist_items (playlist_id, track_id, position)
        VALUES (?1, ?2,
                (SELECT IFNULL(MAX(position), -1) + 1 FROM playlist_items WHERE playlist_id = ?1))
        """
        try write { db in
            try db.inSavepoint {
                let st = try self.statement(sql, db)
                defer { st.reset() }
                for trackID in trackIDs {
                    st.reset()
                    st.bind(1, int: id)
                    st.bind(2, int: trackID)
                    try st.run()
                }
                return .commit
            }
        }
    }

    public func setPlaylistItems(id: Int64, trackIDs: [Int64]) throws {
        try write { db in
            try db.inSavepoint {
                let clear = try self.statement(
                    "DELETE FROM playlist_items WHERE playlist_id = ?1", db)
                clear.reset()
                clear.bind(1, int: id)
                try clear.run()
                clear.reset()

                guard !trackIDs.isEmpty else { return .commit }
                let insert = try self.statement("""
                    INSERT INTO playlist_items (playlist_id, track_id, position)
                    VALUES (?1, ?2, ?3)
                    """, db)
                defer { insert.reset() }
                for (position, trackID) in trackIDs.enumerated() {
                    insert.reset()
                    insert.bind(1, int: id)
                    insert.bind(2, int: trackID)
                    insert.bind(3, int: Int64(position))
                    try insert.run()
                }
                return .commit
            }
        }
    }
}
