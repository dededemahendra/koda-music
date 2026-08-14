import Foundation
import AVFoundation
import Accelerate

/// Streams one track from disk into the engine's pinned render format, in small
/// buffers, with ReplayGain multiplied into the samples on the way through.
///
/// Two measured facts shape this class and neither is negotiable:
///
/// 1. **One stateful `AVAudioConverter` for the whole track.** The sample-rate
///    converter's polyphase filter state and its input/output frame accounting have to
///    survive every chunk boundary. A fresh converter per chunk measured 19.59 samples
///    of discontinuity at *every* boundary and silently dropped 41% of the audio.
/// 2. **Buffers are built with `file.processingFormat`, never the output format.**
///    Building an output-format buffer and copying the file's frames into it produces
///    no error, no gap and the wrong pitch — 606.375 Hz where 660 Hz was intended.
///
/// Chunked at 100 ms this costs 38 KB per buffer against the 66 MB a whole 3-minute
/// track would take, and it gives ReplayGain somewhere exact to live: applied here it
/// lands on the join sample itself, where `AVAudioPlayerNode.volume` would ramp the old
/// track's gain 12 ms into the new one.
final class ChunkedTrackReader {

    let url: URL
    let file: AVAudioFile
    let outFormat: AVAudioFormat

    /// Linear ReplayGain multiplier, 1.0 for unity.
    let gain: Float

    /// Length of the playable span in seconds, ignoring encoder padding.
    let duration: Double

    /// Position within the track that the first delivered frame represents.
    let startSeconds: Double

    /// The file's own format, for diagnostics and format badges.
    var sourceFormat: AVAudioFormat { file.processingFormat }

    private let converter: AVAudioConverter?
    private let inChunk: AVAudioFrameCount = 8192
    private let firstFrame: AVAudioFramePosition
    private let endFrame: AVAudioFramePosition      // exclusive, in file frames

    private(set) var finished = false
    private(set) var lastError: Error?

    /// The encoder delay/padding this reader is skipping, if any.
    let trim: GaplessTrim?

    /// - Parameters:
    ///   - applyManualTrim: parse the LAME/packet-table gapless data and skip encoder
    ///     delay and padding here. Off by default because, measured on this machine,
    ///     `AVAudioFile` has already applied it — doing it twice eats real audio.
    init(url: URL,
         outFormat: AVAudioFormat,
         gain: Float,
         startSeconds: Double = 0,
         applyManualTrim: Bool = false) throws {
        self.url = url
        self.outFormat = outFormat
        self.gain = gain

        let file = try AVAudioFile(forReading: url)
        self.file = file
        let sourceRate = file.processingFormat.sampleRate
        guard sourceRate > 0 else { throw AudioEngineError.unsupportedFormat(url) }

        let trim = applyManualTrim
            ? GaplessTrimReader.manualTrim(url: url, fileLength: file.length)
            : nil
        self.trim = trim

        let first = min(trim?.priming ?? 0, file.length)
        let last: AVAudioFramePosition
        if let trim, trim.validFrames > 0 {
            last = min(file.length, first + trim.validFrames)
        } else if let trim {
            last = max(first, file.length - trim.remainder)
        } else {
            last = file.length
        }
        self.firstFrame = first
        self.endFrame = last
        self.duration = Double(max(0, last - first)) / sourceRate

        let clamped = max(0, min(startSeconds, duration))
        self.startSeconds = clamped
        file.framePosition = min(last, first + AVAudioFramePosition(clamped * sourceRate))

        if file.processingFormat == outFormat {
            converter = nil
        } else {
            guard let c = AVAudioConverter(from: file.processingFormat, to: outFormat) else {
                throw AudioEngineError.cannotConvert(url)
            }
            // 146.9 dB SRC SNR against 100.0 dB for the node's built-in resampler. Measured.
            c.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            c.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            converter = c
        }
    }

    /// The next converted, gain-applied buffer of at most `frames` OUTPUT frames,
    /// or nil once the track is exhausted.
    ///
    /// Does file I/O and codec work: call it from the feed queue, never from a render
    /// callback or a tap.
    func next(frames: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        if finished { return nil }
        guard frames > 0, let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: frames) else {
            finished = true
            return nil
        }

        if let converter {
            var error: NSError?
            let status = converter.convert(to: out, error: &error) { [self] _, statusOut in
                let remaining = endFrame - file.framePosition
                guard remaining > 0 else { statusOut.pointee = .endOfStream; return nil }
                let want = AVAudioFrameCount(min(AVAudioFramePosition(inChunk), remaining))
                guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                   frameCapacity: inChunk) else {
                    statusOut.pointee = .endOfStream
                    return nil
                }
                do {
                    try file.read(into: input, frameCount: want)
                } catch {
                    lastError = error
                    statusOut.pointee = .endOfStream
                    return nil
                }
                guard input.frameLength > 0 else { statusOut.pointee = .endOfStream; return nil }
                statusOut.pointee = .haveData
                return input
            }
            if status == .endOfStream { finished = true }
            if status == .error {
                finished = true
                if let error { lastError = error }
            }
        } else {
            let remaining = endFrame - file.framePosition
            guard remaining > 0 else { finished = true; return nil }
            let want = AVAudioFrameCount(min(AVAudioFramePosition(frames), remaining))
            do {
                try file.read(into: out, frameCount: want)
            } catch {
                lastError = error
                finished = true
                return nil
            }
            if file.framePosition >= endFrame { finished = true }
        }

        guard out.frameLength > 0 else { finished = true; return nil }
        applyGain(to: out)
        return out
    }

    /// Consume the pending error so it is only reported once.
    func clearError() { lastError = nil }

    private func applyGain(to buffer: AVAudioPCMBuffer) {
        guard gain != 1.0, let channels = buffer.floatChannelData else { return }
        var g = gain
        let n = vDSP_Length(buffer.frameLength)
        for channel in 0..<Int(buffer.format.channelCount) {
            vDSP_vsmul(channels[channel], 1, &g, channels[channel], 1, n)
        }
    }
}
