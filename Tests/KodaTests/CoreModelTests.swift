import Foundation
import Testing

@testable import KodaCore

// Command Line Tools ship no XCTest.framework, so the whole suite is swift-testing.
// Importing XCTest fails with "no such module", and `swift build` will not catch it
// because it does not build test targets.

@Suite("Core models")
struct CoreModelTests {

    @Test("Durations format as timecode, and nonsense degrades visibly")
    func timecodeFormatting() {
        #expect(0.0.asTimecode == "0:00")
        #expect(59.4.asTimecode == "0:59")
        #expect(247.0.asTimecode == "4:07")
        #expect(3753.0.asTimecode == "1:02:33")
        #expect(Double.nan.asTimecode == "--:--")
        #expect((-1.0).asTimecode == "--:--")
    }

    @Test("Sort keys drop leading articles and fold diacritics")
    func sortKeyNormalisation() {
        #expect(kodaSortKey("The Ellery") == "ellery")
        #expect(kodaSortKey("A Winged Victory") == "winged victory")
        #expect(kodaSortKey("Björk") == "bjork")
        // A word that merely begins with "the" is not an article.
        #expect(kodaSortKey("Theatre of Voices") == "theatre of voices")
    }

    @Test("Album keys hold compilations together and keep same-titled albums apart")
    func albumKeyGrouping() {
        let a = Album.key(albumArtist: "Various Artists", album: "Late Night")
        let b = Album.key(albumArtist: "Various Artists", album: "late night")
        let c = Album.key(albumArtist: "Marion Vale", album: "Late Night")
        #expect(a == b, "album keys should be case-insensitive")
        #expect(a != c, "the same title by a different album artist is a different album")
    }

    @Test("Codec is derived from the extension and knows what is lossless")
    func codecFromExtension() {
        #expect(Codec.from(fileExtension: "FLAC") == .flac)
        #expect(Codec.from(fileExtension: "m4a") == .alac)
        #expect(Codec.from(fileExtension: "txt") == .unknown)
        #expect(Codec.flac.isLossless)
        #expect(!Codec.mp3.isLossless)
    }

    @Test("Format badges degrade when the container hides the bit depth")
    func formatBadge() {
        let hires = Track(id: 1, url: URL(fileURLWithPath: "/a.flac"), title: "t", artist: "a",
                          albumArtist: "a", album: "al", duration: 100,
                          sampleRate: 96000, bitDepth: 24, codec: .flac)
        #expect(hires.formatBadge == "FLAC 24/96")

        // AVAudioFile reports bitsPerChannel = 0 for MP3 and ALAC, so bitDepth is often
        // nil outside FLAC. The badge must drop the depth rather than print "0".
        let lossy = Track(id: 2, url: URL(fileURLWithPath: "/a.mp3"), title: "t", artist: "a",
                          albumArtist: "a", album: "al", duration: 100,
                          sampleRate: 44100, bitDepth: nil, codec: .mp3)
        #expect(lossy.formatBadge == "MP3 44.1")
    }
}
