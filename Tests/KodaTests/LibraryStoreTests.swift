import Testing
import Foundation
@testable import KodaCore
@testable import KodaLibrary
@testable import KodaMetadata

@Suite("Library store")
struct LibraryStoreTests {

    @Test func albumReplayGainSurvivesAWriteAndARead() throws {
        let (store, dir) = try makeTempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }

        var meta = RawMetadata()
        meta.title = "Jóga"
        meta.artist = "Björk"
        meta.album = "Homogenic"
        meta.duration = 305
        meta.sampleRate = 44100
        meta.codec = .flac
        meta.replayGainTrackGain = -6.42
        meta.replayGainTrackPeak = 0.988
        meta.replayGainAlbumGain = -7.31
        meta.replayGainAlbumPeak = 1.004

        try store.upsert(url: URL(fileURLWithPath: "/m/joga.flac"), metadata: meta,
                         artworkKey: nil, fileSize: 1,
                         modifiedAt: Date(timeIntervalSince1970: 0), fileID: nil)

        let stored = try #require(try store.allTracks().first)
        #expect(stored.replayGainTrackGain == -6.42)
        #expect(stored.replayGainAlbumGain == -7.31)
        #expect(stored.replayGainAlbumPeak == 1.004)
    }

    // decodeTrack reads its columns positionally, so a qualified list has to keep both
    // the order and the spelling of every name. "file_id" is the trap: it contains "id",
    // and the substring replacement this replaced turned it into "file_t.id".
    @Test func qualifyingTheColumnListKeepsEveryNameIntact() {
        let plain = LibrarySchema.trackColumns
            .split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let qualified = LibrarySchema.trackColumns(qualifiedBy: "t")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        #expect(qualified == plain.map { "t.\($0)" })
        #expect(qualified.contains("t.file_id"))
        #expect(qualified.first == "t.id")
        #expect(!qualified.contains { $0.contains("file_t.") })
    }

    @Test func albumGainTagsAreRecognisedUnderEverySpelling() {
        #expect(TagValues.isAlbumGain("REPLAYGAIN_ALBUM_GAIN"))
        #expect(TagValues.isAlbumGain("com.apple.iTunes.replaygain_album_gain"))
        #expect(TagValues.isAlbumGain("com.apple.iTunes/replaygain_album_gain"))
        #expect(TagValues.isAlbumPeak("replaygain_album_peak"))
        #expect(!TagValues.isAlbumGain("replaygain_track_gain"))
    }
}
