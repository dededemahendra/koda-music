import Foundation
import KodaCore

/// The pasteboard payloads Koda drags.
///
/// Deliberately `String`. A custom `UTType` was tried and never reached the pasteboard
/// layer: with a `Transferable` declaring one, `registeredDraggedTypes` still reported
/// only `public.data`, so the drop never matched. A String transfers as
/// `public.utf8-plain-text`, which always arrives, and the prefix is what tells Koda's
/// own drags apart from any other text that happens to land on a drop target.
enum TrackDrag {
    static let trackPrefix = "koda-tracks:"
    static let playlistPrefix = "koda-playlist:"
    static let queuePositionPrefix = "koda-queue-position:"

    static func encode(tracks ids: [Int64]) -> String {
        trackPrefix + ids.map(String.init).joined(separator: ",")
    }

    static func decodeTracks(_ payload: String) -> [Int64]? {
        guard payload.hasPrefix(trackPrefix) else { return nil }
        let body = payload.dropFirst(trackPrefix.count)
        guard !body.isEmpty else { return nil }
        var out: [Int64] = []
        for part in body.split(separator: ",") {
            guard let value = Int64(part) else { return nil }
            out.append(value)
        }
        return out.isEmpty ? nil : out
    }

    static func encode(playlist id: Int64) -> String {
        playlistPrefix + String(id)
    }

    static func decodePlaylist(_ payload: String) -> Int64? {
        guard payload.hasPrefix(playlistPrefix) else { return nil }
        return Int64(payload.dropFirst(playlistPrefix.count))
    }

    /// A row of the queue drag carries where it sits, not what it is: the same track can
    /// be in the queue twice and those are two different rows.
    ///
    /// Its own prefix rather than reusing the track one, because a position is meaningless
    /// anywhere else. Sharing the prefix would let a queue row dropped on a playlist add
    /// whichever tracks happened to have those ids.
    static func encode(queuePosition index: Int) -> String {
        queuePositionPrefix + String(index)
    }

    static func decodeQueuePosition(_ payload: String) -> Int? {
        guard payload.hasPrefix(queuePositionPrefix) else { return nil }
        return Int(payload.dropFirst(queuePositionPrefix.count))
    }

    /// The whole selection when the dragged row belongs to it, otherwise just that row.
    static func payload(for id: Int64, selection: TrackSelection) -> String {
        encode(tracks: selection.expanded(dragged: id))
    }
}
