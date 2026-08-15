import CoreGraphics
import Foundation

// The seams between modules. Each module owns one concrete implementation; the app
// wires them together. Kept deliberately small — anything that is not needed to cross
// a module boundary stays private to the module.

// MARK: - Metadata

public protocol MetadataReading: Sendable {
    /// Read tags, format and embedded artwork from one file.
    /// Must not decode audio: a library scan calls this once per file.
    func read(url: URL) throws -> RawMetadata
}

// MARK: - Artwork

public protocol ArtworkCaching: AnyObject, Sendable {
    /// Store full-size artwork and return the stable key used to retrieve it.
    /// Identical bytes must produce an identical key so an album's twelve tracks
    /// share one cache entry rather than twelve.
    func store(_ data: Data) async -> String

    /// A thumbnail at most `maxPixel` on its long edge, decoded off the main thread.
    func thumbnail(for key: String, maxPixel: Int) async -> CGImageRef?

    /// Full-size image for the now-playing view.
    func full(for key: String) async -> CGImageRef?
}

/// Aliased so KodaCore does not have to import CoreGraphics on every platform path.
public typealias CGImageRef = CoreGraphics.CGImage

// MARK: - Library

public protocol LibraryStoring: AnyObject {
    func open() throws

    /// Insert or update by file URL. Returns the stored track with its assigned id.
    @discardableResult
    func upsert(url: URL, metadata: RawMetadata, artworkKey: String?,
                fileSize: Int64, modifiedAt: Date, fileID: String?) throws -> Track

    func allTracks() throws -> [Track]
    func albums() throws -> [Album]
    func artists() throws -> [Artist]
    func tracks(inAlbum albumKey: String) throws -> [Track]

    /// Substring match across title, artist and album, diacritic-insensitive.
    func search(_ query: String, limit: Int) throws -> [Track]

    /// For incremental rescan: everything needed to decide whether a file changed.
    func fileStamps() throws -> [String: FileStamp]

    func deleteTracks(urls: [URL]) throws
    func trackCount() throws -> Int

    // MARK: Playlists

    /// In sidebar order.
    func playlists() throws -> [Playlist]
    @discardableResult
    func createPlaylist(name: String) throws -> Playlist
    func renamePlaylist(id: Int64, to name: String) throws
    func deletePlaylist(id: Int64) throws
    /// Rewrites every playlist's position to match this list, front to back.
    func setPlaylistOrder(_ ids: [Int64]) throws

    /// In playlist order. May contain the same track more than once.
    func playlistTracks(id: Int64) throws -> [Track]
    /// Throws if any `trackIDs` entry is not a track ID currently in the library (the
    /// `playlist_items` foreign key rejects it). The whole call rolls back atomically on
    /// throw, so a stale ID cannot land part of the batch and leave the playlist half-changed.
    func appendToPlaylist(id: Int64, trackIDs: [Int64]) throws
    /// Replaces the whole ordered membership. Reorder and remove are both expressed
    /// this way: the caller computes the list it wants and hands it over.
    /// Throws under the same stale-ID condition as `appendToPlaylist`, with the same
    /// atomic rollback: the previous membership is left untouched, not half-cleared.
    func setPlaylistItems(id: Int64, trackIDs: [Int64]) throws
}

public struct FileStamp: Sendable, Equatable {
    public var trackID: Int64
    public var size: Int64
    public var modifiedAt: Date
    public var fileID: String?

    public init(trackID: Int64, size: Int64, modifiedAt: Date, fileID: String?) {
        self.trackID = trackID; self.size = size
        self.modifiedAt = modifiedAt; self.fileID = fileID
    }
}

// MARK: - Audio

public protocol AudioPlaying: AnyObject {
    var state: PlaybackState { get }

    /// Position within the current track, in seconds. Must stay correct across
    /// seeks, pauses and gapless track changes.
    var currentTime: Double { get }
    var duration: Double { get }

    var volume: Float { get set }

    /// Begin playing `url` immediately, replacing whatever is playing.
    /// `gainDB` is the ReplayGain adjustment; nil means unity.
    func load(url: URL, gainDB: Double?) throws
    func play()
    func pause()
    func stop()
    func seek(to seconds: Double)

    /// Tell the engine what follows the current track so it can pre-schedule for a
    /// gapless join. Passing nil cancels any pending prebuffer.
    func setNext(url: URL?, gainDB: Double?)

