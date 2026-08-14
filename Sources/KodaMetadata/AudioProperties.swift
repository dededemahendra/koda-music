import Foundation
import AudioToolbox
import KodaCore

/// The physical description of a file's audio, obtained without decoding a single frame.
/// AudioToolbox answers all of this from the container's headers in roughly 0.02 ms.
struct AudioProperties {
    var sampleRate: Double = 0
    var channels: Int = 0
    /// 0 when the container does not report it, which is the case for MP3 and AAC.
    var bitDepth: Int = 0
    /// Exact, from the packet table. Never the rounded-up figure AVURLAsset reports.
    var duration: Double = 0
    var formatID: AudioFormatID = 0
    var fileFormat: AudioFileTypeID = 0
}

enum AudioFileProbe {

    /// Opens the file, reads its format headers and closes it again. nil when the file is
    /// not something CoreAudio recognises.
    static func properties(of url: URL) -> AudioProperties? {
        var afid: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &afid) == noErr,
              let af = afid else { return nil }
        defer { AudioFileClose(af) }

        var p = AudioProperties()

        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioFileGetProperty(af, kAudioFilePropertyDataFormat, &size, &asbd) == noErr else {
            return nil
        }
        p.sampleRate = asbd.mSampleRate
        p.channels = Int(asbd.mChannelsPerFrame)
        p.formatID = asbd.mFormatID
        p.bitDepth = Int(asbd.mBitsPerChannel)

        // Lossless compressed formats report the original depth here; lossy formats fail.
        var srcBits: Int32 = 0
        size = UInt32(MemoryLayout<Int32>.size)
        if AudioFileGetProperty(af, kAudioFilePropertySourceBitDepth, &size, &srcBits) == noErr,
           srcBits > 0 {
            p.bitDepth = Int(srcBits)
        }

        var fileType: AudioFileTypeID = 0
        size = UInt32(MemoryLayout<AudioFileTypeID>.size)
        if AudioFileGetProperty(af, kAudioFilePropertyFileFormat, &size, &fileType) == noErr {
            p.fileFormat = fileType
        }

        // Exact frame count, no decode. Compressed formats carry a packet table whose
        // mNumberValidFrames excludes encoder priming and padding: this is the only
        // trustworthy MP3 duration. PCM has no packet table, so count packets instead.
        var frames: Int64 = 0
        var pti = AudioFilePacketTableInfo()
        size = UInt32(MemoryLayout<AudioFilePacketTableInfo>.size)
        if AudioFileGetProperty(af, kAudioFilePropertyPacketTableInfo, &size, &pti) == noErr {
            frames = pti.mNumberValidFrames
        } else {
            var packets: Int64 = 0
            size = UInt32(MemoryLayout<Int64>.size)
            if AudioFileGetProperty(af, kAudioFilePropertyAudioDataPacketCount,
                                    &size, &packets) == noErr {
                frames = packets * Int64(asbd.mFramesPerPacket)
            }
        }
        if asbd.mSampleRate > 0, frames > 0 {
            p.duration = Double(frames) / asbd.mSampleRate
        } else {
            var estimated: Double = 0
            size = UInt32(MemoryLayout<Double>.size)
            if AudioFileGetProperty(af, kAudioFilePropertyEstimatedDuration,
                                    &size, &estimated) == noErr {
                p.duration = estimated
            }
        }
        return p
    }

    /// Embedded cover art via CoreAudio. Only m4a actually answers: MP3 rejects the property
    /// outright with 'pty?', and FLAC is the nasty one, returning noErr with a NULL CFData.
    /// Hence the nil check on the data rather than trusting the OSStatus.
    static func albumArtwork(of url: URL) -> Data? {
        var afid: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &afid) == noErr,
              let af = afid else { return nil }
        defer { AudioFileClose(af) }

        var size: UInt32 = 0
        var writable: UInt32 = 0
        guard AudioFileGetPropertyInfo(af, kAudioFilePropertyAlbumArtwork,
                                       &size, &writable) == noErr else { return nil }

        // The property hands back a +1 CFData, hence takeRetainedValue.
        var artwork: Unmanaged<CFData>?
        var valueSize = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioFileGetProperty(af, kAudioFilePropertyAlbumArtwork,
                                   &valueSize, &artwork) == noErr else { return nil }
        guard let data = artwork?.takeRetainedValue() as Data?, !data.isEmpty else { return nil }
        return data
    }

    /// The codec actually in the file. An .m4a may hold ALAC or AAC, and .wav and .aiff
    /// share one format ID, so neither can be decided from the extension alone.
    static func codec(formatID: AudioFormatID, fileFormat: AudioFileTypeID,
                      fallback: Codec) -> Codec {
        switch formatID {
        case kAudioFormatFLAC:
            return .flac
        case kAudioFormatAppleLossless:
            return .alac
        case kAudioFormatMPEGLayer1, kAudioFormatMPEGLayer2, kAudioFormatMPEGLayer3:
            return .mp3
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2,
             kAudioFormatMPEG4AAC_LD, kAudioFormatMPEG4AAC_ELD, kAudioFormatMPEG4AAC_ELD_SBR,
             kAudioFormatMPEG4AAC_ELD_V2, kAudioFormatMPEG4AAC_Spatial:
            return .aac
        case kAudioFormatLinearPCM:
            switch fileFormat {
            case kAudioFileAIFFType, kAudioFileAIFCType: return .aiff
            case kAudioFileWAVEType: return .wav
            default: return fallback == .aiff ? .aiff : .wav
            }
        default:
            return fallback
        }
    }
}
