import Testing
@testable import KodaCore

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
