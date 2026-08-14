import Foundation

/// Minimal, allocation-cheap FLAC metadata reader.
///
/// Reads ONLY the metadata blocks at the head of the file, never the audio frames.
/// Covers STREAMINFO (exact duration / sample rate / bit depth / channels),
/// VORBIS_COMMENT (all tags including REPLAYGAIN_*) and PICTURE (embedded artwork).
///
/// FLAC goes through this parser rather than AVFoundation because the system frameworks
/// expose no route at all to a FLAC PICTURE block, report FLAC's commonMetadata as empty,
/// and round FLAC duration up to a whole block. It is also about four times quicker.
public struct FLACMetadata: Sendable {

    public struct StreamInfo: Sendable, Equatable {
        public var sampleRate: Int
        public var channels: Int
        public var bitsPerSample: Int
        public var totalSamples: Int64
        public var minBlockSize: Int
        public var maxBlockSize: Int
        public var md5: String

        /// Exact duration. STREAMINFO's totalSamples is the true sample count, so this is
        /// exact, unlike AVURLAsset.duration which rounds up to a whole FLAC block.
        public var duration: Double {
            sampleRate > 0 ? Double(totalSamples) / Double(sampleRate) : 0
        }
    }

    public struct Picture: Sendable, Equatable {
        public var type: UInt32          // 3 == front cover, 0 == other
        public var mimeType: String
        public var desc: String
        public var width: Int
        public var height: Int
        public var depth: Int

        /// Byte range of the image bytes within the file, for a deferred read.
        /// nil when the picture came from a base64 METADATA_BLOCK_PICTURE comment,
        /// which has no meaningful file offset of its own.
        public var range: Range<Int>?

        /// Populated only when the read asked for `loadPictureData: true`.
        public var data: Data?
    }

    public var streamInfo: StreamInfo?
    /// Vorbis comments. Keys are upper-cased; a key may legally repeat, hence [String].
    public var tags: [String: [String]] = [:]
    public var pictures: [Picture] = []
    public var vendor: String = ""
    /// File offset where audio frames begin, i.e. the end of the metadata blocks.
    /// `fileSize - audioDataOffset` is the exact compressed audio size, for bitrate.
    public var audioDataOffset: Int = 0

    public func first(_ key: String) -> String? { tags[key.uppercased()]?.first }

    /// Front cover if present, else the first picture.
    public var frontCover: Picture? {
        pictures.first { $0.type == 3 } ?? pictures.first
    }

    public enum ParseError: Error, CustomStringConvertible {
        case notFLAC, truncated, badBlock
        public var description: String {
            switch self {
            case .notFLAC:   return "not a FLAC stream (no fLaC marker)"
            case .truncated: return "file ended inside a metadata block"
            case .badBlock:  return "malformed metadata block"
            }
        }
    }

    /// Bytes of a PICTURE block we read up front to reach the header fields. The header is
    /// nine 32-bit fields plus the MIME type and description, so this is generous; a block
    /// whose header somehow overruns it is re-read in full.
    private static let pictureHeaderProbe = 4096

    // MARK: - Parse

    public static func read(url: URL, loadPictureData: Bool = false) throws -> FLACMetadata {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        return try read(handle: fh, loadPictureData: loadPictureData)
    }

    public static func read(handle fh: FileHandle, loadPictureData: Bool) throws -> FLACMetadata {
        var offset = 0

        func read(_ n: Int, at off: Int) throws -> Data {
            try fh.seek(toOffset: UInt64(off))
            guard let d = try fh.read(upToCount: n), d.count == n else { throw ParseError.truncated }
            return d
        }

        // Some taggers put an ID3v2 tag in front of the fLaC marker. Skip it.
        let head = try read(10, at: 0)
        if head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 { // "ID3"
            let sz = (Int(head[6]) << 21) | (Int(head[7]) << 14) | (Int(head[8]) << 7) | Int(head[9])
            offset = 10 + sz
            if head[5] & 0x10 != 0 { offset += 10 } // footer present
        }

        let marker = try read(4, at: offset)
        guard marker == Data("fLaC".utf8) else { throw ParseError.notFLAC }
        offset += 4

        var out = FLACMetadata()

        while true {
            let h = try read(4, at: offset)
            let isLast = (h[0] & 0x80) != 0
            let type = h[0] & 0x7F
            let len = (Int(h[1]) << 16) | (Int(h[2]) << 8) | Int(h[3])
            let body = offset + 4
            guard len >= 0 else { throw ParseError.badBlock }

            switch type {
            case 0: // STREAMINFO
                guard len >= 34 else { throw ParseError.badBlock }
                out.streamInfo = parseStreamInfo(try read(34, at: body))

            case 4: // VORBIS_COMMENT
                parseVorbisComment(try read(len, at: body), loadPictureData: loadPictureData, into: &out)

            case 6: // PICTURE
                // A tag-only scan must not drag the whole cover through memory, so read just
                // enough of the block to reach the header and record the image byte range.
                let probeLen = loadPictureData ? len : min(len, pictureHeaderProbe)
                var parsed = parsePictureBlock(try read(probeLen, at: body), blockLength: len)
                if parsed == nil, probeLen < len {
                    parsed = parsePictureBlock(try read(len, at: body), blockLength: len)
                }
                if let (header, dataOffset, dataLength) = parsed {
                    var p = header
                    p.range = (body + dataOffset)..<(body + dataOffset + dataLength)
                    if loadPictureData { p.data = try read(dataLength, at: body + dataOffset) }
                    out.pictures.append(p)
                }

            default: // 1 PADDING, 2 APPLICATION, 3 SEEKTABLE, 5 CUESHEET: skipped, never read
                break
            }

            offset = body + len
            if isLast { break }
        }
        out.audioDataOffset = offset
        return out
    }

