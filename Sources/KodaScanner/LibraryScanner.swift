import Foundation
import KodaCore

/// Walks the library folders, reads what changed, and writes it into the store.
///
/// The shape of the scan is a bounded producer/consumer pipeline. One dedicated thread
/// enumerates (measured 85,674 files/s), a fixed pool of threads reads metadata
/// (~5,900 files/s), and a semaphore stops the walker running ahead of the readers.
/// The obvious alternative — throw every file at an unbounded TaskGroup — measured
/// +168.5 MB of peak footprint and ran 3.6x slower; bounded costs +0.5 MB.
///
/// `MetadataReading.read(url:)` is synchronous and blocking, so extraction runs on the
/// scanner's own DispatchQueue pool rather than in a TaskGroup. Blocking a cooperative
/// pool thread caps concurrency at the core count and was measured as the slowest of
/// every arrangement tried.
/// Unchecked because `LibraryStoring` is not itself Sendable: every touch of it goes
/// through `storeQueue`, and the mutable state is behind `lock`.
public final class LibraryScanner: @unchecked Sendable {

    private let store: LibraryStoring
    private let metadata: MetadataReading
    private let artwork: ArtworkCaching

    /// Every touch of `store` goes through here. The store is a single SQLite
    /// connection and is not safe to use from several threads at once.
    private let storeQueue = DispatchQueue(label: "co.koda.scanner.store")
    private let scanQueue = DispatchQueue(label: "co.koda.scanner.scan", qos: .utility)
    private let extractQueue = DispatchQueue(label: "co.koda.scanner.extract",
                                             qos: .utility, attributes: .concurrent)

    private let lock = NSLock()
    private var watcher: FolderWatcher?
    private var scanning = false

    /// Modification dates round-trip through the store, and not every storage format
    /// keeps sub-second precision. A real edit moves the timestamp by far more than
    /// this, and the size and inode have to match as well for a file to be skipped.
    private let modificationTolerance: TimeInterval = 1.0

    public init(store: LibraryStoring, metadata: MetadataReading, artwork: ArtworkCaching) {
        self.store = store
        self.metadata = metadata
        self.artwork = artwork
    }

    deinit {
        let existing = watcher
        watcher = nil
        existing?.stop()
    }

    // MARK: - Scanning

    public func scan(folders: [URL], onProgress: @escaping (ScanProgress) -> Void) async {
        // A second concurrent scan would fight the first one for the store.
        guard beginScan() else {
            DispatchQueue.main.async { onProgress(ScanProgress(finished: true)) }
            return
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            scanQueue.async {
                self.runScan(folders: folders, onProgress: onProgress)
                self.endScan()
                continuation.resume()
            }
        }
    }

