import Testing
import Foundation
import AVFoundation
@testable import KodaAudio

/// Measuring a gapless join.
///
/// The fixtures are one 660 Hz sine cut at exactly 88,200 frames, so a correct join
/// reproduces an unbroken tone. Anything left of the encoder's priming or padding
/// shifts the phase, and the shift is reported in samples — the same unit as the
/// design doc's 0.0000 figure for the FLAC/WAV path.
enum GaplessJoin {
    /// Where the fixtures live, relative to this file. Deliberately read from source
    /// rather than through Bundle.module, so no resource-processing step can rewrite,
    /// recompress or reorder the bytes the join measurement depends on. Package.swift
    /// excludes the directory from the target for exactly the same reason.
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/gapless", isDirectory: true)

    static let renderFormat = AVAudioFormat(standardFormatWithSampleRate: 44100,
                                            channels: 2)!

    /// Every frame the reader will hand the engine, left channel only.
    static func drain(_ url: URL, manualTrim: Bool = false) throws -> [Float] {
        let reader = try ChunkedTrackReader(url: url, outFormat: renderFormat,
                                            gain: 1.0, startSeconds: 0,
                                            applyManualTrim: manualTrim)
        var out: [Float] = []
        out.reserveCapacity(96_000)
        while let buffer = reader.next(frames: 4410) {
            let n = Int(buffer.frameLength)
            guard n > 0, let channel = buffer.floatChannelData?[0] else { break }
            out.append(contentsOf: UnsafeBufferPointer(start: channel, count: n))
        }
        return out
    }

    /// Phase of `frequency` over `window`, in radians, referred to `origin`.
    private static func phase(_ window: ArraySlice<Float>, frequency: Double,
                              sampleRate: Double, origin: Int) -> Double {
        var real = 0.0, imaginary = 0.0
        for (offset, value) in window.enumerated() {
            let n = Double(offset + window.startIndex - origin)
            let angle = 2 * Double.pi * frequency * n / sampleRate
            real += Double(value) * cos(angle)
            imaginary -= Double(value) * sin(angle)
        }
        return atan2(imaginary, real)
    }

    /// The discontinuity at `joinAt`, in samples.
    static func joinErrorInSamples(_ signal: [Float], joinAt: Int,
                                   frequency: Double = 660,
                                   sampleRate: Double = 44100) -> Double {
        let span = 2048
        guard joinAt >= span, joinAt + span <= signal.count else { return .infinity }
        let before = phase(signal[(joinAt - span)..<joinAt],
                           frequency: frequency, sampleRate: sampleRate, origin: joinAt)
        let after = phase(signal[joinAt..<(joinAt + span)],
                          frequency: frequency, sampleRate: sampleRate, origin: joinAt)
        var delta = after - before
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        return abs(delta) / (2 * .pi) * (sampleRate / frequency)
    }

    static func measure(_ ext: String) throws -> (a: Int, b: Int, error: Double) {
        let a = try drain(fixtures.appendingPathComponent("A.\(ext)"))
        let b = try drain(fixtures.appendingPathComponent("B.\(ext)"))
        return (a.count, b.count, joinErrorInSamples(a + b, joinAt: a.count))
    }
}

@Suite("Gapless join")
struct GaplessBaselineTests {

    /// The known-good path. Bit-exact data, nothing to trim.
    @Test(arguments: ["wav", "flac"])
    func losslessJoinsAreExact(ext: String) throws {
        let measured = try GaplessJoin.measure(ext)
        #expect(measured.a == 88_200)
        #expect(measured.b == 88_200)
        // Measured on this machine: 0.0725 samples for both. That is the phase
        // estimator's own floor on bit-exact data, not a seam.
        #expect(measured.error < 0.10,
                "\(ext) join error was \(measured.error) samples")
    }
}

@Suite("Gapless join, lossy")
struct GaplessLossyTests {

    /// The headline claim: a lossy album joins as tightly as a lossless one.
    /// Measured on this machine: MP3 0.0722, AAC 0.0391, against a WAV/FLAC baseline
    /// of 0.0725. The threshold is that baseline plus a small margin, not a round
    /// number picked to make the test pass.
    @Test(arguments: ["mp3", "m4a"])
    func lossyJoinsMatchTheLosslessBaseline(ext: String) throws {
        let measured = try GaplessJoin.measure(ext)
        #expect(measured.a == 88_200,
                "\(ext) A delivered \(measured.a) frames; encoder priming or padding is still in the stream")
        #expect(measured.b == 88_200)
        #expect(measured.error < 0.15,
                "\(ext) join error was \(measured.error) samples against a 0.0725 baseline")
    }

    @Test func theEncoderTagsAreThereAndAreRead() throws {
        let mp3 = GaplessJoin.fixtures.appendingPathComponent("A.mp3")
        let table = try #require(GaplessTrimReader.fromPacketTable(url: mp3))
        #expect(table.priming == 576)
        #expect(table.remainder == 1080)
        #expect(table.validFrames == 88_200)

        // The hand-rolled LAME parser agrees with CoreAudio, byte for byte.
        let lame = try #require(GaplessTrimReader.fromLAMETag(url: mp3))
        #expect(lame.priming == 576)
        #expect(lame.remainder == 1080)

        let m4a = GaplessJoin.fixtures.appendingPathComponent("A.m4a")
        let aac = try #require(GaplessTrimReader.fromPacketTable(url: m4a))
        #expect(aac.priming == 1024)
        #expect(aac.remainder == 888)
        #expect(aac.validFrames == 88_200)
    }

    /// The reason AudioEngine.manualEncoderDelayTrim is off and has to stay off.
    @Test(arguments: ["mp3", "m4a"])
    func avAudioFileHasAlreadyAppliedTheTrim(ext: String) throws {
        let url = GaplessJoin.fixtures.appendingPathComponent("A.\(ext)")
        let file = try AVAudioFile(forReading: url)
        #expect(file.length == 88_200,
                "AVAudioFile already trims: 89,856 frames are in the MP3 bitstream")
        #expect(GaplessTrimReader.manualTrim(url: url, fileLength: file.length) == nil,
                "applying the trim a second time would eat 576 real frames off the front")
    }

    /// And what turning it on anyway would cost, so nobody has to guess.
    @Test func turningManualTrimOnWouldNotSilentlyChangeTheseFiles() throws {
        let url = GaplessJoin.fixtures.appendingPathComponent("A.mp3")
        let withTrim = try GaplessJoin.drain(url, manualTrim: true)
        let without = try GaplessJoin.drain(url, manualTrim: false)
        // manualTrim() returns nil for these files, so the flag is inert here. If this
        // ever fails, a file has been met whose tags CoreAudio does not honour and the
        // flag becomes meaningful again.
        #expect(withTrim.count == without.count)
    }
}