    // MARK: - Block parsers

    private static func parseStreamInfo(_ b: Data) -> StreamInfo {
        let a = [UInt8](b)
        func be(_ i: Int, _ n: Int) -> UInt64 {
            var v: UInt64 = 0
            for k in 0..<n { v = (v << 8) | UInt64(a[i + k]) }
            return v
        }
        let minBlock = Int(be(0, 2))
        let maxBlock = Int(be(2, 2))
        // bytes 10..17 pack: 20b sampleRate | 3b channels-1 | 5b bitsPerSample-1 | 36b totalSamples
        let packed = be(10, 8)
        let sampleRate = Int((packed >> 44) & 0xFFFFF)
        let channels = Int((packed >> 41) & 0x7) + 1
        let bits = Int((packed >> 36) & 0x1F) + 1
        let total = Int64(packed & 0xF_FFFF_FFFF)
        let md5 = a[18..<34].map { String(format: "%02x", $0) }.joined()
        return StreamInfo(sampleRate: sampleRate, channels: channels, bitsPerSample: bits,
                          totalSamples: total, minBlockSize: minBlock, maxBlockSize: maxBlock, md5: md5)
    }

    private static func parseVorbisComment(_ b: Data, loadPictureData: Bool, into out: inout FLACMetadata) {
        let a = [UInt8](b)
        var i = 0
        func le32() -> Int? {
            guard i + 4 <= a.count else { return nil }
            let v = Int(a[i]) | (Int(a[i+1]) << 8) | (Int(a[i+2]) << 16) | (Int(a[i+3]) << 24)
            i += 4
            return v
        }
        func str(_ n: Int) -> String? {
            guard n >= 0, i + n <= a.count else { return nil }
            let s = String(decoding: a[i..<(i+n)], as: UTF8.self)
            i += n
            return s
        }
        guard let vlen = le32(), let vendor = str(vlen), let count = le32() else { return }
        out.vendor = vendor
        for _ in 0..<max(0, count) {
            guard let n = le32(), let entry = str(n) else { return }
            guard let eq = entry.firstIndex(of: "=") else { continue }
            let key = String(entry[entry.startIndex..<eq]).uppercased()
            let value = String(entry[entry.index(after: eq)...])
            // Second, less common storage form: the whole PICTURE block, base64-encoded,
            // inside an ordinary comment. Taggers that cannot write native blocks use it.
            if key == "METADATA_BLOCK_PICTURE" {
                if let p = pictureFromBase64(value, loadPictureData: loadPictureData) {
                    out.pictures.append(p)
                }
                continue
            }
            out.tags[key, default: []].append(value)
        }
    }

    /// Parses the fixed header of a PICTURE block. `b` may be only the leading bytes of the
    /// block; `blockLength` is the block's true length, used to validate the image extent.
    /// Returns the header plus the image bytes' offset and length relative to the block.
    private static func parsePictureBlock(
        _ b: Data, blockLength: Int
    ) -> (Picture, dataOffset: Int, dataLength: Int)? {
        let a = [UInt8](b)
        var i = 0
        func be32() -> UInt32? {
            guard i + 4 <= a.count else { return nil }
            let v = (UInt32(a[i]) << 24) | (UInt32(a[i+1]) << 16) | (UInt32(a[i+2]) << 8) | UInt32(a[i+3])
            i += 4
            return v
        }
        func str(_ n: Int) -> String? {
            guard n >= 0, i + n <= a.count else { return nil }
            let s = String(decoding: a[i..<(i+n)], as: UTF8.self)
            i += n
            return s
        }
        guard let type = be32(),
              let mlen = be32(), mlen < 1024, let mime = str(Int(mlen)),
              let dlen = be32(), dlen < 65536, let desc = str(Int(dlen)),
              let w = be32(), let h = be32(), let depth = be32(), be32() != nil,
              let dataLen = be32() else { return nil }
        let length = Int(dataLen)
        guard length > 0, i + length <= blockLength else { return nil }
        let pic = Picture(type: type, mimeType: mime, desc: desc,
                          width: Int(w), height: Int(h), depth: Int(depth),
                          range: nil, data: nil)
        return (pic, i, length)
    }

    private static func pictureFromBase64(_ value: String, loadPictureData: Bool) -> Picture? {
        // Tag-only reads decode just the first few base64 groups: enough for the header,
        // and it keeps a multi-megabyte cover out of memory entirely.
        if !loadPictureData, let head = base64Prefix(value, symbols: 1024),
           let raw = Data(base64Encoded: head),
           let (header, _, length) = parsePictureBlock(raw, blockLength: Int.max),
           length > 0 {
            return header
        }
        guard let raw = Data(base64Encoded: value, options: .ignoreUnknownCharacters),
              let (header, dataOffset, dataLength) = parsePictureBlock(raw, blockLength: raw.count)
        else { return nil }
        var p = header
        if loadPictureData { p.data = raw.subdata(in: dataOffset..<(dataOffset + dataLength)) }
        return p
    }

    /// The first `symbols` base64 characters of `s`, skipping any line breaks a tagger
    /// inserted, so the truncated payload still decodes on a 4-symbol boundary.
    /// nil when the payload is shorter than that, in which case decode the lot.
    private static func base64Prefix(_ s: String, symbols: Int) -> String? {
        var out = String.UnicodeScalarView()
        out.reserveCapacity(symbols)
        var n = 0
        for ch in s.unicodeScalars {
            switch ch {
            case " ", "\n", "\r", "\t": continue
            case "=": return nil
            default:
                out.append(ch)
                n += 1
                if n == symbols { return String(out) }
            }
        }
        return nil
    }
}
