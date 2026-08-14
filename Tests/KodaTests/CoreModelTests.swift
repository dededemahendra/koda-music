import Testing
import Foundation
@testable import KodaCore

@Suite("Core models")
struct CoreModelTests {

    @Test func timecodeFormatting() {
        #expect(0.0.asTimecode == "0:00")
        #expect(59.4.asTimecode == "0:59")
        #expect(247.0.asTimecode == "4:07")
        #expect(3753.0.asTimecode == "1:02:33")
        #expect(Double.nan.asTimecode == "--:--")
        #expect((-1.0).asTimecode == "--:--")
    }

    @Test func sortKeyStripsArticlesAndDiacritics() {
        #expect(kodaSortKey("The Ellery") == "ellery")
        #expect(kodaSortKey("A Winged Victory") == "winged victory")
        #expect(kodaSortKey("Björk") == "bjork")
        // A word merely starting with "the" is not an article.
        #expect(kodaSortKey("Theatre of Voices") == "theatre of voices")
    }

    @Test func albumKeyGroupsCompilationsButSeparatesSameTitles() {
        let a = Album.key(albumArtist: "Various Artists", album: "Late Night")
        let b = Album.key(albumArtist: "Various Artists", album: "late night")
        let c = Album.key(albumArtist: "Marion Vale", album: "Late Night")
        #expect(a == b)
        #expect(a != c)
    }

    @Test func codecFromExtension() {
        #expect(Codec.from(fileExtension: "FLAC") == .flac)
        #expect(Codec.from(fileExtension: "m4a") == .alac)
        #expect(Codec.from(fileExtension: "txt") == .unknown)
        #expect(Codec.flac.isLossless)
        #expect(!Codec.mp3.isLossless)
    }

    @Test func formatBadge() {
        let hires = Track(id: 1, url: URL(fileURLWithPath: "/a.flac"), title: "t", artist: "a",
                          albumArtist: "a", album: "al", duration: 100,
                          sampleRate: 96000, bitDepth: 24, codec: .flac)
        #expect(hires.formatBadge == "FLAC 24/96")

        // bitDepth is nil for MP3 and ALAC — the badge must degrade, not print "0".
        let lossy = Track(id: 2, url: URL(fileURLWithPath: "/a.mp3"), title: "t", artist: "a",
                          albumArtist: "a", album: "al", duration: 100,
                          sampleRate: 44100, bitDepth: nil, codec: .mp3)
        #expect(lossy.formatBadge == "MP3 44.1")
    }
}
