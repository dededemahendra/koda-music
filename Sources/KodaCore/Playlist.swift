import Foundation

/// A user-made playlist. The only entity in the library the user creates rather than
/// the scanner, which is why it is stored rather than derived like Album and Artist.
public struct Playlist: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var name: String
    /// Where it sits in the sidebar. The user owns this order, so it is stored.
    public var position: Int
    public var trackCount: Int
    public var duration: Double

    public init(id: Int64, name: String, position: Int = 0,
                trackCount: Int = 0, duration: Double = 0) {
        self.id = id; self.name = name; self.position = position
        self.trackCount = trackCount; self.duration = duration
    }
}
