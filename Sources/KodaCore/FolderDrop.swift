import Foundation

/// Turning something dropped from the Finder into a library folder.
///
/// The library is folder-based — `libraryFolders` has no concept of a loose track — so
/// every drop has to resolve to a folder or to nothing at all. Kept here, and pure, so
/// the rules can be argued with in a test rather than inside a drop handler.

/// One spelling for a folder, so two routes to the same place compare equal.
///
/// `deletingLastPathComponent()` leaves a trailing slash and `NSOpenPanel` does not, so
/// the same folder arriving by drop and by panel would otherwise be two different URLs
/// and get added, bookmarked and scanned twice. `isDirectory: false` is not a claim
/// about what the path is; it pins the spelling without touching the disk, which is what
/// lets this be tested against paths that do not exist.
public func kodaNormalisedFolder(_ url: URL) -> URL {
    URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: false)
}

/// The library folder a dropped item should add, or nil when it should add nothing.
///
/// A folder adds itself. A file adds the folder it sits in, because importing one track
/// on its own would leave the rest of its album invisible. Anything Koda cannot play
/// adds nothing, so dragging a PDF onto the window is a no-op rather than an import of
/// whatever folder it happened to be filed in.
public func kodaFolderForDrop(_ url: URL, isDirectory: Bool) -> URL? {
    guard url.isFileURL else { return nil }
    if isDirectory { return kodaNormalisedFolder(url) }
    guard kodaAudioExtensions.contains(url.pathExtension.lowercased()) else { return nil }
    return kodaNormalisedFolder(url.deletingLastPathComponent())
}

/// Every folder a drop should add, in the order it arrived, without repeats.
///
/// Deduplicated because dropping three tracks of one album is one folder, not three
/// scans of the same one.
public func kodaFoldersForDrop(_ items: [(url: URL, isDirectory: Bool)]) -> [URL] {
    var seen = Set<URL>()
    var out: [URL] = []
    for item in items {
        guard let folder = kodaFolderForDrop(item.url, isDirectory: item.isDirectory) else {
            continue
        }
        if seen.insert(folder).inserted { out.append(folder) }
    }
    return out
}

/// True when `folder` is already in the library, or sits inside something that is.
///
/// Compared by path component rather than by string prefix: "/Music/Rockabilly" starts
/// with "/Music/Rock" and is a different folder entirely. Adding a subfolder of a
/// watched folder would scan the same files twice and file the same album under two
/// roots.
public func kodaFolderIsCovered(_ folder: URL, by existing: [URL]) -> Bool {
    let candidate = folder.standardizedFileURL.pathComponents
    for root in existing {
        let rootParts = root.standardizedFileURL.pathComponents
        guard rootParts.count <= candidate.count else { continue }
        if Array(candidate.prefix(rootParts.count)) == rootParts { return true }
    }
    return false
}
