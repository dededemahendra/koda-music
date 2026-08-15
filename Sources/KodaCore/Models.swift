import Foundation

// MARK: - Raw metadata (what a reader produces, before the library assigns identity)

/// Everything a metadata reader can extract from one audio file.
/// Deliberately all-optional except the file identity: real libraries are full of
/// files with missing tags, and the UI is responsible for falling back, not the reader.
public struct RawMetadata: Sendable, Equatable {
    public var title: String?
    public var artist: String?
    public var albumArtist: String?
    public var album: String?
    public var trackNumber: Int?
    public var trackTotal: Int?
    public var discNumber: Int?
    public var year: Int?
    public var genre: String?

    /// Exact duration in seconds. Never take this from AVURLAsset.duration for MP3 or
    /// FLAC: it reports the block-padded length (3.030s for a 3.000s file).
    public var duration: Double
    public var sampleRate: Double
    /// nil when the container does not report it. AVAudioFile.fileFormat gives
    /// bitsPerChannel = 0 for FLAC, ALAC and MP3, so this is often nil outside FLAC.
    public var bitDepth: Int?
    public var channels: Int
    public var codec: Codec

    /// Embedded cover art, full size, exactly as stored in the file.
    public var artworkData: Data?

    public var replayGainTrackGain: Double?  // dB
    public var replayGainTrackPeak: Double?  // linear, 0...1+
    /// Album-wide figures, when the tagger wrote them. Never derived from the track
    /// gains: an average of twelve track gains is not an album gain, and pretending
    /// otherwise would change how a record sounds for a reason nobody could trace.
    public var replayGainAlbumGain: Double?  // dB
    public var replayGainAlbumPeak: Double?  // linear, 0...1+

    public init(
        title: String? = nil, artist: String? = nil, albumArtist: String? = nil,
        album: String? = nil, trackNumber: Int? = nil, trackTotal: Int? = nil,
        discNumber: Int? = nil, year: Int? = nil, genre: String? = nil,
        duration: Double = 0, sampleRate: Double = 0, bitDepth: Int? = nil,
        channels: Int = 2, codec: Codec = .unknown, artworkData: Data? = nil,
        replayGainTrackGain: Double? = nil, replayGainTrackPeak: Double? = nil,
        replayGainAlbumGain: Double? = nil, replayGainAlbumPeak: Double? = nil
    ) {
        self.title = title; self.artist = artist; self.albumArtist = albumArtist
        self.album = album; self.trackNumber = trackNumber; self.trackTotal = trackTotal
        self.discNumber = discNumber; self.year = year; self.genre = genre
        self.duration = duration; self.sampleRate = sampleRate; self.bitDepth = bitDepth
        self.channels = channels; self.codec = codec; self.artworkData = artworkData
        self.replayGainTrackGain = replayGainTrackGain
        self.replayGainTrackPeak = replayGainTrackPeak
        self.replayGainAlbumGain = replayGainAlbumGain
        self.replayGainAlbumPeak = replayGainAlbumPeak
    }
}

public enum Codec: String, Sendable, Codable, CaseIterable {
    case flac, mp3, alac, aac, wav, aiff, unknown

    public static func from(fileExtension ext: String) -> Codec {
        switch ext.lowercased() {
        case "flac": return .flac
        case "mp3": return .mp3
        case "m4a", "mp4": return .alac  // refined by the reader once the codec is known
        case "aac": return .aac
        case "wav", "wave": return .wav
        case "aif", "aiff", "aifc": return .aiff
        default: return .unknown
        }
    }

    public var displayName: String {
        switch self {
        case .flac: return "FLAC"
        case .mp3: return "MP3"
        case .alac: return "ALAC"
        case .aac: return "AAC"
        case .wav: return "WAV"
        case .aiff: return "AIFF"
        case .unknown: return "Audio"
        }
    }

    public var isLossless: Bool {
        switch self {
        case .flac, .alac, .wav, .aiff: return true
        case .mp3, .aac, .unknown: return false
        }
    }
}

// MARK: - Library entities

