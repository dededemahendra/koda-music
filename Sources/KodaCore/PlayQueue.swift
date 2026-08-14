import Foundation

/// `items` with the entries at `from` lifted out and reinserted before what was at
/// `destination`. The same semantics SwiftUI's onMove uses, written out so a LazyVStack
/// (which has no onMove) can reorder too, and so the rule can be tested.
public func kodaMoved<T>(_ items: [T], from source: IndexSet, to destination: Int) -> [T] {
    let moving = source.compactMap { $0 >= 0 && $0 < items.count ? items[$0] : nil }
    guard !moving.isEmpty else { return items }
    var remaining: [T] = []
    remaining.reserveCapacity(items.count - moving.count)
    var insertAt = 0
    for (index, item) in items.enumerated() {
        if source.contains(index) {
            if index < destination { insertAt -= 1 }
        } else {
            remaining.append(item)
        }
    }
    insertAt += min(max(destination, 0), items.count)
    remaining.insert(contentsOf: moving, at: min(max(insertAt, 0), remaining.count))
    return remaining
}

/// The play queue as a value.
///
/// `tracks` is the queue in the order it was queued. `order` is a permutation of its
/// indices: the identity when shuffle is off, a fixed shuffle when it is on. A *fixed*
/// shuffle rather than a random pick each time is what makes stepping backward coherent
/// and stops a track repeating before the rest of the queue has been heard.
///
/// `position` indexes `order`, never `tracks`. Every public accessor speaks in play
/// order, because that is the order the queue panel shows and the user reasons about.
///
/// No AppKit, AVFoundation, SwiftUI or database dependency on purpose: this is arithmetic
/// over two arrays, so shuffle order, repeat behaviour and edit mechanics can be tested
/// without a window or an audio device.
public struct PlayQueue: Equatable, Sendable {

    public private(set) var tracks: [Track] = []
    public private(set) var order: [Int] = []
    public private(set) var position: Int = -1

    public init() {}

    public var isEmpty: Bool { order.isEmpty }

    public var current: Track? {
        guard position >= 0, position < order.count else { return nil }
        let index = order[position]
        guard index >= 0, index < tracks.count else { return nil }
        return tracks[index]
    }

    /// The queue as it will actually be heard.
    public var orderedTracks: [Track] {
        order.compactMap { $0 >= 0 && $0 < tracks.count ? tracks[$0] : nil }
    }

    public var upNext: [Track] {
        guard position >= 0, position + 1 < order.count else { return [] }
        return order[(position + 1)...].compactMap {
            $0 >= 0 && $0 < tracks.count ? tracks[$0] : nil
        }
    }

    // MARK: - Loading

    /// `shuffle` reorders the tracks that are not the starting one, in place. It defaults
    /// to the system shuffle; it is a parameter (rather than a bare `.shuffled()` call)
    /// so tests can hand in a deterministic permutation and assert on a known result
    /// instead of only a property that happens to hold for any random draw.
    public mutating func load(
        _ newTracks: [Track], startingAt index: Int, shuffled: Bool,
        shuffledBy shuffle: (inout [Int]) -> Void = { $0.shuffle() }
    ) {
        tracks = newTracks
        guard !tracks.isEmpty else {
            order = []
            position = -1
            return
        }
        let start = max(0, min(index, tracks.count - 1))
        if shuffled {
            var rest = Array(tracks.indices)
            rest.remove(at: start)
            shuffle(&rest)
            order = [start] + rest
            position = 0
        } else {
            order = Array(tracks.indices)
            position = start
        }
    }

    /// Turn shuffle on or off around whatever is playing now.
    public mutating func reshuffle(
        _ shuffled: Bool, shuffledBy shuffle: (inout [Int]) -> Void = { $0.shuffle() }
    ) {
        guard !tracks.isEmpty else { return }
        let anchor = (position >= 0 && position < order.count) ? order[position] : 0
        load(tracks, startingAt: anchor, shuffled: shuffled, shuffledBy: shuffle)
    }

    // MARK: - Advancing

