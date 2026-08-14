import Foundation
import CoreGraphics
import CryptoKit
import KodaCore

/// Content-addressed artwork store.
///
/// Covers are keyed by a hash of their bytes, so an album's twelve tracks all resolve to
/// one file on disk and one decoded image in memory. Everything is decoded off the main
/// thread at the size actually being drawn, never full size, and concurrent requests for
/// the same image collapse into a single decode.
public final class ArtworkCache: ArtworkCaching {

    /// The instance the app wires into its views. Modules that want their own (tests,
    /// previews) can construct one against a temporary directory.
    public static let shared = ArtworkCache()

    /// Where full-size originals live: `<Application Support>/co.sistercreatives.koda/artwork`.
    public let directory: URL
    /// Downsampled thumbnails, so a relaunch reads a 64px PNG instead of redecoding a cover.
    public let thumbnailDirectory: URL

    private let engine: Engine

    public init(directory: URL? = nil, thumbnailCapacity: Int = 2_000, fullCapacity: Int = 4) {
        let base = directory ?? ArtworkCache.defaultDirectory()
        let thumbs = base.appendingPathComponent("thumbnails", isDirectory: true)
        self.directory = base
        self.thumbnailDirectory = thumbs

        let manager = FileManager.default
        try? manager.createDirectory(at: base, withIntermediateDirectories: true)
        try? manager.createDirectory(at: thumbs, withIntermediateDirectories: true)

        self.engine = Engine(
            originals: base, thumbnails: thumbs,
            thumbnailCapacity: thumbnailCapacity, fullCapacity: fullCapacity
        )
    }

    public static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support
            .appendingPathComponent("co.sistercreatives.koda", isDirectory: true)
            .appendingPathComponent("artwork", isDirectory: true)
    }

    // MARK: - ArtworkCaching

    /// Hash the bytes, write them once, return the key. Identical bytes always give the
    /// same key, so storing the same cover twelve times costs one write.
    public func store(_ data: Data) async -> String {
        let key = await Task.detached(priority: .utility) { ArtworkCache.key(for: data) }.value
        guard !data.isEmpty else { return key }
        await engine.persist(data, key: key)
        return key
    }

    public func thumbnail(for key: String, maxPixel: Int) async -> CGImageRef? {
        guard let key = ArtworkCache.sanitised(key) else { return nil }
        return await engine.thumbnail(key: key, maxPixel: maxPixel)
    }

    public func full(for key: String) async -> CGImageRef? {
        guard let key = ArtworkCache.sanitised(key) else { return nil }
        return await engine.full(key: key)
    }

    // MARK: - Extras the now-playing view uses

    /// Dominant colour of the cover, biased away from black and white so it works as an
    /// ambient background behind text.
    public func averageColour(for key: String) async -> (r: Double, g: Double, b: Double)? {
        guard let key = ArtworkCache.sanitised(key) else { return nil }
        guard let colour = await engine.averageColour(key: key) else { return nil }
        return (colour.r, colour.g, colour.b)
    }

    /// The original bytes, for handing to the system now-playing panel.
    public func data(for key: String) async -> Data? {
        guard let key = ArtworkCache.sanitised(key) else { return nil }
        return await engine.originalData(key: key)
    }

    /// File URL of the stored original. The file may not exist.
    public func fileURL(for key: String) -> URL {
        directory.appendingPathComponent(key, isDirectory: false)
    }

    /// Drop everything held in memory, and optionally the files as well.
    public func clear(removingFiles: Bool = true) async {
        await engine.clear(removingFiles: removingFiles)
    }

    public func statistics() async -> Statistics {
        await engine.statistics()
    }

    public struct Statistics: Sendable, Equatable {
        public var memoryHits: Int = 0
        public var diskThumbnailHits: Int = 0
        public var decodes: Int = 0
        public var coalescedRequests: Int = 0
        public var thumbnailsResident: Int = 0
        public var fullImagesResident: Int = 0
        public var decodeMilliseconds: Double = 0
    }

    // MARK: - Keys

    /// SHA-256 of the bytes, truncated to 20 hex characters. Ten bytes of a strong hash is
    /// far more than a music library needs to avoid a collision, and it keeps the key
    /// short enough to sit comfortably in a database column and a file name.
    public static func key(for data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    /// Keys come back from the database, so treat them as untrusted: anything that is not
    /// plain hex could escape the cache directory.
    static func sanitised(_ key: String) -> String? {
        guard !key.isEmpty, key.count <= 64 else { return nil }
        for character in key.unicodeScalars {
            let isHex = (character.value >= 48 && character.value <= 57)
                || (character.value >= 97 && character.value <= 102)
            if !isHex { return nil }
        }
        return key
    }

    /// Round a requested size up to a 32px bucket so two layouts that differ by a few
    /// points still share one cache entry. Never below 64: a retina 32pt cell needs it.
    static func bucket(_ maxPixel: Int) -> Int {
        let stepped = Int((Double(max(1, maxPixel)) / 32).rounded(.up)) * 32
        return max(64, stepped)
    }
}