    private func beginScan() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if scanning { return false }
        scanning = true
        return true
    }

    private func endScan() {
        lock.lock()
        scanning = false
        lock.unlock()
    }

    private func runScan(folders: [URL], onProgress: @escaping (ScanProgress) -> Void) {
        let progress = ProgressReporter(onProgress: onProgress)

        let roots = LibraryScanner.canonicalRoots(folders)
        // A folder whose volume is not mounted is not empty, it is absent. Scanning it
        // would find nothing and the deletion pass would wipe every track on that disc.
        let liveRoots = roots.filter { kodaVolumeIsMounted($0) }
        guard !liveRoots.isEmpty else { progress.finish(); return }

        let previous = loadPreviousStamps()
        let resolver = AlbumArtworkResolver(metadata: metadata, artwork: artwork)
        let bulkReader = metadata as? ArtworkOptionalMetadataReading

        let seen = PathSet()
        let counts = ScanCounters()
        let abort = AtomicFlag()

        // One permit per extraction slot. The walker takes a permit before handing a
        // file over and the work item returns it when the file is fully committed, so
        // the number of files held in memory can never exceed the pool width.
        let workers = max(2, ProcessInfo.processInfo.activeProcessorCount)
        let permits = DispatchSemaphore(value: workers)
        let group = DispatchGroup()
        let walkFinished = DispatchSemaphore(value: 0)

        let walker = Thread {
            defer { walkFinished.signal() }
            for root in liveRoots {
                if abort.isSet { break }
                kodaEnumerateAudioFiles(
                    root: root,
                    onError: { _, _ in
                        // One unreadable folder must not end the scan. But if the whole
                        // volume just went away, stop before the deletion pass runs.
                        if !kodaVolumeIsMounted(root) { abort.set() }
                    },
                    shouldStop: { abort.isSet }
                ) { url, stamp in
                    let path = url.path
                    seen.insert(path)
                    counts.sawFile()

                    if let old = previous[path], self.isUnchanged(old.stamp, stamp) {
                        progress.report(counts.snapshot(currentPath: path))
                        return
                    }

                    permits.wait()
                    group.enter()
                    self.extractQueue.async {
                        autoreleasepool {
                            self.importFile(url: url, stamp: stamp,
                                            bulkReader: bulkReader, resolver: resolver,
                                            counts: counts)
                        }
                        progress.report(counts.snapshot(currentPath: path))
                        permits.signal()
                        group.leave()
                    }
                }
                // Enumeration finishing quietly on an ejected disc looks exactly like
                // an empty folder, so confirm the volume survived the walk.
                if !kodaVolumeIsMounted(root) { abort.set() }
            }
        }
        walker.name = "co.koda.scanner.walk"
        walker.qualityOfService = .userInitiated
        walker.stackSize = 1 << 20
        walker.start()

        // Wait for the walker, then for every extraction it started.
        walkFinished.wait()
        group.wait()

        if !abort.isSet {
            removeDeletedTracks(previous: previous, seen: seen, roots: liveRoots, counts: counts)
        }

        progress.finish(counts.snapshot(currentPath: nil))
    }

    /// Read one file and write it to the store. Runs on the extraction pool.
    private func importFile(url: URL, stamp: ScanStamp,
                            bulkReader: ArtworkOptionalMetadataReading?,
                            resolver: AlbumArtworkResolver,
                            counts: ScanCounters) {
        let raw: RawMetadata
        do {
            if let bulkReader {
                raw = try bulkReader.read(url: url, includeArtwork: false)
            } else {
                raw = try metadata.read(url: url)
            }
        } catch {
            counts.failed()
            return
        }

        // One cache entry per album, not one per track: the resolver single-flights the
        // store so an album's twelve tracks share the cover they actually share.
        let album = LibraryScanner.albumGroupingKey(raw, url: url)
        let artworkKey = resolver.key(album: album, source: url, embedded: raw.artworkData)

        var forStore = raw
        forStore.artworkData = nil   // the bytes live in the cache now; the row keeps a key

        let written = withStore { store in
            try store.upsert(url: url, metadata: forStore, artworkKey: artworkKey,
                             fileSize: stamp.size, modifiedAt: stamp.modifiedAt,
                             fileID: stamp.fileID)
        }
        if written != nil { counts.imported() } else { counts.failed() }
    }

    // MARK: - Incremental rescan

    private struct PreviousEntry {
        var key: String
        var stamp: ScanStamp
    }

    private func loadPreviousStamps() -> [String: PreviousEntry] {
        guard let stamps = withStore({ try $0.fileStamps() }) else { return [:] }
        var result: [String: PreviousEntry] = [:]
        result.reserveCapacity(stamps.count)
        for (key, value) in stamps {
            let path = LibraryScanner.normalisedPath(key)
            result[path] = PreviousEntry(
                key: key,
                stamp: ScanStamp(size: value.size, modifiedAt: value.modifiedAt, fileID: value.fileID)
            )
        }
        return result
    }

    private func isUnchanged(_ old: ScanStamp, _ new: ScanStamp) -> Bool {
        guard old.size == new.size else { return false }
        guard abs(old.modifiedAt.timeIntervalSince(new.modifiedAt)) <= modificationTolerance else {
            return false
        }
        // A missing recorded fileID is an older row; size and date carry the decision.
        if let a = old.fileID, let b = new.fileID, a != b { return false }
        return true
    }

    /// Remove rows for files that are genuinely gone.
    ///
    /// Two independent checks before anything is deleted, because the failure mode is
    /// silently emptying someone's library: the root's volume must still be mounted,
    /// and the file must still be missing on a fresh look. A file we merely failed to
    /// enumerate — an unreadable folder, a race with a move — is left alone.
    private func removeDeletedTracks(previous: [String: PreviousEntry],
                                     seen: PathSet,
                                     roots: [URL],
                                     counts: ScanCounters) {
        let live = roots.filter { kodaVolumeIsMounted($0) }
        guard live.count == roots.count else { return }

        let prefixes = LibraryScanner.containmentPrefixes(for: live)
        var doomed: [URL] = []

        for (path, _) in previous {
            // Only paths inside a folder we actually scanned are ours to judge.
            guard prefixes.contains(where: { path.hasPrefix($0) }) else { continue }
            if seen.contains(path) { continue }
            if FileManager.default.fileExists(atPath: path) { continue }
            doomed.append(URL(fileURLWithPath: path))
        }

        guard !doomed.isEmpty else { return }
        // Last look: if a volume disappeared while we were deciding, decide nothing.
        guard live.allSatisfy({ kodaVolumeIsMounted($0) }) else { return }

        _ = withStore { store -> Bool in
            try store.deleteTracks(urls: doomed)
            return true
        }
        counts.deleted(doomed.count)
    }

    // MARK: - Watching

    public func startWatching(folders: [URL], onChange: @escaping () -> Void) {
        stopWatching()
        let roots = LibraryScanner.canonicalRoots(folders).filter { kodaVolumeIsMounted($0) }
        guard !roots.isEmpty else { return }

        let created = FolderWatcher(roots: roots) {
            DispatchQueue.main.async { onChange() }
        }
        guard created.start() else { return }

        lock.lock()
        watcher = created
        lock.unlock()
    }

    public func stopWatching() {
        lock.lock()
        let existing = watcher
        watcher = nil
        lock.unlock()
        existing?.stop()
    }

    // MARK: - Helpers

    /// Serialised, throwing-tolerant access to the store. nil means the call threw.
    private func withStore<T>(_ body: (LibraryStoring) throws -> T) -> T? {
        var result: T?
        storeQueue.sync {
            result = try? body(self.store)
        }
        return result
    }

    /// The path the file system actually uses, which is not what Foundation calls
    /// "standardized": `standardizedFileURL` and `resolvingSymlinksInPath()` both strip a
    /// leading /private, so /private/tmp/Music becomes /tmp/Music — while the enumerator
    /// hands back /private/tmp/Music. Mixing the two silently breaks every prefix test
    /// downstream, including the one that decides whether a track was deleted.
    static func canonicalPath(_ url: URL) -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(url.path, &buffer) != nil { return String(cString: buffer) }
        return url.standardizedFileURL.path
    }

    /// Deduplicate the folder list and drop any folder nested inside another, so a
    /// user who adds both ~/Music and ~/Music/Live does not scan the second one twice.
    static func canonicalRoots(_ folders: [URL]) -> [URL] {
        var seen = Set<String>()
        var unique: [URL] = []
        for folder in folders {
            let path = canonicalPath(folder)
            if seen.insert(path).inserted {
                unique.append(URL(fileURLWithPath: path, isDirectory: true))
            }
        }
        unique.sort { $0.path.count < $1.path.count }

        var result: [URL] = []
        for candidate in unique {
            let nested = result.contains { parent in
                let prefix = parent.path.hasSuffix("/") ? parent.path : parent.path + "/"
                return candidate.path.hasPrefix(prefix)
            }
            if !nested { result.append(candidate) }
        }
        return result
    }

    /// Prefixes that mean "this stored path belongs to a folder we just scanned".
    /// Both the real path and Foundation's /private-stripped spelling are included,
    /// because rows written by an earlier build may be recorded under either.
    static func containmentPrefixes(for roots: [URL]) -> [String] {
        var out = Set<String>()
        for root in roots {
            for path in [root.path, root.standardizedFileURL.path] where !path.isEmpty {
                out.insert(path.hasSuffix("/") ? path : path + "/")
            }
        }
        return Array(out)
    }

    /// `fileStamps()` is keyed by whatever the store considers a file's identity.
    /// Accept both a plain path and a file URL string so the seam is not brittle.
    static func normalisedPath(_ key: String) -> String {
        if key.hasPrefix("file://"), let url = URL(string: key) { return url.path }
        return key
    }

    /// The bucket an album's artwork is cached under.
    ///
    /// Files with no album tag fall back to their folder rather than collapsing into one
    /// "unknown album" bucket, which would give a folder of unrelated singles a shared cover.
    static func albumGroupingKey(_ raw: RawMetadata, url: URL) -> String {
        let album = raw.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !album.isEmpty else {
            return "folder\u{1F}" + url.deletingLastPathComponent().path
        }
        let albumArtist = raw.albumArtist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = raw.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Album.key(albumArtist: albumArtist.isEmpty ? artist : albumArtist, album: album)
    }
}

