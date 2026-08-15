import Testing
import Foundation
import CoreAudio
@testable import KodaCore
@testable import KodaAudio

@Suite("Output devices")
struct OutputDeviceTests {

    private let available = [
        AudioOutputDevice(uid: "BuiltInSpeakerDevice", name: "MacBook Pro Speakers",
                          isSystemDefault: true),
        AudioOutputDevice(uid: "AppleUSBAudioEngine:Focusrite", name: "Scarlett 2i2",
                          isSystemDefault: false)
    ]

    @Test func noPreferenceMeansFollowTheSystem() {
        let resolved = kodaResolveOutputDevice(preferredUID: nil, available: available)
        #expect(resolved.uid == nil)
        #expect(!resolved.lostPreferred)
    }

    @Test func aDeviceThatIsStillThereIsKept() {
        let resolved = kodaResolveOutputDevice(preferredUID: "AppleUSBAudioEngine:Focusrite",
                                               available: available)
        #expect(resolved.uid == "AppleUSBAudioEngine:Focusrite")
        #expect(!resolved.lostPreferred)
    }

    @Test func aDeviceThatHasGoneFallsBackAndSaysSo() {
        let resolved = kodaResolveOutputDevice(preferredUID: "SomeHeadphonesUnplugged",
                                               available: available)
        #expect(resolved.uid == nil, "fall back to the system default rather than silence")
        #expect(resolved.lostPreferred, "the user has to be told, not silently rerouted")
    }

    @Test func anEmptyDeviceListIsNotAFailedLookup() {
        let resolved = kodaResolveOutputDevice(preferredUID: "Anything", available: [])
        #expect(resolved.uid == nil)
        #expect(!resolved.lostPreferred,
                "no devices at all is a machine state, not a lost preference")
    }
}

@Suite("ReplayGain")
struct ReplayGainTests {

    private func settings(_ mode: ReplayGainMode, preamp: Double = 0,
                          clip: Bool = false) -> AudioSettings {
        var s = AudioSettings()
        s.replayGainMode = mode
        s.preampDB = preamp
        s.preventClipping = clip
        return s
    }

    @Test func offMeansUnityEvenWhenTheFileIsTagged() {
        let gain = kodaPlaybackGainDB(settings: settings(.off, preamp: 6),
                                      trackGain: -6.42, trackPeak: 0.988,
                                      albumGain: -7.31, albumPeak: 1.004)
        #expect(gain == nil, "with ReplayGain off, the preamp must not apply either")
    }

    @Test func trackModeUsesTheTrackTag() {
        let gain = kodaPlaybackGainDB(settings: settings(.track),
                                      trackGain: -6.42, trackPeak: 0.988,
                                      albumGain: -7.31, albumPeak: 1.004)
        #expect(gain == -6.42)
    }

    @Test func albumModeUsesTheAlbumTag() {
        let gain = kodaPlaybackGainDB(settings: settings(.album),
                                      trackGain: -6.42, trackPeak: 0.988,
                                      albumGain: -7.31, albumPeak: 1.004)
        #expect(gain == -7.31)
    }

    @Test func albumModeFallsBackToTheTrackTagWhenTheFileHasNoAlbumGain() {
        let gain = kodaPlaybackGainDB(settings: settings(.album),
                                      trackGain: -6.42, trackPeak: 0.988,
                                      albumGain: nil, albumPeak: nil)
        #expect(gain == -6.42)
    }

    @Test func anUntaggedFilePlaysAtUnity() {
        let gain = kodaPlaybackGainDB(settings: settings(.track, preamp: 6),
                                      trackGain: nil, trackPeak: nil,
                                      albumGain: nil, albumPeak: nil)
        #expect(gain == nil, "no tag is not the same as a gain of zero plus preamp")
    }

    @Test func preampAddsToTheTag() throws {
        let gain = try #require(kodaPlaybackGainDB(settings: settings(.track, preamp: 3),
                                                   trackGain: -6.42, trackPeak: nil,
                                                   albumGain: nil, albumPeak: nil))
        #expect(abs(gain - (-3.42)) < 1e-9)
    }

    @Test func clippingPreventionCapsAtThePeak() throws {
        // peak 0.988 leaves 20*log10(1/0.988) = 0.10487 dB of headroom.
        let gain = try #require(kodaPlaybackGainDB(settings: settings(.track, preamp: 12,
                                                                      clip: true),
                                                    trackGain: 0, trackPeak: 0.988,
                                                    albumGain: nil, albumPeak: nil))
        #expect(abs(gain - 0.10487) < 1e-4)
    }

    @Test func clippingPreventionNeverRaisesAQuietTrack() throws {
        // A peak well under 1.0 leaves headroom; the cap must not push the gain up to it.
        let gain = try #require(kodaPlaybackGainDB(settings: settings(.track, clip: true),
                                                    trackGain: -6.42, trackPeak: 0.5,
                                                    albumGain: nil, albumPeak: nil))
        #expect(gain == -6.42)
    }

    @Test func albumModeClipsAgainstTheAlbumPeak() throws {
        let gain = try #require(kodaPlaybackGainDB(settings: settings(.album, preamp: 6,
                                                                      clip: true),
                                                    trackGain: -6.42, trackPeak: 0.5,
                                                    albumGain: 0, albumPeak: 1.004))
        #expect(gain < 0, "an album that already exceeds full scale must be pulled down")
    }

    @Test func settingsRoundTripThroughJSON() throws {
        var s = AudioSettings()
        s.replayGainMode = .album
        s.preampDB = -3
        s.preventClipping = true
        s.followTrackSampleRate = true
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(AudioSettings.self, from: data) == s)
    }
}

@Suite("Device sample rates")
struct DeviceRateTests {

    /// What a typical interface reports: a set of discrete rates, each as a degenerate
    /// range whose minimum equals its maximum.
    private let discrete = [
        AudioValueRange(mMinimum: 44100, mMaximum: 44100),
        AudioValueRange(mMinimum: 48000, mMaximum: 48000),
        AudioValueRange(mMinimum: 96000, mMaximum: 96000)
    ]

    @Test func aDiscreteRateIsSupported() {
        #expect(HAL.rateSupported(48000, in: discrete))
        #expect(HAL.rateSupported(96000, in: discrete))
    }

    @Test func aRateTheDeviceDoesNotOfferIsNot() {
        #expect(!HAL.rateSupported(88200, in: discrete))
        #expect(!HAL.rateSupported(192000, in: discrete))
    }

    @Test func aContinuousRangeCoversEverythingInside() {
        let continuous = [AudioValueRange(mMinimum: 8000, mMaximum: 192000)]
        #expect(HAL.rateSupported(44100, in: continuous))
        #expect(!HAL.rateSupported(384000, in: continuous))
    }

    @Test func floatingPointSlopDoesNotLoseARate() {
        // Devices report 44100.000000001 often enough that an == test drops 44.1 kHz.
        let sloppy = [AudioValueRange(mMinimum: 44100.000000001,
                                      mMaximum: 44100.000000001)]
        #expect(HAL.rateSupported(44100, in: sloppy))
    }
}
