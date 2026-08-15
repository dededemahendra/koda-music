import Foundation
import AVFoundation

/// Tags as AVFoundation reports them, before the reader folds them into a RawMetadata.
struct AVFileTags {
    var title: String?
    var artist: String?
    var albumArtist: String?
    var album: String?
    var genre: String?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var year: Int?
    var replayGainTrackGain: Double?
    var replayGainTrackPeak: Double?
    var replayGainAlbumGain: Double?
    var replayGainAlbumPeak: Double?
    var artworkData: Data?
    /// AVURLAsset's own idea of the duration. Block-padded for MP3 and FLAC, so it is only
    /// ever a last resort for the container formats that report honestly.
    var assetDuration: Double = 0
}

/// AVFoundation's metadata walk, run synchronously.
///
/// `MetadataReading.read` is synchronous by contract, and deliberately so: a scan calls it
/// once per file from a worker thread. Bridging the async `load(.metadata)` API back to
/// synchronous with a semaphore would park a cooperative thread per file, which starves the
/// pool once the scanner runs several files at once. The pre-async accessors block only the
/// calling thread and do their work on AVFoundation's own queues, so they are the safer
/// choice here. The whole enum is marked deprecated so that using them raises no warning
/// inside it; the single call from MetadataReader is the one place that has to know.
@available(macOS, deprecated: 13.0, message: "Uses AVFoundation's synchronous accessors on purpose")
enum AVSyncMetadata {

    static func read(url: URL, includeArtwork: Bool) -> AVFileTags {
        var t = AVFileTags()
        let asset = AVURLAsset(url: url)

        let d = asset.duration
        if d.isNumeric, d.seconds.isFinite { t.assetDuration = d.seconds }

        for item in asset.metadata {
            let ident = item.identifier?.rawValue ?? ""

            // commonKey is the portable spelling and covers title, artist, album, genre and
            // artwork across ID3 and iTunes alike. Everything else needs the raw identifier.
            if let key = item.commonKey {
                switch key {
                case .commonKeyTitle:        t.title = t.title ?? item.stringValue
                case .commonKeyArtist:       t.artist = t.artist ?? item.stringValue
                case .commonKeyAlbumName:    t.album = t.album ?? item.stringValue
                case .commonKeyType:         t.genre = t.genre ?? item.stringValue
                case .commonKeyCreationDate: t.year = t.year ?? TagValues.year(item.stringValue)
                case .commonKeyArtwork:
                    if includeArtwork, t.artworkData == nil { t.artworkData = item.dataValue }
                    continue
                default: break
                }
            }

            switch ident {
            // ---- ID3 (MP3, and AIFF's ID3 chunk) ----
            case "id3/TPE2":
                t.albumArtist = item.stringValue
            case "id3/TYER", "id3/TDRC", "id3/TDRL", "id3/TORY", "id3/TDOR":
                t.year = TagValues.year(item.stringValue) ?? t.year
            case "id3/TRCK":
                let pair = TagValues.trackPair(item.stringValue)
                t.trackNumber = pair.number
                t.trackTotal = pair.total
            case "id3/TPOS":
                t.discNumber = TagValues.trackPair(item.stringValue).number
            case "id3/TCON":
                t.genre = item.stringValue ?? t.genre
            case "id3/APIC":
                if includeArtwork, t.artworkData == nil { t.artworkData = item.dataValue }

            // ---- iTunes / MP4 ----
            case "itsk/aART":
                t.albumArtist = item.stringValue
            case "itsk/%A9day":
                t.year = TagValues.year(item.stringValue) ?? t.year
            case "itsk/%A9gen":
                t.genre = item.stringValue ?? t.genre
            case "itsk/covr":
                if includeArtwork, t.artworkData == nil { t.artworkData = item.dataValue }
            case "itsk/trkn":
                let pair = mp4Pair(item.dataValue)
                t.trackNumber = pair.number
                t.trackTotal = pair.total
            case "itsk/disk":
                t.discNumber = mp4Pair(item.dataValue).number

            // ---- Vorbis comments. Only reached when the pure-Swift FLAC parser bailed
            //      out, but then it is the difference between tags and nothing. ----
            case "vorb/ALBUMARTIST", "vorb/ALBUM ARTIST":
                t.albumArtist = item.stringValue
            case "vorb/DATE", "vorb/YEAR", "vorb/ORIGINALDATE":
                t.year = TagValues.year(item.stringValue) ?? t.year
            case "vorb/GENRE":
                t.genre = item.stringValue ?? t.genre
            case "vorb/TRACKNUMBER":
                let pair = TagValues.trackPair(item.stringValue)
                t.trackNumber = pair.number
                t.trackTotal = pair.total ?? t.trackTotal
            case "vorb/TRACKTOTAL", "vorb/TOTALTRACKS":
                t.trackTotal = Int(item.stringValue ?? "") ?? t.trackTotal
            case "vorb/DISCNUMBER":
                t.discNumber = TagValues.trackPair(item.stringValue).number

            default:
                // ReplayGain lives in freeform tags: ID3 TXXX, iTunes ---- atoms, Vorbis
                // comments. All three carry the tag's name alongside the value.
                let name = freeformName(item, identifier: ident)
                if TagValues.isTrackGain(name) {
                    t.replayGainTrackGain = TagValues.gain(item.stringValue)
                } else if TagValues.isTrackPeak(name) {
                    t.replayGainTrackPeak = TagValues.gain(item.stringValue)
                } else if TagValues.isAlbumGain(name) {
                    t.replayGainAlbumGain = TagValues.gain(item.stringValue)
                } else if TagValues.isAlbumPeak(name) {
                    t.replayGainAlbumPeak = TagValues.gain(item.stringValue)
                }
            }
        }
        return t
    }

    /// The name a freeform tag was stored under. ID3 TXXX and iTunes `----` atoms put it in
    /// the item's extra attributes; everything else keeps it in the identifier's last
    /// component, e.g. "vorb/REPLAYGAIN_TRACK_GAIN".
    private static func freeformName(_ item: AVMetadataItem, identifier: String) -> String {
        if identifier.hasPrefix("id3/TXXX") || identifier.hasPrefix("itlk/"),
           let info = item.extraAttributes?[.info] as? String, !info.isEmpty {
            return info
        }
        guard let slash = identifier.lastIndex(of: "/") else { return identifier }
        return String(identifier[identifier.index(after: slash)...])
    }

    /// MP4 `trkn` and `disk` atoms: eight raw big-endian bytes,
    /// 2 reserved | 2 index | 2 total | 2 reserved.
    private static func mp4Pair(_ data: Data?) -> (number: Int?, total: Int?) {
        guard let data, data.count >= 6 else { return (nil, nil) }
        let b = [UInt8](data)
        let number = (Int(b[2]) << 8) | Int(b[3])
        let total = (Int(b[4]) << 8) | Int(b[5])
        return (number > 0 ? number : nil, total > 0 ? total : nil)
    }
}
