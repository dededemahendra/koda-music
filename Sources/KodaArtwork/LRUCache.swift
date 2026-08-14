import Foundation

/// A least-recently-used map with O(1) hit, insert and evict.
///
/// The list is intrusive: every node carries the keys of its neighbours, so a hit on a
/// 2,000-entry cache costs the same as a hit on ten. The obvious `[Key]` ordering array
/// looks simpler but turns every cache hit into a linear scan, which is exactly the cost
/// a grid of album covers pays hardest.
struct LRUCache<Key: Hashable, Value> {
    private struct Node {
        var value: Value
        var newer: Key?   // towards the most recently used end
        var older: Key?
    }

    private var nodes: [Key: Node] = [:]
    private var mostRecent: Key?
    private var leastRecent: Key?

    let capacity: Int

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    var count: Int { nodes.count }

    /// Look up and mark as most recently used.
    mutating func value(forKey key: Key) -> Value? {
        guard let node = nodes[key] else { return nil }
        promote(key)
        return node.value
    }

    /// Look up without disturbing the ordering.
    func peek(_ key: Key) -> Value? { nodes[key]?.value }

    /// Insert or replace, evicting from the cold end until the cache fits.
    @discardableResult
    mutating func set(_ value: Value, forKey key: Key) -> [Value] {
        if nodes[key] != nil {
            nodes[key]!.value = value
            promote(key)
            return []
        }

        nodes[key] = Node(value: value, newer: nil, older: mostRecent)
        if let previousHead = mostRecent { nodes[previousHead]!.newer = key }
        mostRecent = key
        if leastRecent == nil { leastRecent = key }

        var evicted: [Value] = []
        while nodes.count > capacity, let victim = leastRecent {
            if let value = remove(victim) { evicted.append(value) }
        }
        return evicted
    }

    @discardableResult
    mutating func remove(_ key: Key) -> Value? {
        guard let node = nodes.removeValue(forKey: key) else { return nil }
        unlink(node, key: key)
        return node.value
    }

    mutating func removeAll() {
        nodes.removeAll()
        mostRecent = nil
        leastRecent = nil
    }

    // MARK: - List surgery

    private mutating func unlink(_ node: Node, key: Key) {
        if let newer = node.newer {
            nodes[newer]!.older = node.older
        } else {
            mostRecent = node.older
        }
        if let older = node.older {
            nodes[older]!.newer = node.newer
        } else {
            leastRecent = node.newer
        }
    }

    private mutating func promote(_ key: Key) {
        guard mostRecent != key, let node = nodes[key] else { return }
        unlink(node, key: key)
        nodes[key]!.newer = nil
        nodes[key]!.older = mostRecent
        if let previousHead = mostRecent { nodes[previousHead]!.newer = key }
        mostRecent = key
        if leastRecent == nil { leastRecent = key }
    }
}
