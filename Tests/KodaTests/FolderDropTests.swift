import Testing
import Foundation
@testable import KodaCore

@Suite("Dropped folders")
struct FolderDropTests {

    private func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    @Test func aFolderAddsItself() {
        let dropped = url("/Music/Marion Vale - Late Night")
        #expect(kodaFolderForDrop(dropped, isDirectory: true) == dropped)
    }

    @Test func aTrackAddsTheFolderItSitsIn() {
        // The library is folder-based: importing one file alone would leave the rest of
        // its album invisible, so a dropped track stands for its folder.
        let track = url("/Music/Late Night/01 Blue Hour.flac")
        #expect(kodaFolderForDrop(track, isDirectory: false) == url("/Music/Late Night"))
    }

    @Test func anExtensionKodaCannotPlayAddsNothing() {
        // Otherwise dragging a PDF onto the window would import whatever folder it
        // happened to be filed in.
        #expect(kodaFolderForDrop(url("/Music/Late Night/notes.pdf"), isDirectory: false) == nil)
        #expect(kodaFolderForDrop(url("/Music/Late Night/cover.jpg"), isDirectory: false) == nil)
    }

    @Test func theExtensionCheckIgnoresCase() {
        #expect(kodaFolderForDrop(url("/Music/A/01.FLAC"), isDirectory: false) == url("/Music/A"))
        #expect(kodaFolderForDrop(url("/Music/A/02.Mp3"), isDirectory: false) == url("/Music/A"))
    }

    @Test func severalTracksFromOneAlbumAreOneFolder() {
        let items = [
            (url: url("/Music/Late Night/01 Blue Hour.flac"), isDirectory: false),
            (url: url("/Music/Late Night/02 Slow Tide.flac"), isDirectory: false),
            (url: url("/Music/Late Night/03 Paper Lantern.flac"), isDirectory: false)
        ]
        #expect(kodaFoldersForDrop(items) == [url("/Music/Late Night")])
    }

    @Test func aMixedDropKeepsTheOrderItArrivedIn() {
        let items = [
            (url: url("/Music/Late Night/01.flac"), isDirectory: false),
            (url: url("/Music/Other Record"), isDirectory: true),
            (url: url("/Music/Late Night/02.flac"), isDirectory: false),
            (url: url("/Music/notes.txt"), isDirectory: false)
        ]
        #expect(kodaFoldersForDrop(items) == [url("/Music/Late Night"), url("/Music/Other Record")])
    }

    @Test func aFolderAlreadyWatchedIsCovered() {
        let existing = [url("/Music")]
        #expect(kodaFolderIsCovered(url("/Music"), by: existing))
        #expect(kodaFolderIsCovered(url("/Music/Late Night"), by: existing),
                "a folder inside a watched one would scan the same files twice")
    }

    @Test func aSiblingSharingANamePrefixIsNotCovered() {
        // The trap in a plain string-prefix test: "/Music/Rockabilly" starts with
        // "/Music/Rock" but is a different folder entirely.
        #expect(!kodaFolderIsCovered(url("/Music/Rockabilly"), by: [url("/Music/Rock")]))
        #expect(kodaFolderIsCovered(url("/Music/Rock/Live"), by: [url("/Music/Rock")]))
    }

    @Test func nothingIsCoveredByAnEmptyLibrary() {
        #expect(!kodaFolderIsCovered(url("/Music"), by: []))
    }

    // The same folder reached two ways has to be one entry, or it is added, bookmarked
    // and scanned twice. NSOpenPanel hands back a folder without a trailing slash;
    // deletingLastPathComponent() produces one with.
    @Test func oneFolderHasOneSpelling() {
        let fromPanel = url("/Music/Late Night")
        let fromDrop = kodaFolderForDrop(url("/Music/Late Night/01.flac"), isDirectory: false)
        #expect(fromDrop == kodaNormalisedFolder(fromPanel))
        #expect(kodaNormalisedFolder(URL(fileURLWithPath: "/Music/Late Night/"))
                == kodaNormalisedFolder(fromPanel))
    }
}