// MARK: - Engine

/// All mutable state lives here. The actor serialises bookkeeping; the decodes themselves
/// run in detached tasks on the cooperative pool, so the actor is never blocked on ImageIO
/// and never runs a decode on the main thread.
private actor Engine {
    private struct ThumbKey: Hashable {
        let key: String
        let pixel: Int
    }

    struct Colour: Sendable {
        var r: Double
        var g: Double
        var b: Double
    }

    private let originals: URL
    private let thumbnails: URL

    private var thumbCache: LRUCache<ThumbKey, CGImage>
    private var fullCache: LRUCache<String, CGImage>
    private var colourCache: LRUCache<String, Colour>

    private var inFlightThumb: [ThumbKey: Task<DecodeOutcome, Never>] = [:]
    private var inFlightFull: [String: Task<DecodeOutcome, Never>] = [:]
    private var inFlightColour: [String: Task<Colour?, Never>] = [:]
    private var inFlightWrite: [String: Task<Bool, Never>] = [:]

    /// Keys we have already written this session, so a rescan skips the file check.
    private var written: Set<String> = []
    private var stats = ArtworkCache.Statistics()

    init(originals: URL, thumbnails: URL, thumbnailCapacity: Int, fullCapacity: Int) {
        self.originals = originals
        self.thumbnails = thumbnails
        self.thumbCache = LRUCache(capacity: thumbnailCapacity)
        self.fullCache = LRUCache(capacity: fullCapacity)
        self.colourCache = LRUCache(capacity: 512)
    }

    // MARK: Paths

    private func originalURL(_ key: String) -> URL {
        originals.appendingPathComponent(key, isDirectory: false)
    }

    private func thumbnailURL(_ key: String, pixel: Int) -> URL {
        thumbnails.appendingPathComponent("\(key)-\(pixel).png", isDirectory: false)
    }

    // MARK: Writing

    func persist(_ data: Data, key: String) async {
        if written.contains(key) { return }
        if let running = inFlightWrite[key] {
            _ = await running.value
            return
        }

        let url = originalURL(key)
        let task = Task<Bool, Never>.detached(priority: .utility) {
            let manager = FileManager.default
            if manager.fileExists(atPath: url.path) { return true }
            do {
                try data.write(to: url, options: .atomic)
                return true
            } catch {
                return false
            }
        }
        inFlightWrite[key] = task
        let stored = await task.value
        inFlightWrite[key] = nil
        if stored { written.insert(key) }
    }

    func originalData(key: String) async -> Data? {
        let url = originalURL(key)
        return await Task.detached(priority: .utility) {
            try? Data(contentsOf: url, options: .mappedIfSafe)
        }.value
    }

    // MARK: Thumbnails

    func thumbnail(key: String, maxPixel: Int) async -> CGImage? {
        let pixel = ArtworkCache.bucket(maxPixel)
        let cacheKey = ThumbKey(key: key, pixel: pixel)

        if let hit = thumbCache.value(forKey: cacheKey) {
            stats.memoryHits += 1
            return hit
        }
        if let running = inFlightThumb[cacheKey] {
            stats.coalescedRequests += 1
            return await running.value.image
        }

        let source = originalURL(key)
        let thumbFile = thumbnailURL(key, pixel: pixel)
        let task = Task<DecodeOutcome, Never>.detached(priority: .utility) {
            let manager = FileManager.default
            if manager.fileExists(atPath: thumbFile.path) {
                let start = DispatchTime.now().uptimeNanoseconds
                if let image = downsampledImage(at: thumbFile, maxPixel: pixel) {
                    return DecodeOutcome(
                        image: image, servedFromDiskThumbnail: true,
                        nanoseconds: DispatchTime.now().uptimeNanoseconds - start
                    )
                }
                // Corrupt or truncated thumbnail: throw it away and fall back to the original.
                try? manager.removeItem(at: thumbFile)
            }
            let start = DispatchTime.now().uptimeNanoseconds
            guard let image = downsampledImage(at: source, maxPixel: pixel) else {
                return DecodeOutcome(image: nil)
            }
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            writePNG(image, to: thumbFile)
            return DecodeOutcome(image: image, nanoseconds: elapsed)
        }

        inFlightThumb[cacheKey] = task
        let outcome = await task.value
        inFlightThumb[cacheKey] = nil
        record(outcome)

        if let image = outcome.image {
            thumbCache.set(image, forKey: cacheKey)
        }
        stats.thumbnailsResident = thumbCache.count
        return outcome.image
    }

    // MARK: Full size

    func full(key: String) async -> CGImage? {
        if let hit = fullCache.value(forKey: key) {
            stats.memoryHits += 1
            return hit
        }
        if let running = inFlightFull[key] {
            stats.coalescedRequests += 1
            return await running.value.image
        }

        let source = originalURL(key)
        let task = Task<DecodeOutcome, Never>.detached(priority: .userInitiated) {
            let start = DispatchTime.now().uptimeNanoseconds
            let image = fullImage(at: source)
            return DecodeOutcome(
                image: image, nanoseconds: DispatchTime.now().uptimeNanoseconds - start
            )
        }

        inFlightFull[key] = task
        let outcome = await task.value
        inFlightFull[key] = nil
        record(outcome)

        if let image = outcome.image {
            fullCache.set(image, forKey: key)
        }
        stats.fullImagesResident = fullCache.count
        return outcome.image
    }

    // MARK: Average colour

    func averageColour(key: String) async -> Colour? {
        if let hit = colourCache.value(forKey: key) {
            stats.memoryHits += 1
            return hit
        }
        if let running = inFlightColour[key] {
            stats.coalescedRequests += 1
            return await running.value
        }

        let source = originalURL(key)
        let smallThumb = thumbnailURL(key, pixel: 64)
        let task = Task<Colour?, Never>.detached(priority: .utility) {
            if let colour = dominantColour(at: source) {
                return Colour(r: colour.r, g: colour.g, b: colour.b)
            }
            // Original gone but a thumbnail survives: good enough for a background tint.
            if let colour = dominantColour(at: smallThumb) {
                return Colour(r: colour.r, g: colour.g, b: colour.b)
            }
            return nil
        }

        inFlightColour[key] = task
        let colour = await task.value
        inFlightColour[key] = nil
        if let colour {
            colourCache.set(colour, forKey: key)
        }
        return colour
    }

    // MARK: Housekeeping

    func clear(removingFiles: Bool) async {
        thumbCache.removeAll()
        fullCache.removeAll()
        colourCache.removeAll()
        written.removeAll()
        stats = ArtworkCache.Statistics()

        guard removingFiles else { return }
        let originals = self.originals
        let thumbnails = self.thumbnails
        await Task.detached(priority: .utility) {
            let manager = FileManager.default
            let contents = (try? manager.contentsOfDirectory(
                at: originals, includingPropertiesForKeys: nil
            )) ?? []
            for url in contents where url.lastPathComponent != "thumbnails" {
                try? manager.removeItem(at: url)
            }
            try? manager.removeItem(at: thumbnails)
            try? manager.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        }.value
    }

    func statistics() -> ArtworkCache.Statistics {
        var current = stats
        current.thumbnailsResident = thumbCache.count
        current.fullImagesResident = fullCache.count
        return current
    }

    private func record(_ outcome: DecodeOutcome) {
        guard outcome.image != nil else { return }
        stats.decodes += 1
        stats.decodeMilliseconds += Double(outcome.nanoseconds) / 1_000_000
        if outcome.servedFromDiskThumbnail { stats.diskThumbnailHits += 1 }
    }
}
