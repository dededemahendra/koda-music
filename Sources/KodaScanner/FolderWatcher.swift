import CoreServices
import Foundation
import KodaCore

/// Watches the library folders and reports "something changed, come and look".
///
/// It deliberately reports nothing more than that. FSEvents flags are CUMULATIVE per
/// path over the coalescing window, not a per-event log: deleting a file arrives as
/// `ItemRemoved|ItemRenamed`, and an atomic save arrives as created+renamed+removed on
/// three different paths. Inferring the kind of change from the flags produces wrong
/// answers, so the only safe reading is "this path is dirty" — the scanner re-stats it.
final class FolderWatcher {

    private let roots: [URL]
    private let debounce: TimeInterval
    private let onChange: () -> Void

    private let queue = DispatchQueue(label: "co.koda.scanner.fsevents", qos: .utility)
    private var stream: FSEventStreamRef?
    private var retainedSelf = false

    private var dirty = false
    private var flushItem: DispatchWorkItem?

    init(roots: [URL], debounce: TimeInterval = 0.4, onChange: @escaping () -> Void) {
        self.roots = roots
        self.debounce = debounce
        self.onChange = onChange
    }

    @discardableResult
    func start() -> Bool {
        guard stream == nil, !roots.isEmpty else { return false }

        // Retained, not unretained: the C stream holds this pointer and may be running a
        // callback while the owner lets go. The balancing release happens in stop().
        let info = Unmanaged.passRetained(self).toOpaque()
        var context = FSEventStreamContext(version: 0, info: info,
                                           retain: nil, release: nil, copyDescription: nil)

        let createFlags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagFileEvents        // per file, not per directory
            | kFSEventStreamCreateFlagNoDefer           // fire at the start of the window
            | kFSEventStreamCreateFlagWatchRoot         // tell us if the root itself moves
            | kFSEventStreamCreateFlagUseExtendedData)  // gives us the real path plus inode

        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let entries = unsafeBitCast(paths, to: CFArray.self) as! [Any]
            watcher.ingest(count: count, entries: entries, flags: flags)
        }

        let created = FSEventStreamCreate(kCFAllocatorDefault, callback, &context,
                                          roots.map(\.path) as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                          0.2, createFlags)
        guard let created else {
            Unmanaged<FolderWatcher>.fromOpaque(info).release()
            return false
        }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            Unmanaged<FolderWatcher>.fromOpaque(info).release()
            return false
        }
        stream = created
        retainedSelf = true
        return true
    }

    /// Stop, invalidate, release — in that order. Safe to call more than once.
    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)   // no further callbacks after this returns
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        // Drain anything the callback queue is still holding, then cancel the debounce.
        queue.sync {
            flushItem?.cancel()
            flushItem = nil
            dirty = false
        }
        if retainedSelf {
            retainedSelf = false
            Unmanaged.passUnretained(self).release()
        }
    }

    // MARK: - Event ingestion

    private func ingest(count: Int, entries: [Any], flags: UnsafePointer<FSEventStreamEventFlags>) {
        var sawSomething = false

        for i in 0..<count {
            let flag = Int(flags[i])

            // Dropped events, a forced subtree rescan, or a mount/unmount under a root:
            // our incremental picture is no longer trustworthy, so ask for a look.
            if flag & (kFSEventStreamEventFlagMustScanSubDirs
                       | kFSEventStreamEventFlagUserDropped
                       | kFSEventStreamEventFlagKernelDropped
                       | kFSEventStreamEventFlagRootChanged
                       | kFSEventStreamEventFlagMount
                       | kFSEventStreamEventFlagUnmount) != 0 {
                sawSomething = true
                continue
            }
            if flag & kFSEventStreamEventFlagHistoryDone != 0 { continue }

            var path = ""
            if let dictionary = entries[i] as? [String: Any] {
                path = dictionary[kFSEventStreamEventExtendedDataPathKey as String] as? String ?? ""
            } else if let string = entries[i] as? String {
                path = string
            }
            guard !path.isEmpty else { continue }
            guard FolderWatcher.isInteresting(path: path, flags: flag) else { continue }
            sawSomething = true
        }

        guard sawSomething else { return }
        dirty = true
        scheduleFlush()
    }

    /// Every callback pushes the flush out, so a burst of thousands of events becomes
    /// one call. Measured on the probe: 4002 raw events across 139 callbacks -> 2 batches.
    private func scheduleFlush() {
        flushItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.dirty else { return }
            self.dirty = false
            self.onChange()
        }
        flushItem = item
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    // MARK: - Filtering

    static func isInteresting(path: String, flags: Int) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard !name.isEmpty else { return false }

        // FSEvents ignores skipsHiddenFiles, so .DS_Store and friends arrive here.
        if name.hasPrefix(".") { return false }

        // Atomic saves — Data.write(.atomic), FileManager.createFile, most tag editors —
        // create "<name>.sb-XXXXXXXX-YYYYYY" beside the real file, write into it, then
        // rename it over the top. Left unfiltered, the library ingests the sidecars.
        if hasAtomicSaveSuffix(name) { return false }

        if flags & kFSEventStreamEventFlagItemIsDir != 0 { return true }

        let ext = (name as NSString).pathExtension.lowercased()
        if ext.isEmpty { return true }   // extension-less file or an un-flagged directory
        return kodaAudioExtensions.contains(ext)
    }

    /// True for "Song.mp3.sb-a3f19c02-Kx91qP". Hand-rolled rather than a regex because
    /// this runs once per raw event and a burst is thousands of them.
    static func hasAtomicSaveSuffix(_ name: String) -> Bool {
        guard let marker = name.range(of: ".sb-", options: .backwards) else { return false }
        let rest = name[marker.upperBound...]
        guard rest.count >= 9 else { return false }
        guard rest.prefix(8).allSatisfy({ $0.isHexDigit }) else { return false }
        return rest.dropFirst(8).first == "-"
    }
}