public struct Track: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var url: URL

    public var title: String
    public var artist: String
    public var albumArtist: String
    public var album: String
    public var trackNumber: Int?
    public var discNumber: Int?
    public var year: Int?
    public var genre: String?

    public var duration: Double
    public var sampleRate: Double
    public var bitDepth: Int?
    public var channels: Int
    public var codec: Codec

    /// Cache key for the artwork this track uses; nil when the file has none.
    public var artworkKey: String?
    public var replayGainTrackGain: Double?
    public var replayGainTrackPeak: Double?
    /// Album-wide figures, when the tagger wrote them. Never derived from the track
    /// gains: an average of twelve track gains is not an album gain, and pretending
    /// otherwise would change how a record sounds for a reason nobody could trace.
    public var replayGainAlbumGain: Double?  // dB
    public var replayGainAlbumPeak: Double?  // linear, 0...1+

    // Identity for incremental rescans.
    public var fileSize: Int64
    public var modifiedAt: Date
    public var fileID: String?

    public var albumKey: String { Album.key(albumArtist: albumArtist, album: album) }

    public init(
        id: Int64, url: URL, title: String, artist: String, albumArtist: String,
        album: String, trackNumber: Int? = nil, discNumber: Int? = nil, year: Int? = nil,
        genre: String? = nil, duration: Double, sampleRate: Double, bitDepth: Int? = nil,
        channels: Int = 2, codec: Codec = .unknown, artworkKey: String? = nil,
        replayGainTrackGain: Double? = nil, replayGainTrackPeak: Double? = nil,
        fileSize: Int64 = 0, modifiedAt: Date = .distantPast, fileID: String? = nil,
        replayGainAlbumGain: Double? = nil, replayGainAlbumPeak: Double? = nil
    ) {
        self.id = id; self.url = url; self.title = title; self.artist = artist
        self.albumArtist = albumArtist; self.album = album
        self.trackNumber = trackNumber; self.discNumber = discNumber
        self.year = year; self.genre = genre; self.duration = duration
        self.sampleRate = sampleRate; self.bitDepth = bitDepth; self.channels = channels
        self.codec = codec; self.artworkKey = artworkKey
        self.replayGainTrackGain = replayGainTrackGain
        self.replayGainTrackPeak = replayGainTrackPeak
        self.replayGainAlbumGain = replayGainAlbumGain
        self.replayGainAlbumPeak = replayGainAlbumPeak
        self.fileSize = fileSize; self.modifiedAt = modifiedAt; self.fileID = fileID
    }

    /// Format badge for the now-playing view, e.g. "FLAC 24/96" or "MP3 320".
    public var formatBadge: String {
        let rate = sampleRate >= 1000
            ? String(format: "%g", (sampleRate / 1000).rounded(toPlaces: 1))
            : "\(Int(sampleRate))"
        if let depth = bitDepth {
            return "\(codec.displayName) \(depth)/\(rate)"
        }
        return "\(codec.displayName) \(rate)"
    }
}

public struct Album: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    public var year: Int?
    public var artworkKey: String?
    public var trackCount: Int
    public var duration: Double

    /// Albums are keyed on album artist + title so that a compilation with many
    /// track artists stays one album, and two different albums that share a title
    /// stay separate.
    public static func key(albumArtist: String, album: String) -> String {
        "\(albumArtist.lowercased())\u{1F}\(album.lowercased())"
    }

    public init(
        id: String, title: String, artist: String, year: Int? = nil,
        artworkKey: String? = nil, trackCount: Int = 0, duration: Double = 0
    ) {
        self.id = id; self.title = title; self.artist = artist; self.year = year
        self.artworkKey = artworkKey; self.trackCount = trackCount; self.duration = duration
    }
}

public struct Artist: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var albumCount: Int
    public var trackCount: Int

    public init(id: String, name: String, albumCount: Int = 0, trackCount: Int = 0) {
        self.id = id; self.name = name
        self.albumCount = albumCount; self.trackCount = trackCount
    }
}

// MARK: - Playback

public enum RepeatMode: String, Sendable, CaseIterable {
    case off, all, one
}

public enum PlaybackState: Sendable, Equatable {
    case stopped
    case playing
    case paused
}

// MARK: - Small helpers

extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let d = pow(10.0, Double(places))
        return (self * d).rounded() / d
    }

    /// "4:07" / "1:02:33". Used everywhere durations are shown.
    public var asTimecode: String {
        guard isFinite, self >= 0 else { return "--:--" }
        let total = Int(self.rounded())
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}

/// Fold a string for search and sort: lowercase, strip diacritics, drop a leading article.
public func kodaSortKey(_ s: String) -> String {
    let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    for article in ["the ", "a ", "an "] where folded.hasPrefix(article) {
        return String(folded.dropFirst(article.count))
    }
    return folded
}
