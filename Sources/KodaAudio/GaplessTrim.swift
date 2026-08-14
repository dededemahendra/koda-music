import Foundation
import AVFoundation
import AudioToolbox

/// Encoder delay and padding for a lossy file, in frames of the file's own sample rate.
///
/// MP3 and AAC encoders emit whole frames, so the decoded stream is longer than the
/// audio that went in: `priming` frames of encoder warm-up at the front and
/// `remainder` frames of padding at the back. Playing those back is exactly the
/// silence that stops an MP3 album being gapless.
struct GaplessTrim: Equatable {
    var priming: AVAudioFramePosition
    var remainder: AVAudioFramePosition
    var validFrames: AVAudioFramePosition

    var isTrivial: Bool { priming == 0 && remainder == 0 }
}

enum GaplessTrimReader {

    /// What CoreAudio itself believes about the file, read from the packet table.
    ///
    /// This is the authoritative answer: it is derived from the same Xing/LAME tag or
    /// `iTunSMPB` atom a hand-rolled parser would read, and — measured on this machine —
    /// `AVAudioFile.length` has **already had it applied**. For `fixtures/test.mp3`
    /// (a 3.000 s tone, LAME/Lavc encoded) it reports
    /// `validFrames = 132300, priming = 576, remainder = 756`, and `AVAudioFile.length`
    /// is 132300, not the 133632 frames actually in the bitstream.
    ///
    /// Returns nil for uncompressed containers, which have no packet table.
    static func fromPacketTable(url: URL) -> GaplessTrim? {
        var fileID: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &fileID) == noErr,
              let fileID else { return nil }
        defer { AudioFileClose(fileID) }

        var info = AudioFilePacketTableInfo()
        var size = UInt32(MemoryLayout<AudioFilePacketTableInfo>.size)
        guard AudioFileGetProperty(fileID, kAudioFilePropertyPacketTableInfo, &size, &info) == noErr
        else { return nil }

        return GaplessTrim(priming: AVAudioFramePosition(max(0, info.mPrimingFrames)),
                           remainder: AVAudioFramePosition(max(0, info.mRemainderFrames)),
                           validFrames: max(0, info.mNumberValidFrames))
    }

    /// Parse the LAME/Xing "Info" tag out of an MP3 by hand.
    ///
    /// Only needed for files whose Xing header CoreAudio declines to parse; the packet
    /// table above is the normal path. Verified byte-for-byte against
    /// `fixtures/test.mp3`, where this returns delay 576 / padding 756 — identical to
    /// the numbers CoreAudio reports for the same file.
    ///
    /// Note the 529-frame decoder delay that the LAME specification adds on top of the
    /// stored value is deliberately **not** applied: CoreAudio's own priming figure for
    /// this file is the raw 576, so its decoder already accounts for it, and adding 529
    /// here would cut 12 ms off the front of every track.
    static func fromLAMETag(url: URL) -> GaplessTrim? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        // Skip an ID3v2 block if there is one; its size is a 28-bit syncsafe integer.
        var frameStart: UInt64 = 0
        if let head = try? handle.read(upToCount: 10), head.count == 10,
           head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 {
            let size = (Int(head[6]) << 21) | (Int(head[7]) << 14)
                     | (Int(head[8]) << 7) | Int(head[9])
            let hasFooter = (head[5] & 0x10) != 0
            frameStart = UInt64(10 + size + (hasFooter ? 10 : 0))
        }

        try? handle.seek(toOffset: frameStart)
        guard let block = try? handle.read(upToCount: 1024), block.count >= 200 else { return nil }
        let b = [UInt8](block)
        guard b[0] == 0xFF, (b[1] & 0xE0) == 0xE0 else { return nil }

        // Side-information length depends on MPEG version and channel mode.
        let isMPEG1 = ((b[1] >> 3) & 0x3) == 3
        let isMono = ((b[3] >> 6) & 0x3) == 3
        let sideInfo = isMPEG1 ? (isMono ? 17 : 32) : (isMono ? 9 : 17)

        let tagOffset = 4 + sideInfo
        guard tagOffset + 8 <= b.count else { return nil }
        let tag = String(bytes: b[tagOffset..<(tagOffset + 4)], encoding: .ascii)
        guard tag == "Xing" || tag == "Info" else { return nil }

        let flags = (UInt32(b[tagOffset + 4]) << 24) | (UInt32(b[tagOffset + 5]) << 16)
                  | (UInt32(b[tagOffset + 6]) << 8) | UInt32(b[tagOffset + 7])
        var p = tagOffset + 8
        if flags & 0x1 != 0 { p += 4 }    // frame count
        if flags & 0x2 != 0 { p += 4 }    // byte count
        if flags & 0x4 != 0 { p += 100 }  // seek table
        if flags & 0x8 != 0 { p += 4 }    // quality

        // The LAME extension: 9-byte encoder string, then fixed fields; the packed
        // 12-bit delay and 12-bit padding live at offsets 21...23.
        guard p + 24 <= b.count else { return nil }
        guard let encoder = String(bytes: b[p..<(p + 4)], encoding: .ascii),
              encoder == "LAME" || encoder == "Lavc" || encoder == "Lavf" else { return nil }

        let delay = (AVAudioFramePosition(b[p + 21]) << 4) | AVAudioFramePosition(b[p + 22] >> 4)
        let padding = (AVAudioFramePosition(b[p + 22] & 0x0F) << 8) | AVAudioFramePosition(b[p + 23])
        guard delay > 0 || padding > 0 else { return nil }
        return GaplessTrim(priming: delay, remainder: padding, validFrames: 0)
    }

    /// The trim to apply on top of what `AVAudioFile` already did — normally none.
    static func manualTrim(url: URL, fileLength: AVAudioFramePosition) -> GaplessTrim? {
        guard let table = fromPacketTable(url: url) else {
            guard url.pathExtension.lowercased() == "mp3" else { return nil }
            guard var lame = fromLAMETag(url: url) else { return nil }
            lame.validFrames = max(0, fileLength - lame.priming - lame.remainder)
            return lame.isTrivial ? nil : lame
        }
        // AVAudioFile.length == validFrames means the trim is already in force and
        // applying it a second time would eat real audio.
        guard table.validFrames > 0, fileLength > table.validFrames else { return nil }
        return table.isTrivial ? nil : table
    }
}