    /// The position that plays after the current one, or nil when the queue is done.
    ///
    /// `honourRepeatOne` separates the automatic advance (repeat-one replays the same
    /// track forever) from a deliberate skip (repeat-one still moves the caller on to
    /// the next track). At the end of the queue, only repeat-all wraps back to the
    /// start; repeat-one does not itself imply wrapping, because it is about replaying
    /// one track, not cycling the whole queue.
    public func followingPosition(repeatMode: RepeatMode, honourRepeatOne: Bool) -> Int? {
        guard !order.isEmpty, position >= 0 else { return nil }
        if honourRepeatOne && repeatMode == .one { return position }
        let next = position + 1
        if next < order.count { return next }
        return repeatMode == .all ? 0 : nil
    }

    /// Move the playhead directly, e.g. to whatever `followingPosition` returned, or to
    /// retrace the shuffled order backwards for a "previous" command.
    public mutating func seekPosition(to newPosition: Int) {
        guard !order.isEmpty else { return }
        position = max(0, min(newPosition, order.count - 1))
    }

    // MARK: - Editing

    /// Queue `newTracks` to play immediately after the current one.
    public mutating func insertNext(_ newTracks: [Track]) {
        guard !newTracks.isEmpty else { return }
        let base = tracks.count
        tracks.append(contentsOf: newTracks)
        let inserted = Array(base..<tracks.count)
        // Always after `position`, so the playhead's index is untouched.
        let at = position < 0 ? 0 : position + 1
        order.insert(contentsOf: inserted, at: min(at, order.count))
    }

    public mutating func append(_ newTracks: [Track]) {
        guard !newTracks.isEmpty else { return }
        let base = tracks.count
        tracks.append(contentsOf: newTracks)
        order.append(contentsOf: base..<tracks.count)
    }

    /// Remove entries by their position in play order.
    /// - Returns: true when the track that was playing has been removed, so the caller
    ///   knows it has to start something else rather than only redraw.
    @discardableResult
    public mutating func remove(orderedIndices: IndexSet) -> Bool {
        guard !orderedIndices.isEmpty, !order.isEmpty else { return false }
        let lostCurrent = orderedIndices.contains(position)

        var newOrder: [Int] = []
        var newPosition = position
        for (i, trackIndex) in order.enumerated() {
            if orderedIndices.contains(i) {
                if i < position { newPosition -= 1 }
            } else {
                newOrder.append(trackIndex)
            }
        }

        // Compact `tracks` in its own order, not in play order: turning shuffle off
        // afterwards has to restore the order things were queued in.
        let kept = Set(newOrder)
        var remap: [Int: Int] = [:]
        var newTracks: [Track] = []
        for (i, track) in tracks.enumerated() where kept.contains(i) {
            remap[i] = newTracks.count
            newTracks.append(track)
        }

        order = newOrder.compactMap { remap[$0] }
        tracks = newTracks
        if order.isEmpty {
            position = -1
        } else {
            // When the current track went, the playhead lands on whatever took its place.
            position = max(0, min(newPosition, order.count - 1))
        }
        return lostCurrent
    }

    /// Reorder by play-order index. The playhead follows its track, not its index.
    public mutating func move(orderedIndices: IndexSet, to destination: Int) {
        guard !orderedIndices.isEmpty, !order.isEmpty else { return }
        let playingIndex = (position >= 0 && position < order.count) ? order[position] : nil
        order = kodaMoved(order, from: orderedIndices, to: destination)
        if let playingIndex, let found = order.firstIndex(of: playingIndex) {
            position = found
        }
    }

    // MARK: - Library and session

    /// A rescan can rewrite tags underneath a queue that is already playing. Swap the
    /// stale copies for the fresh ones without disturbing the play order.
    public mutating func refresh(from lookup: [URL: Track]) {
        guard !tracks.isEmpty else { return }
        tracks = tracks.map { lookup[$0.url] ?? $0 }
    }

    /// Restore a saved session. A partial restore would silently reorder the queue, so
    /// this takes it whole or not at all.
    @discardableResult
    public mutating func restore(tracks newTracks: [Track], order newOrder: [Int],
                                 position newPosition: Int) -> Bool {
        guard !newTracks.isEmpty,
              newOrder.count == newTracks.count,
              Set(newOrder) == Set(0..<newTracks.count),
              newPosition >= 0, newPosition < newOrder.count
        else { return false }
        tracks = newTracks
        order = newOrder
        position = newPosition
        return true
    }
}
