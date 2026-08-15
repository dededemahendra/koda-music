import Foundation
import KodaCore

/// Reads tags, format and embedded artwork from one audio file without decoding any audio.
///
/// Two paths, chosen by what the system frameworks can actually see:
///
/// * FLAC goes through the pure-Swift `FLACMetadata` parser. AVFoundation does expose Vorbis
///   comments under the undocumented "org.xiph.vorbis-comment" keyspace, but a FLAC PICTURE
///   block is reachable through no system API at all, FLAC's commonMetadata comes back empty,
///   and AVURLAsset rounds FLAC duration up to a whole block. The parser answers all of it,
///   exactly, and about four times quicker.
/// * Everything else uses AVFoundation for tags and AudioToolbox for the physical format and
///   the exact frame count.
public struct MetadataReader: MetadataReading {

    public init() {}

    public enum ReadError: Error, CustomStringConvertible {
        case unreadable(URL)

        public var description: String {
            switch self {
            case .unreadable(let url):
                return "could not read audio metadata from \(url.lastPathComponent)"
            }
        }
    }

    public func read(url: URL) throws -> RawMetadata {
        try read(url: url, includeArtwork: true)
    }

    /// Pass `includeArtwork: false` for a library scan. Artwork is the only part of a file
    /// that runs to megabytes, and it is never wanted for a row in a track list; skipping it
    /// keeps the whole read down to the metadata blocks at the head of the file.
    public func read(url: URL, includeArtwork: Bool) throws -> RawMetadata {
        let ext = url.pathExtension.lowercased()
        if ext == "flac", let parsed = try? FLACMetadata.read(url: url, loadPictureData: false) {
            return flacMetadata(url: url, parsed: parsed, includeArtwork: includeArtwork)
        }
        return try systemMetadata(url: url, includeArtwork: includeArtwork,
                                  fallbackCodec: Codec.from(fileExtension: ext))
    }

    // MARK: - FLAC

    private func flacMetadata(url: URL, parsed: FLACMetadata, includeArtwork: Bool) -> RawMetadata {
        var meta = RawMetadata()
        meta.codec = .flac

        if let info = parsed.streamInfo {
            meta.sampleRate = Double(info.sampleRate)
            meta.channels = info.channels
            meta.bitDepth = info.bitsPerSample > 0 ? info.bitsPerSample : nil
            meta.duration = info.duration
        }
        if meta.duration == 0 || meta.sampleRate == 0 {
            // A FLAC written as a stream leaves STREAMINFO's totalSamples at zero. CoreAudio
            // scans the frame headers instead. Rare enough that the second open is cheap.
            if let props = AudioFileProbe.properties(of: url) {
                if meta.sampleRate == 0 { meta.sampleRate = props.sampleRate }
                if meta.channels == 0 { meta.channels = props.channels }
                if meta.bitDepth == nil, props.bitDepth > 0 { meta.bitDepth = props.bitDepth }
                if meta.duration == 0 { meta.duration = props.duration }
            }
        }

        meta.title = parsed.first("TITLE")
        meta.artist = parsed.first("ARTIST")
        meta.album = parsed.first("ALBUM")
        meta.albumArtist = parsed.first("ALBUMARTIST") ?? parsed.first("ALBUM ARTIST")
        meta.genre = parsed.first("GENRE")
        meta.year = TagValues.year(parsed.first("DATE") ?? parsed.first("YEAR")
                                   ?? parsed.first("ORIGINALDATE"))

        let track = TagValues.trackPair(parsed.first("TRACKNUMBER"))
        meta.trackNumber = track.number
        meta.trackTotal = track.total
            ?? (parsed.first("TRACKTOTAL") ?? parsed.first("TOTALTRACKS")).flatMap { Int($0) }
        meta.discNumber = TagValues.trackPair(parsed.first("DISCNUMBER")).number

        meta.replayGainTrackGain = TagValues.gain(parsed.first("REPLAYGAIN_TRACK_GAIN"))
        meta.replayGainTrackPeak = TagValues.gain(parsed.first("REPLAYGAIN_TRACK_PEAK"))
        meta.replayGainAlbumGain = TagValues.gain(parsed.first("REPLAYGAIN_ALBUM_GAIN"))
        meta.replayGainAlbumPeak = TagValues.gain(parsed.first("REPLAYGAIN_ALBUM_PEAK"))

        if includeArtwork, let cover = parsed.frontCover {
            meta.artworkData = flacArtwork(url: url, cover: cover)
        }
        return meta
    }

    /// The first parse deliberately left the image bytes on disk, so fetch them now. A native
    /// PICTURE block has a byte range and needs nothing but a seek and a read; a base64
    /// METADATA_BLOCK_PICTURE comment has no file offset of its own, so re-parse for it.
    private func flacArtwork(url: URL, cover: FLACMetadata.Picture) -> Data? {
        if let range = cover.range, !range.isEmpty, let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            try? handle.seek(toOffset: UInt64(range.lowerBound))
            if let data = try? handle.read(upToCount: range.count), data.count == range.count {
                return data
            }
        }
        return (try? FLACMetadata.read(url: url, loadPictureData: true))?.frontCover?.data
    }

    // MARK: - MP3, M4A, WAV, AIFF

    private func systemMetadata(url: URL, includeArtwork: Bool,
                                fallbackCodec: Codec) throws -> RawMetadata {
        let props = AudioFileProbe.properties(of: url)
        let codec = props.map {
            AudioFileProbe.codec(formatID: $0.formatID, fileFormat: $0.fileFormat,
                                 fallback: fallbackCodec)
        } ?? fallbackCodec

        // CoreAudio only answers for album artwork in an MPEG-4 container: MP3 rejects the
        // property outright, and FLAC is worse, returning noErr with a NULL CFData. When it
        // does answer it saves AVFoundation a second pass over the file.
        var artwork: Data?
        if includeArtwork, codec == .alac || codec == .aac {
            artwork = AudioFileProbe.albumArtwork(of: url)
        }

        // Deliberate: see the note on AVSyncMetadata for why the synchronous accessors.
        let tags = AVSyncMetadata.read(url: url, includeArtwork: includeArtwork && artwork == nil)

        var meta = RawMetadata()
        meta.codec = codec
        meta.title = tags.title
        meta.artist = tags.artist
        meta.albumArtist = tags.albumArtist
        meta.album = tags.album
        meta.genre = tags.genre
        meta.trackNumber = tags.trackNumber
        meta.trackTotal = tags.trackTotal
        meta.discNumber = tags.discNumber
        meta.year = tags.year
        meta.replayGainTrackGain = tags.replayGainTrackGain
        meta.replayGainTrackPeak = tags.replayGainTrackPeak
        meta.replayGainAlbumGain = tags.replayGainAlbumGain
        meta.replayGainAlbumPeak = tags.replayGainAlbumPeak
        meta.artworkData = artwork ?? tags.artworkData

        if let props {
            meta.sampleRate = props.sampleRate
            meta.channels = props.channels > 0 ? props.channels : 2
            meta.bitDepth = props.bitDepth > 0 ? props.bitDepth : nil
            meta.duration = props.duration
        }
        // AVURLAsset reports MP3 duration rounded up to a whole frame (3.030s for a 3.000s
        // file), so it is never allowed to stand in for MP3. Anything else is honest enough
        // to be a last resort when CoreAudio could not open the file.
        if meta.duration == 0, codec != .mp3, codec != .flac {
            meta.duration = tags.assetDuration
        }

        guard props != nil || meta.duration > 0 || tags.title != nil else {
            throw ReadError.unreadable(url)
        }
        return meta
    }
}