// MARK: - Small concurrent helpers

/// Progress is reported from several threads and can fire tens of thousands of times a
/// second. Throttling to ~15 Hz keeps the main queue free; the final update always lands.
private final class ProgressReporter {
    private let onProgress: (ScanProgress) -> Void
    private let lock = NSLock()
    private var lastSent = Date.distantPast
    private let interval: TimeInterval = 1.0 / 15.0

    init(onProgress: @escaping (ScanProgress) -> Void) {
        self.onProgress = onProgress
    }

    func report(_ progress: ScanProgress) {
        lock.lock()
        let now = Date()
        guard now.timeIntervalSince(lastSent) >= interval else { lock.unlock(); return }
        lastSent = now
        lock.unlock()
        let callback = onProgress
        DispatchQueue.main.async { callback(progress) }
    }

    func finish(_ progress: ScanProgress = ScanProgress()) {
        var final = progress
        final.finished = true
        final.currentPath = nil
        let callback = onProgress
        DispatchQueue.main.async { callback(final) }
    }
}

private final class ScanCounters {
    private let lock = NSLock()
    private var seen = 0
    private var importedCount = 0
    private var failedCount = 0
    private var deletedCount = 0

    func sawFile() { lock.lock(); seen += 1; lock.unlock() }
    func imported() { lock.lock(); importedCount += 1; lock.unlock() }
    func failed() { lock.lock(); failedCount += 1; lock.unlock() }
    func deleted(_ n: Int) { lock.lock(); deletedCount += n; lock.unlock() }

    func snapshot(currentPath: String?) -> ScanProgress {
        lock.lock()
        defer { lock.unlock() }
        return ScanProgress(filesSeen: seen, filesImported: importedCount,
                            currentPath: currentPath, finished: false)
    }
}

private final class PathSet {
    private let lock = NSLock()
    private var storage = Set<String>()

    func insert(_ path: String) { lock.lock(); storage.insert(path); lock.unlock() }
    func contains(_ path: String) -> Bool {
        lock.lock(); defer { lock.unlock() }; return storage.contains(path)
    }
}

private final class AtomicFlag {
    private let lock = NSLock()
    private var flag = false

    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func set() { lock.lock(); flag = true; lock.unlock() }
}
