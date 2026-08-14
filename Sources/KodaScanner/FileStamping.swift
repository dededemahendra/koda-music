import Foundation
import KodaCore

// Traversal primitives. Everything here is synchronous and blocking on purpose:
// it runs on a dedicated Thread or on the scanner's own DispatchQueue pool, never
// on a cooperative-pool thread.

/// Keys the enumerator prefetches. Prefetching roughly halves the cost of the
/// `resourceValues()` reads that follow (measured 0.171s -> 0.100s over 20k files),
/// because the values arrive with the directory batch instead of costing a syscall each.
///
/// `.isSymbolicLinkKey` is in here for a reason: `.fileIdentifierKey` has lstat
/// semantics, so a symlink to a music file reports `isRegularFile == false`, size 8
/// and the link's own inode. Without this key symlinked music is silently invisible.
let kodaStampKeys: [URLResourceKey] = [
    .isRegularFileKey, .nameKey, .fileSizeKey,
    .contentModificationDateKey, .fileIdentifierKey, .volumeIdentifierKey,
    .isSymbolicLinkKey,
]

private let kodaStampKeySet = Set(kodaStampKeys)

/// The cheap identity of a file, read during traversal. Comparing two of these is
/// what lets an incremental rescan skip the metadata work entirely.
struct ScanStamp: Equatable {
    var size: Int64
    var modifiedAt: Date
    /// Volume-qualified inode. Inodes are only unique per volume, so the volume
    /// identifier is folded in; otherwise two files on two disks can collide.
    var fileID: String?
}

/// Read a stamp from a URL that the enumerator has just handed us, so the prefetched
/// values are still warm. Returns nil for anything that is not, in the end, a regular file.
@inline(__always)
func kodaReadStamp(_ url: URL) -> ScanStamp? {
    guard let v = try? url.resourceValues(forKeys: kodaStampKeySet) else { return nil }

    // lstat semantics: the resource values describe the link, not the music behind it.
    if v.isSymbolicLink == true { return kodaStatStamp(url) }

    guard v.isRegularFile == true else { return nil }

    var identity: String?
    if let inode = v.fileIdentifier {
        if let volume = v.volumeIdentifier,
           let archived = try? NSKeyedArchiver.archivedData(withRootObject: volume,
                                                            requiringSecureCoding: true) {
            identity = "v:\(archived.base64EncodedString())#\(inode)"
        } else {
            identity = "v:#\(inode)"
        }
    }

    return ScanStamp(size: Int64(v.fileSize ?? 0),
                     modifiedAt: v.contentModificationDate ?? .distantPast,
                     fileID: identity)
}

/// stat(2) follows symlinks, so this describes the target. Used for symlinked music.
@inline(__always)
func kodaStatStamp(_ url: URL) -> ScanStamp? {
    var info = stat()
    guard stat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
    let seconds = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
    return ScanStamp(size: Int64(info.st_size),
                     modifiedAt: Date(timeIntervalSince1970: seconds),
                     fileID: "d:\(info.st_dev)#\(info.st_ino)")
}

/// Re-stat a path we may have looked at before.
///
/// `URL.resourceValues()` caches on the URL *instance*: a URL first read when the file
/// was 10 bytes keeps reporting 10 after the file grows. Building a brand new URL here
/// (and clearing the cache anyway) is the only reliable way to see current values.
/// Never use this inside the enumeration loop — clearing the cache throws away exactly
/// the prefetch the enumerator just paid for.
func kodaFreshStamp(atPath path: String) -> ScanStamp? {
    var url = URL(fileURLWithPath: path)
    url.removeAllCachedResourceValues()
    return kodaReadStamp(url)
}

/// Is the volume backing this path still mounted?
///
/// This is the guard in front of every deletion. NSCocoaErrorDomain 260 is raised
/// both for "the file was deleted" and for "the drive was ejected"; treating the
/// second as the first empties the user's library the moment they unplug a disk.
func kodaVolumeIsMounted(_ url: URL) -> Bool {
    var info = statfs()
    return statfs(url.path, &info) == 0
}

/// Walk `root` and yield every audio file with its stamp.
///
/// The error handler always returns true: one unreadable folder — a permissions
/// problem, a broken mount point — must never abort the whole scan.
func kodaEnumerateAudioFiles(root: URL,
                             onError: @escaping (URL, Error) -> Void,
                             shouldStop: () -> Bool,
                             body: (URL, ScanStamp) -> Void) {
    guard let enumerator = FileManager.default.enumerator(
        at: root,
        includingPropertiesForKeys: kodaStampKeys,
        options: [.skipsHiddenFiles, .skipsPackageDescendants],
        errorHandler: { url, error in onError(url, error); return true }
    ) else { return }

    for case let url as URL in enumerator {
        if shouldStop() { return }
        guard kodaAudioExtensions.contains(url.pathExtension.lowercased()) else { continue }
        guard let stamp = kodaReadStamp(url) else { continue }
        body(url, stamp)
    }
}