    /// Fired on the main queue when the current track ends of its own accord and
    /// playback has moved on. The controller advances its queue in response.
    var onTrackFinished: (() -> Void)? { get set }

    /// Fired when the engine hits an unrecoverable error mid-playback, e.g. the
    /// output device disappearing.
    var onError: ((Error) -> Void)? { get set }
}

// MARK: - Output routing

/// One device that can play audio. Identified by UID, never by `AudioDeviceID`: the id
/// is a runtime handle that changes between launches and between replugs, so persisting
/// it would point at a different device or at nothing.
public struct AudioOutputDevice: Identifiable, Hashable, Sendable {
    public var uid: String
    public var name: String
    public var isSystemDefault: Bool
    public var id: String { uid }

    public init(uid: String, name: String, isSystemDefault: Bool = false) {
        self.uid = uid; self.name = name; self.isSystemDefault = isSystemDefault
    }
}

public protocol AudioOutputRouting: AnyObject {
    /// Every device that can play audio, system default first.
    var outputDevices: [AudioOutputDevice] { get }

    /// The device the engine is pinned to, or nil when it follows the system default.
    var currentOutputDeviceUID: String? { get }

    /// Pin the output, or pass nil to follow the system default. Costs a short hole in
    /// playback: the engine has to be restarted. Throws when the device has gone.
    func selectOutputDevice(uid: String?) throws

    /// Fired on the main queue when devices are added or removed, so a picker that is
    /// open does not go stale.
    var onOutputDevicesChanged: (() -> Void)? { get set }

    /// Retune the output device to each track's own rate and rebuild the graph to match.
    /// Costs a brief gap per track: changing a device's nominal rate stops the engine.
    var followTrackSampleRate: Bool { get set }
}

/// What to use, given what the user last chose and what is actually plugged in.
///
/// A remembered device that is no longer present falls back to the system default and
/// reports that it did, so the user is told rather than silently rerouted. An empty
/// device list is not a lost preference: the machine simply has no outputs right now.
public func kodaResolveOutputDevice(
    preferredUID: String?, available: [AudioOutputDevice]
) -> (uid: String?, lostPreferred: Bool) {
    guard let preferredUID, !preferredUID.isEmpty else { return (nil, false) }
    guard !available.isEmpty else { return (nil, false) }
    if available.contains(where: { $0.uid == preferredUID }) { return (preferredUID, false) }
    return (nil, true)
}

// MARK: - System integration

public struct NowPlayingInfo: Sendable, Equatable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: Double
    public var elapsed: Double
    public var isPlaying: Bool
    public var artworkData: Data?

    public init(title: String, artist: String, album: String, duration: Double,
                elapsed: Double, isPlaying: Bool, artworkData: Data? = nil) {
        self.title = title; self.artist = artist; self.album = album
        self.duration = duration; self.elapsed = elapsed
        self.isPlaying = isPlaying; self.artworkData = artworkData
    }
}

/// Commands arriving from media keys, Control Centre, AirPods or the dock menu.
public enum RemoteCommand: Sendable, Equatable {
    case play
    case pause
    case togglePlayPause
    case next
    case previous
    case seek(Double)
}

public protocol SystemIntegrating: AnyObject {
    /// Register remote command handlers. Call once, early.
    func activate(handler: @escaping @Sendable (RemoteCommand) -> Void)

    /// Push state to the system. Only call on real changes — track change, play/pause,
    /// seek, rate change. MediaRemote extrapolates position itself and explicitly
    /// discards identical updates, so a 1 Hz ticker is pure waste.
    func update(_ info: NowPlayingInfo?)
}

// MARK: - Scanning

public struct ScanProgress: Sendable, Equatable {
    public var filesSeen: Int
    public var filesImported: Int
    public var currentPath: String?
    public var finished: Bool

    public init(filesSeen: Int = 0, filesImported: Int = 0,
                currentPath: String? = nil, finished: Bool = false) {
        self.filesSeen = filesSeen; self.filesImported = filesImported
        self.currentPath = currentPath; self.finished = finished
    }
}

public let kodaAudioExtensions: Set<String> = [
    "flac", "mp3", "m4a", "mp4", "aac", "wav", "wave", "aif", "aiff", "aifc"
]
