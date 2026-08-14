import Foundation

/// Which track rows are selected, and in what order they appear on screen.
///
/// `context` is the displayed list the selection was made in. It is stored because a
/// drag has to be expanded *in screen order*: SwiftUI's `.draggable` carries only the
/// one row the pointer went down on, so the drop handler is the only place the rest of
/// the selection can be recovered, and a Set has no order to recover it in.
public struct TrackSelection: Equatable, Sendable {
    public private(set) var ids: Set<Int64> = []
    public private(set) var context: [Int64] = []
    /// Where a shift-click measures from.
    public private(set) var anchor: Int64?

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }
    public var count: Int { ids.count }
    public func contains(_ id: Int64) -> Bool { ids.contains(id) }

    /// Plain click.
    public mutating func replace(with id: Int64, in context: [Int64]) {
        self.context = context
        ids = [id]
        anchor = id
    }

    /// Command-click.
    public mutating func toggle(_ id: Int64, in context: [Int64]) {
        self.context = context
        if ids.contains(id) {
            ids.remove(id)
            // Re-electing a survivor would be a guess: `ids` is an unordered Set, so
            // "the new anchor" would be arbitrary and would vary between runs. Clearing
            // it means a subsequent shift-click starts a fresh anchor at the clicked row
            // (see `extend`'s fallback to `replace`) rather than extending from somewhere
            // the user never chose.
            if anchor == id { anchor = nil }
        } else {
            ids.insert(id)
            anchor = id
        }
    }

    /// Shift-click: everything between the anchor and here, replacing what was there.
    public mutating func extend(to id: Int64, in context: [Int64]) {
        self.context = context
        guard let anchor, let from = context.firstIndex(of: anchor),
              let to = context.firstIndex(of: id) else {
            replace(with: id, in: context)
            return
        }
        let range = from <= to ? from...to : to...from
        ids = Set(context[range])
    }

    public mutating func clear() {
        ids = []
        anchor = nil
    }

    /// What a drag that started on `id` should actually carry.
    ///
    /// Dragging a row that is part of the selection drags the selection; dragging any
    /// other row drags only that row and does not disturb the selection. This is the
    /// only place the rest of a multi-row drag can be recovered, because the payload
    /// itself carries one row.
    public func expanded(dragged id: Int64) -> [Int64] {
        guard ids.contains(id) else { return [id] }
        let selected = ids
        return context.filter { selected.contains($0) }
    }
}
