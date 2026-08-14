import Foundation
import KodaCore

/// A metadata reader that can be asked to skip artwork during a bulk scan.
///
/// `MetadataReading.read(url:)` always returns the embedded cover, which means a
/// twelve-track album decodes the same JPEG twelve times. A reader that adopts this
/// refinement lets `LibraryScanner` read tags only for the bulk pass and pull the
/// cover once per album. Adoption is optional: when the reader does not conform,
/// the scanner falls back to `read(url:)` and simply stores the cover once per album
/// instead of once per track.
public protocol ArtworkOptionalMetadataReading: MetadataReading {
    func read(url: URL, includeArtwork: Bool) throws -> RawMetadata
}

/// Resolves one artwork cache key per album, no matter how many tracks the album has.
///
/// Several extraction threads hit the same album at once, so this is a single-flight
/// cache: the first caller for an album does the decode and the cache store, everyone
/// else waits on the condition and takes the same key. Fully synchronous — it is called
/// from the scanner's own thread pool, never from the cooperative pool.
final class AlbumArtworkResolver {

    private let metadata: MetadataReading
    private let bulkReader: ArtworkOptionalMetadataReading?
    private let artwork: ArtworkCaching

    private let condition = NSCondition()
    /// Final answers. The inner optional is the key; `.some(nil)` means "this album
    /// genuinely has no cover, stop looking".
    private var resolved: [String: String?] = [:]
    private var attempts: [String: Int] = [:]
    private var inFlight = Set<String>()

    /// An album's first track is often the one missing a cover. Try a few of its
    /// tracks before writing the album off as artless.
    private let maxAttempts = 3

    init(metadata: MetadataReading, artwork: ArtworkCaching) {
        self.metadata = metadata
        self.bulkReader = metadata as? ArtworkOptionalMetadataReading
        self.artwork = artwork
    }

    /// `embedded` is the artwork the bulk pass already had in hand, if any. When it is
    /// nil and the reader supports artwork-free reads, this re-reads `source` — which is
    /// why it happens once per album rather than once per track.
    func key(album: String, source: URL, embedded: Data?) -> String? {
        condition.lock()
        while true {
            if let final = resolved[album] { condition.unlock(); return final }
            if !inFlight.contains(album) { break }
            condition.wait()
        }
        let priorAttempts = attempts[album] ?? 0
        inFlight.insert(album)
        condition.unlock()

        var key: String?
        var data = embedded
        if data == nil, bulkReader != nil {
            data = try? metadata.read(url: source).artworkData
        }
        if let data, !data.isEmpty {
            key = storeSynchronously(data)
        }

        condition.lock()
        inFlight.remove(album)
        if let key {
            resolved[album] = .some(key)
        } else if priorAttempts + 1 >= maxAttempts {
            resolved[album] = .some(nil)
        } else {
            attempts[album] = priorAttempts + 1
        }
        condition.broadcast()
        condition.unlock()
        return key
    }

    /// Bridge to the async cache. Blocking here is safe: the caller is one of the
    /// scanner's own pool threads, so nothing on the cooperative pool is held up.
    private func storeSynchronously(_ data: Data) -> String? {
        let box = ResultBox()
        let done = DispatchSemaphore(value: 0)
        let cache = artwork
        Task.detached(priority: .utility) {
            box.value = await cache.store(data)
            done.signal()
        }
        done.wait()
        return box.value
    }

    private final class ResultBox {
        var value: String?
    }
}
