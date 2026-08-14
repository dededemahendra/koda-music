# New Capabilities Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the six capabilities that v1 deliberately left out — tag editing, smart playlists, a ten band equaliser, Last.fm scrobbling, lyrics and folder browsing — without weakening the gapless guarantee, the read-only-by-default posture, or the measured behaviour the existing modules depend on.

**Architecture:** Every new pure model (tag edits, smart-playlist rules, EQ settings, lyrics, folder tree) lands in `KodaCore` so it is testable from the existing `KodaTests` target with no UI. Format-specific tag *writing* is hand-rolled in `KodaMetadata` beside the existing readers. Rule-to-SQL translation and the new play-statistics columns live in `KodaLibrary`. The equaliser is one `AVAudioUnitEQ` attached once at engine construction and never reconnected. Network access is quarantined in a brand-new `KodaScrobble` target so "does this app talk to the internet" has a one-line answer.

**Tech Stack:** Swift 6.1.2 / SwiftPM (no Xcode), Swift 5 language mode, macOS 14 deployment target on the macOS 15.5 SDK, SwiftUI (dark only), GRDB 7.11.1 + raw SQLite3, AVFoundation / AVAudioEngine, CryptoKit, URLSession, Security (Keychain).

## Global Constraints

- Build the app with `cd /Users/warrenroberts/Developer/Project/gede/koda-music && bash build-app.sh`. There is no `xcodebuild` on this machine and no Xcode.
- Run tests with `cd /Users/warrenroberts/Developer/Project/gede/koda-music && swift test`. Every test this plan adds goes in the `KodaTests` target. (Plan 2 also adds per-module test targets beside it; leave those alone.)

- The build must stay at **zero warnings**. Deprecated AVFoundation APIs are used behind an `@available(macOS, deprecated: N.N, message: "...")` wrapper enum, exactly as `Sources/KodaMetadata/AVSyncMetadata.swift` already does. Do not add `-suppress-warnings`.
- SwiftData is unusable (Command Line Tools ship no `libSwiftDataMacros.dylib`). Persistence is SQLite through GRDB plus the raw `RawStatement` wrapper in `Sources/KodaLibrary/SQLiteSupport.swift`.
- No macOS 26-only API. The SDK is MacOSX15.5. No `glassEffect`, no Liquid Glass.
- All targets keep `.swiftLanguageMode(.v5)`. Do not turn on strict concurrency in this plan. **Sequencing note:** Plan 2's Part 3 (its Tasks 12-17) flips the whole package to `.swiftLanguageMode(.v6)`, and it is deliberately held back until *after* this plan and Plan 4 finish, precisely so this plan's new code does not invalidate a completed migration. So `let mode: [SwiftSetting] = [.swiftLanguageMode(.v5)]` still exists in `Package.swift` when you start, and every new target you declare uses it. Write the new code Sendable-clean anyway where it costs nothing (value types `Sendable`, stored closures `@Sendable`, `@MainActor` on anything touching AppKit) so Plan 2's Part 3 has less to fix afterwards.
- User-facing strings are Australian English, sentence case, no em dashes, no exclamation marks. Colours and metrics come from `Theme` in `Sources/KodaUI/Views/Theme.swift`; never hard-code a colour.
- Comments explain WHY, and only where the reason is non-obvious.
- Conventional Commits. The repository already exists (created in Plan 1); every task ends with a commit on the current branch.
- **Audio invariant:** the render format above `outputNode` is pinned for the life of the engine (Float32, non-interleaved, stereo) and nothing may reconnect the graph after `AudioEngine.init`. Buffers are always built with `file.processingFormat`; the alternative was measured to render 606.375 Hz where 660 Hz was intended, silently.
  **One exception now exists.** Plan 1's Task 25 added an opt-in "follow the track's sample rate" setting, and with it a `private func rebuildGraph(atRate:)` in `AudioEngine` that *does* reconnect the graph — but only between tracks, only when the user has switched the setting on, and only while the engine is stopped. Task 18 of this plan has to teach that one method about the EQ node; see Task 18, Step 3b. Nothing else may reconnect anything.
- **Assumed from Plan 1** (verify the exact spelling with `sqlite3 <library.sqlite> .schema` before Task 15, and rename mechanically if it differs): a `playlists` table with `id INTEGER PRIMARY KEY` and `name TEXT NOT NULL`, a `playlist_tracks` join table, a `Playlist` model in `KodaCore`, `Route.playlist(Int64)` in `Sources/KodaUI/Views/Navigator.swift`, and `AppModel.playlists` feeding `SidebarView.playlists`. Smart playlists extend that table; they do not create a parallel one.
- Where a task says "Modify" and gives no line numbers, anchor on the named symbol: the file has moved under Plans 1 and 2 and stale line numbers are worse than none.

### ⚠️ XCTest does not exist on this machine. Convert every test in this plan as you write it.

**This is not optional and it is not a style preference.** `/Library/Developer/CommandLineTools` ships no `XCTest.framework`, so `import XCTest` fails to compile with `error: no such module 'XCTest'`. Every `import XCTest`, `XCTestCase` and `XCTAssert…` in the code blocks below is **wrong as written** and must be transcribed into swift-testing (`Testing.framework`, library version 124.4, verified present) before you run it. Plans 1, 2 and 4 are already written this way; only this plan was drafted against XCTest.

Transcribe mechanically, using this table and nothing else:

| Written in this plan | Write this instead |
|---|---|
| `import XCTest` | `import Testing` (add `import Foundation` when the test uses `URL`, `Data` or `Date`) |
| `final class FooTests: XCTestCase {` | `@Suite struct FooTests {` — **keep the type name exactly**, so every `swift test --filter FooTests` line in this plan stays correct |
| `func testSomeThing() {` | `@Test func someThing() {` |
| `func testSomeThing() throws {` | `@Test func someThing() throws {` |
| `override func setUpWithError() throws { … }` | an `init() throws { … }` on the struct (swift-testing makes a fresh instance per test, so this runs per test exactly as `setUp` did) |
| `override func tearDownWithError() throws { … }` / `override func tearDown()` | `deinit { … }` if the cleanup cannot throw; otherwise do the cleanup at the end of each test, or hold the resource in a `TempDirectory` whose own `deinit` removes it |
| `XCTAssertEqual(a, b)` | `#expect(a == b)` |
| `XCTAssertEqual(a, b, "why")` | `#expect(a == b, "why")` |
| `XCTAssertEqual(a, b, accuracy: t)` | `#expect(abs(a - b) <= t)` |
| `XCTAssertEqual(a, b, accuracy: t, "why")` | `#expect(abs(a - b) <= t, "why")` |
| `XCTAssertTrue(x)` / `XCTAssertFalse(x)` | `#expect(x)` / `#expect(!x)` |
| `XCTAssertNil(x)` / `XCTAssertNotNil(x)` | `#expect(x == nil)` / `#expect(x != nil)` |
| `XCTAssertLessThan(a, b)` / `XCTAssertGreaterThan(a, b)` | `#expect(a < b)` / `#expect(a > b)` |
| `try XCTUnwrap(x)` | `try #require(x)` (the enclosing function must be `throws`) |
| `XCTAssertThrowsError(try f())` | `#expect(throws: (any Error).self) { try f() }` |
| `XCTAssertThrowsError(try f()) { error in … }` | `let e = #expect(throws: TheErrorType.self) { try f() }` then assert on `e` |
| `XCTAssertNoThrow(try f())` | `#expect(throws: Never.self) { try f() }` |
| `XCTFail("why")` | `Issue.record("why")` |

A worked example, taken from Task 10 of this plan:

```swift
// As drafted (does not compile):
final class TagEditDraftTests: XCTestCase {
    func testAnUnchangedDraftProducesAnEmptyEdit() {
        let original = TagEditDraft.make(from: [one, two])
        XCTAssertTrue(original.edit(against: original).isEmpty)
    }
}

// As you must write it:
@Suite struct TagEditDraftTests {
    @Test func anUnchangedDraftProducesAnEmptyEdit() {
        let original = TagEditDraft.make(from: [one, two])
        #expect(original.edit(against: original).isEmpty)
    }
}
```

Two rules that keep the rest of this plan valid: **keep every test type name unchanged** (the `--filter` line in each task's Step 2 and Step 4 depends on it), and **keep every assertion's meaning unchanged** — a failing-first test that has been quietly weakened during transcription is worse than no test.

## Risk register — read this before starting

| Group | Risk | Why | Mitigation baked into the tasks |
|---|---|---|---|
| **A. Tag editing** | **Highest.** It writes to the user's own irreplaceable files. | No system API writes FLAC tags at all, so the Vorbis comment and ID3v2 writers are hand-rolled byte work. A wrong 24-bit block length or a v2.3 frame size read as synchsafe corrupts a file silently. | Never write in place: every write goes to a sibling temp file and is swapped in with `FileManager.replaceItemAt`. Every comment or frame the app does not understand is copied **verbatim as bytes**, never re-encoded. Audio frames are copied byte-for-byte and never decoded. Preflight refuses read-only files, read-only volumes, ejected volumes and low disk. A dry run shows the exact before/after per file, and one level of undo is kept in memory. WAV and AIFF are refused outright rather than half-supported. |
| **D. Last.fm** | High. First network access in an app whose design doc says "no network, no telemetry". | Credentials, a background queue and retries are all new failure surface. | A separate `KodaScrobble` target; off by default; no request is ever built unless the user has enabled it and supplied their own API key; the key and session live in the Keychain, never in `UserDefaults`; the design doc is amended in the final task so the claim in it stays true. |
| **C. Equaliser** | Medium-high. It edits a measured, fragile audio graph. | The 0.0000-sample join depends on one player node feeding one pinned format with nothing reconfigured mid-stream. | The EQ node is attached **once, in `init`**, and only ever has parameters changed afterwards. Bypass is the default. Task 19 re-measures the join with EQ bypassed, with EQ flat and with EQ boosted, and fails if the error moves off 0.0000 samples. |
| **B. Smart playlists** | Medium. Schema change to a live table. | Play counts, ratings and an added-at date have to be added to `tracks` without the scanner's upsert trampling them on every rescan. | The new columns are absent from the upsert's `DO UPDATE SET` list, so a rescan can never reset a play count. `added_at` is backfilled from `modified_at`, which is honest about not knowing. |
| **E. Lyrics** | Low. Read-only, local only. | — | No network lyrics service is planned or permitted. |
| **F. Folder browsing** | Lowest. A derived view over data already in memory. | — | Pure tree build over `AppModel.tracks`, no new storage. |

---

## File Structure

### Created

| File | Single responsibility |
|---|---|
| `Sources/KodaCore/TagEditing.swift` | `TagFieldEdit`, `TagEdit`, `TagSnapshot`, `TagEditDraft` — what a tag change is, before any format sees it |
| `Sources/KodaMetadata/TagWriteGuard.swift` | Refuse to start a write that cannot safely finish |
| `Sources/KodaMetadata/AtomicFileReplace.swift` | Temp-file-plus-swap so a half-written file can never replace a good one |
| `Sources/KodaMetadata/FLACCommentBlock.swift` | Byte-exact Vorbis comment list: parse, edit, serialise |
| `Sources/KodaMetadata/FLACTagWriter.swift` | Rebuild a FLAC metadata section, audio frames untouched |
| `Sources/KodaMetadata/ID3v2Writer.swift` | Rebuild an ID3v2.3/2.4 tag on an MP3, unknown frames preserved |
| `Sources/KodaMetadata/MPEG4TagWriter.swift` | iTunes atoms on `.m4a` via a passthrough export |
| `Sources/KodaMetadata/TagWriter.swift` | `MetadataWriting` facade; dispatch on extension, refuse what is not supported |
| `Sources/KodaUI/Views/TagEditorSheet.swift` | The edit-tags sheet, its dry run and its warnings |
| `Sources/KodaCore/PlayStatistics.swift` | `PlayThreshold` — when a play counts, shared by play counts and scrobbling |
| `Sources/KodaCore/SmartPlaylist.swift` | Rule model, comparators, validation, JSON shape |
| `Sources/KodaLibrary/SmartQueryBuilder.swift` | Rules to parameterised SQL |
| `Sources/KodaLibrary/SmartPlaylistStore.swift` | Reading and writing smart definitions on the Plan 1 playlists table |
| `Sources/KodaUI/Views/SmartPlaylistEditor.swift` | Rule editor sheet |
| `Sources/KodaCore/EQSettings.swift` | Ten band gains, preamp, presets, clamping |
| `Sources/KodaUI/Views/EqualiserPanel.swift` | EQ popover: sliders, presets, on/off |
| `Sources/KodaScrobble/LastFMSignature.swift` | Canonical string and `api_sig` |
| `Sources/KodaScrobble/CredentialStore.swift` | `CredentialStoring`, Keychain and in-memory implementations |
| `Sources/KodaScrobble/LastFMClient.swift` | The four API calls and error classification |
| `Sources/KodaScrobble/ScrobbleQueue.swift` | Persisted offline queue with backoff |
| `Sources/KodaScrobble/Scrobbler.swift` | Orchestration: now playing, threshold, flush |
| `Sources/KodaUI/Views/ScrobbleSettingsView.swift` | Opt-in, key entry, connect and disconnect |
| `Sources/KodaCore/Lyrics.swift` | `Lyrics`, `LyricsLine`, the LRC parser, active-line lookup |
| `Sources/KodaMetadata/LyricsReader.swift` | Embedded lyrics plus `.lrc` sidecar |
| `Sources/KodaUI/Views/LyricsPane.swift` | Lyrics column in the now-playing view |
| `Sources/KodaCore/FolderTree.swift` | Build a directory tree from tracks; collect tracks under a node |
| `Sources/KodaUI/Views/FolderBrowserView.swift` | The file-tree page |
| `Tests/KodaTests/Fixtures/AudioFixtures.swift` | Synthetic FLAC, MP3 and M4A files for the writer tests |
| `Tests/KodaTests/*Tests.swift` | One test file per task, named in the task |

### Modified

| File | Change |
|---|---|
| `Package.swift` | New `KodaScrobble` target; `KodaUI` depends on it; test target gains `KodaScrobble` and `KodaScanner` |
| `Sources/KodaCore/Contracts.swift` | `MetadataWriting`, `AudioEqualising`, four new `LibraryStoring` members |
| `Sources/KodaCore/Models.swift` | `Track` gains `playCount`, `lastPlayedAt`, `addedAt`, `rating` |
| `Sources/KodaLibrary/LibrarySchema.swift` | Migrations `v4_play_stats` and `v5_smart_playlists`; upsert and column list updated |
| `Sources/KodaLibrary/LibraryStore.swift` | Decode the new columns, `recordPlay`, `setRating`, `koda_fold` SQL function |
| `Sources/KodaAudio/AudioEngine.swift` | `AVAudioUnitEQ` attached in `init`, `applyEqualiser` |
| `Sources/KodaUI/AppModel.swift` | Tag edits and undo, play recording, smart playlists, EQ, scrobbler, lyrics, folder tree |
| `Sources/KodaUI/Views/TrackListView.swift` | Multi-selection and a context menu |
| `Sources/KodaUI/Views/SidebarView.swift` | Folders row, smart playlist rows |
| `Sources/KodaUI/Views/Navigator.swift` | `Route.folders`, `Route.smartPlaylist(Int64)` |
| `Sources/KodaUI/Views/RootView.swift` | New routes, the tag editor sheet, the settings sheet |
| `Sources/KodaUI/Views/NowPlayingView.swift` | Lyrics column |
| `Sources/KodaUI/Views/TransportBar.swift` | EQ toggle beside the queue button (anchor: the `IconButton(symbol: "list.bullet"…)` around line 172) |
| `docs/superpowers/specs/2026-08-13-koda-music-design.md` | Scope, the network claim, and known gaps |

---

## Group A — Tag editing

### Task 1: Tag edit model and the writing contract

**Files:**
- Create: `Sources/KodaCore/TagEditing.swift`
- Modify: `Sources/KodaCore/Contracts.swift` (add a `// MARK: - Metadata writing` section after the existing `MetadataReading` block, lines 8-14)
- Test: `Tests/KodaTests/TagEditModelTests.swift`

**Interfaces:**
- Consumes: `RawMetadata` from `Sources/KodaCore/Models.swift`.
- Produces: `TagFieldEdit<Value>`, `TagEdit`, `TagSnapshot`, `MetadataWriting`, `TagWriteError`.

Background the implementer needs: a tag edit has three states per field, not two. "Leave it alone" matters as much as "set it" because a multi-track edit must not stamp one track's title over eleven others. That is why every property is `TagFieldEdit<T>?` — `nil` means untouched, `.set(v)` writes `v`, `.clear` removes the tag from the file.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/TagEditModelTests.swift
import XCTest
@testable import KodaCore

final class TagEditModelTests: XCTestCase {

    func testEmptyEditTouchesNothing() {
        XCTAssertTrue(TagEdit().isEmpty)
        var edit = TagEdit()
        edit.genre = .clear
        XCTAssertFalse(edit.isEmpty)
    }

    func testAppliedDistinguishesUntouchedFromCleared() {
        let before = TagSnapshot(title: "Jóga", artist: "Björk", albumArtist: "Björk",
                                 album: "Homogenic", year: 1997, genre: "Electronic",
                                 trackNumber: 3)
        var edit = TagEdit()
        edit.title = .set("Joga")
        edit.genre = .clear

        let after = edit.applied(to: before)
        XCTAssertEqual(after.title, "Joga")
        XCTAssertNil(after.genre)
        XCTAssertEqual(after.artist, "Björk", "an untouched field must survive the edit")
        XCTAssertEqual(after.year, 1997)
    }

    func testInverseOnlyCoversTheFieldsTheEditTouched() {
        let before = TagSnapshot(title: "Jóga", artist: "Björk", albumArtist: "Björk",
                                 album: "Homogenic", year: 1997, genre: nil, trackNumber: 3)
        var edit = TagEdit()
        edit.title = .set("Joga")
        edit.genre = .set("Electronic")

        let undo = before.inverse(of: edit)
        XCTAssertEqual(undo.title, .set("Jóga"))
        XCTAssertEqual(undo.genre, .clear, "a field that had no value undoes to a removal")
        XCTAssertNil(undo.album, "undo must not rewrite a field the edit never touched")

        XCTAssertEqual(undo.applied(to: edit.applied(to: before)), before)
    }

    func testSnapshotFromRawMetadataKeepsNilsNil() {
        var raw = RawMetadata()
        raw.title = "Jóga"
        raw.trackNumber = 3
        let snapshot = TagSnapshot(from: raw)
        XCTAssertEqual(snapshot.title, "Jóga")
        XCTAssertEqual(snapshot.trackNumber, 3)
        XCTAssertNil(snapshot.album)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter TagEditModelTests`   Expected: FAIL with "cannot find 'TagEdit' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/TagEditing.swift
import Foundation

/// One field of a tag edit.
///
/// Three states, not two. `nil` at the property level means "leave this field alone",
/// which is what makes a twelve-track edit safe: only the fields the user actually
/// typed into are written, and the other eleven titles survive untouched.
public enum TagFieldEdit<Value: Sendable & Equatable>: Sendable, Equatable {
    case set(Value)
    case clear

    public var value: Value? {
        if case .set(let value) = self { return value }
        return nil
    }
}

/// The fields Koda is prepared to write. Deliberately short: everything here maps
/// cleanly onto Vorbis comments, ID3v2 text frames and iTunes atoms alike.
public struct TagEdit: Sendable, Equatable {
    public var title: TagFieldEdit<String>?
    public var artist: TagFieldEdit<String>?
    public var albumArtist: TagFieldEdit<String>?
    public var album: TagFieldEdit<String>?
    public var year: TagFieldEdit<Int>?
    public var genre: TagFieldEdit<String>?
    public var trackNumber: TagFieldEdit<Int>?

    public init(title: TagFieldEdit<String>? = nil, artist: TagFieldEdit<String>? = nil,
                albumArtist: TagFieldEdit<String>? = nil, album: TagFieldEdit<String>? = nil,
                year: TagFieldEdit<Int>? = nil, genre: TagFieldEdit<String>? = nil,
                trackNumber: TagFieldEdit<Int>? = nil) {
        self.title = title; self.artist = artist; self.albumArtist = albumArtist
        self.album = album; self.year = year; self.genre = genre
        self.trackNumber = trackNumber
    }

    public var isEmpty: Bool {
        title == nil && artist == nil && albumArtist == nil && album == nil
            && year == nil && genre == nil && trackNumber == nil
    }

    public func applied(to snapshot: TagSnapshot) -> TagSnapshot {
        var out = snapshot
        func apply<T>(_ field: TagFieldEdit<T>?, _ target: inout T?) {
            guard let field else { return }
            switch field {
            case .set(let value): target = value
            case .clear: target = nil
            }
        }
        apply(title, &out.title)
        apply(artist, &out.artist)
        apply(albumArtist, &out.albumArtist)
        apply(album, &out.album)
        apply(year, &out.year)
        apply(genre, &out.genre)
        apply(trackNumber, &out.trackNumber)
        return out
    }
}

/// What a file's tags were before an edit. Also the undo record: an inverse edit is
/// built from it, so undo needs no format-specific knowledge at all.
public struct TagSnapshot: Sendable, Equatable {
    public var title: String?
    public var artist: String?
    public var albumArtist: String?
    public var album: String?
    public var year: Int?
    public var genre: String?
    public var trackNumber: Int?

    public init(title: String? = nil, artist: String? = nil, albumArtist: String? = nil,
                album: String? = nil, year: Int? = nil, genre: String? = nil,
                trackNumber: Int? = nil) {
        self.title = title; self.artist = artist; self.albumArtist = albumArtist
        self.album = album; self.year = year; self.genre = genre
        self.trackNumber = trackNumber
    }

    public init(from metadata: RawMetadata) {
        self.init(title: metadata.title, artist: metadata.artist,
                  albumArtist: metadata.albumArtist, album: metadata.album,
                  year: metadata.year, genre: metadata.genre,
                  trackNumber: metadata.trackNumber)
    }

    /// The edit that puts these values back. Only the fields `edit` touched appear in
    /// it, so undoing a title change can never rewrite the album as a side effect.
    public func inverse(of edit: TagEdit) -> TagEdit {
        var back = TagEdit()
        func restore<T>(_ touched: TagFieldEdit<T>?, _ old: T?) -> TagFieldEdit<T>? {
            guard touched != nil else { return nil }
            if let old { return .set(old) }
            return .clear
        }
        back.title = restore(edit.title, title)
        back.artist = restore(edit.artist, artist)
        back.albumArtist = restore(edit.albumArtist, albumArtist)
        back.album = restore(edit.album, album)
        back.year = restore(edit.year, year)
        back.genre = restore(edit.genre, genre)
        back.trackNumber = restore(edit.trackNumber, trackNumber)
        return back
    }
}
```

```swift
// Sources/KodaCore/Contracts.swift — append after the MetadataReading block

// MARK: - Metadata writing

/// Writing tags back to the user's files. Kept separate from `MetadataReading` on
/// purpose: a scan holds a reader and must never be able to write by accident.
public protocol MetadataWriting: Sendable {
    /// True when Koda can write this container at all. WAV and AIFF are false: their
    /// tags live in RIFF and FORM chunks that this app does not rewrite.
    func supportsWriting(_ url: URL) -> Bool

    /// The file's current values, for the dry run and for undo.
    func snapshot(of url: URL) throws -> TagSnapshot

    /// Apply `edit` to the file. Either the whole edit lands or the file is untouched.
    func write(_ edit: TagEdit, to url: URL) throws
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter TagEditModelTests`   Expected: 4 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(core): tag edit model and MetadataWriting contract"`

---

### Task 2: Refuse writes that cannot safely finish

**Files:**
- Create: `Sources/KodaMetadata/TagWriteGuard.swift`
- Test: `Tests/KodaTests/TagWriteGuardTests.swift`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `public enum TagWriteError` (cases `unsupportedFormat(String)`, `fileMissing(URL)`, `notWritable(URL)`, `volumeUnavailable(URL)`, `volumeReadOnly(URL)`, `notEnoughSpace(needed: Int64, available: Int64)`, `writeFailed(URL, String)`); `enum TagWriteGuard { static func check(_ url: URL) throws }`.

Background: the scanner already learned this the hard way and the same trap applies here. `NSCocoaErrorDomain` code 260 is raised **both** when a file has been deleted and when its volume has been ejected. Treating 260 as "the file is gone" is how an app destroys a library the moment someone unplugs a drive, so the volume is checked first and the two are reported as different errors. Also note `URL.resourceValues()` caches on the URL instance, so the guard always builds a fresh `URL` from the path before asking.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/TagWriteGuardTests.swift
import XCTest
@testable import KodaMetadata

final class TagWriteGuardTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testMissingFileIsReportedAsMissingNotAsAnEjectedVolume() {
        let url = directory.appendingPathComponent("gone.flac")
        XCTAssertThrowsError(try TagWriteGuard.check(url)) { error in
            guard case TagWriteError.fileMissing = error else {
                return XCTFail("expected .fileMissing, got \(error)")
            }
        }
    }

    func testReadOnlyFileIsRefused() throws {
        let url = directory.appendingPathComponent("locked.flac")
        try Data([0x00, 0x01]).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)

        XCTAssertThrowsError(try TagWriteGuard.check(url)) { error in
            guard case TagWriteError.notWritable = error else {
                return XCTFail("expected .notWritable, got \(error)")
            }
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        XCTAssertNoThrow(try TagWriteGuard.check(url))
    }

    func testErrorsCarryAustralianEnglishMessages() {
        let message = TagWriteError.volumeUnavailable(URL(fileURLWithPath: "/Volumes/Music/a.flac"))
            .errorDescription ?? ""
        XCTAssertTrue(message.contains("a.flac"))
        XCTAssertFalse(message.contains("!"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter TagWriteGuardTests`   Expected: FAIL with "cannot find 'TagWriteGuard' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaMetadata/TagWriteGuard.swift
import Foundation

public enum TagWriteError: Error, LocalizedError {
    case unsupportedFormat(String)
    case fileMissing(URL)
    case notWritable(URL)
    case volumeUnavailable(URL)
    case volumeReadOnly(URL)
    case notEnoughSpace(needed: Int64, available: Int64)
    case writeFailed(URL, String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "Koda cannot edit tags in \(ext.uppercased()) files."
        case .fileMissing(let url):
            return "\(url.lastPathComponent) is no longer where Koda left it."
        case .notWritable(let url):
            return "\(url.lastPathComponent) is read only, so its tags cannot be changed."
        case .volumeUnavailable(let url):
            return "The disc holding \(url.lastPathComponent) is not connected."
        case .volumeReadOnly(let url):
            return "The disc holding \(url.lastPathComponent) is read only."
        case let .notEnoughSpace(needed, available):
            return "There is not enough space to rewrite this file safely "
                 + "(\(needed / 1_048_576) MB needed, \(available / 1_048_576) MB free)."
        case let .writeFailed(url, reason):
            return "\(url.lastPathComponent) could not be written: \(reason)"
        }
    }
}

/// Everything that must be true before a single byte is written.
enum TagWriteGuard {

    /// Slack demanded on top of the file's own size. A tag rewrite copies the audio
    /// frames into a sibling temp file, so the peak requirement is one whole extra copy.
    private static let slackBytes: Int64 = 8 * 1024 * 1024

    static func check(_ url: URL) throws {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false

        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            // NSCocoaErrorDomain 260 is raised both for a deleted file and for an
            // ejected volume. Deciding which by the code alone is how a library gets
            // wiped when a drive is unplugged, so the volume is asked first.
            throw volumeIsMounted(url)
                ? TagWriteError.fileMissing(url)
                : TagWriteError.volumeUnavailable(url)
        }

        guard fileManager.isWritableFile(atPath: url.path) else {
            throw TagWriteError.notWritable(url)
        }

        // A fresh URL, because URL.resourceValues() caches on the instance and will
        // happily report the size a file had ten minutes ago.
        let fresh = URL(fileURLWithPath: url.path, isDirectory: false)
        let values = try? fresh.resourceValues(forKeys: [
            .volumeIsReadOnlyKey, .volumeAvailableCapacityForImportantUsageKey, .fileSizeKey
        ])

        if values?.volumeIsReadOnly == true { throw TagWriteError.volumeReadOnly(url) }

        let size = Int64(values?.fileSize ?? 0)
        if let available = values?.volumeAvailableCapacityForImportantUsage,
           available < size + slackBytes {
            throw TagWriteError.notEnoughSpace(needed: size + slackBytes, available: available)
        }
    }

    /// True when the path still sits under a mounted volume.
    static func volumeIsMounted(_ url: URL) -> Bool {
        guard let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil, options: []
        ) else { return true }
        let path = url.resolvingSymlinksInPath().path
        return volumes.contains { path.hasPrefix($0.resolvingSymlinksInPath().path) }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter TagWriteGuardTests`   Expected: 3 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(metadata): preflight guard for tag writes"`

---

### Task 3: Atomic file replacement

**Files:**
- Create: `Sources/KodaMetadata/AtomicFileReplace.swift`
- Test: `Tests/KodaTests/AtomicFileReplaceTests.swift`

**Interfaces:**
- Consumes: `TagWriteError` from Task 2.
- Produces: `enum AtomicFileReplace { static func replace(_ url: URL, writing body: (FileHandle) throws -> Void) throws }`.

Background: the temp file must be a **sibling** of the target. `FileManager.replaceItemAt` is only atomic within one volume, and a music library commonly lives on an external disc while `NSTemporaryDirectory()` does not. The leading dot on the temp name also keeps it out of sight; the scanner ignores it anyway because it only imports the extensions in `kodaAudioExtensions`.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/AtomicFileReplaceTests.swift
import XCTest
@testable import KodaMetadata

final class AtomicFileReplaceTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-atomic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testReplacesContentsAndKeepsPermissions() throws {
        let url = directory.appendingPathComponent("track.flac")
        try Data("old".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)

        try AtomicFileReplace.replace(url) { handle in
            try handle.write(contentsOf: Data("brand new bytes".utf8))
        }

        XCTAssertEqual(try Data(contentsOf: url), Data("brand new bytes".utf8))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.int16Value, 0o640, "the original file's permissions must survive")
    }

    func testAFailedWriteLeavesTheOriginalIntactAndNoLitter() throws {
        let url = directory.appendingPathComponent("track.flac")
        try Data("precious".utf8).write(to: url)

        struct Boom: Error {}
        XCTAssertThrowsError(try AtomicFileReplace.replace(url) { handle in
            try handle.write(contentsOf: Data("half".utf8))
            throw Boom()
        })

        XCTAssertEqual(try Data(contentsOf: url), Data("precious".utf8))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(leftovers, ["track.flac"], "the temp file must be cleaned up")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter AtomicFileReplaceTests`   Expected: FAIL with "cannot find 'AtomicFileReplace' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaMetadata/AtomicFileReplace.swift
import Foundation

/// Write-somewhere-else-then-swap. Nothing in Koda ever writes over a user's audio
/// file in place: a crash or a full disc halfway through would leave an unplayable
/// file with no way back.
enum AtomicFileReplace {

    static func replace(_ url: URL, writing body: (FileHandle) throws -> Void) throws {
        let fileManager = FileManager.default
        // Sibling, not NSTemporaryDirectory(): replaceItemAt is only atomic within one
        // volume, and music libraries usually live on a different disc from /tmp.
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".koda-tagwrite-\(UUID().uuidString)")

        guard fileManager.createFile(atPath: temp.path, contents: nil) else {
            throw TagWriteError.writeFailed(url, "could not create a temporary file beside it")
        }

        do {
            // The swap keeps the original inode's metadata where it can, but the mode
            // bits are copied explicitly rather than hoped for.
            if let mode = try? fileManager.attributesOfItem(atPath: url.path)[.posixPermissions] {
                try? fileManager.setAttributes([.posixPermissions: mode], ofItemAtPath: temp.path)
            }

            let handle = try FileHandle(forWritingTo: temp)
            do {
                try body(handle)
                try handle.synchronize()
                try handle.close()
            } catch {
                try? handle.close()
                throw error
            }

            _ = try fileManager.replaceItemAt(url, withItemAt: temp,
                                              backupItemName: nil, options: [])
        } catch {
            try? fileManager.removeItem(at: temp)
            throw error
        }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter AtomicFileReplaceTests`   Expected: 2 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(metadata): atomic temp-and-swap file replacement"`

---

### Task 4: Byte-exact Vorbis comment list

**Files:**
- Create: `Sources/KodaMetadata/FLACCommentBlock.swift`
- Test: `Tests/KodaTests/FLACCommentBlockTests.swift`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `struct FLACCommentBlock { var vendor: Data; var entries: [Data]; static func parse(_ body: Data) throws -> FLACCommentBlock; func serialised() -> Data; static func key(of entry: Data) -> String?; func value(forKey: String) -> String?; mutating func setValue(_ value: String?, forKey key: String) }` and `enum FLACWriteError`.

Background, and the reason this type exists at all: `FLACMetadata.parseVorbisComment` (in `Sources/KodaMetadata/FLACMetadata.swift`, line 174) **drops** `METADATA_BLOCK_PICTURE` entries out of `tags` and turns them into `pictures`. A writer that rebuilt the comment block from `FLACMetadata.tags` would therefore delete the user's cover art on the first tag edit. So the writer parses the block again, on its own terms, and keeps every entry as **raw bytes** it never decodes. Two more traps: Vorbis comment lengths are **little-endian**, unlike every other length in FLAC, which is big-endian; and a key may legally repeat.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/FLACCommentBlockTests.swift
import XCTest
@testable import KodaMetadata

final class FLACCommentBlockTests: XCTestCase {

    /// A comment block body: vendor, then a count, then length-prefixed "KEY=value"
    /// entries. Every length is little-endian, which is the opposite of the rest of FLAC.
    private func body(vendor: String, entries: [String]) -> Data {
        func le32(_ n: Int) -> Data {
            Data([UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF),
                  UInt8((n >> 16) & 0xFF), UInt8((n >> 24) & 0xFF)])
        }
        var out = Data()
        let vendorBytes = Data(vendor.utf8)
        out.append(le32(vendorBytes.count)); out.append(vendorBytes)
        out.append(le32(entries.count))
        for entry in entries {
            let bytes = Data(entry.utf8)
            out.append(le32(bytes.count)); out.append(bytes)
        }
        return out
    }

    func testRoundTripIsByteIdentical() throws {
        let raw = body(vendor: "reference libFLAC 1.4.3",
                       entries: ["TITLE=Jóga", "ARTIST=Björk", "REPLAYGAIN_TRACK_GAIN=-6.42 dB"])
        let block = try FLACCommentBlock.parse(raw)
        XCTAssertEqual(block.entries.count, 3)
        XCTAssertEqual(block.serialised(), raw)
    }

    func testEditingATagPreservesEverythingElseIncludingBase64Artwork() throws {
        let picture = "METADATA_BLOCK_PICTURE=AAAAAwAAAAppbWFnZS9qcGVn"
        let raw = body(vendor: "koda", entries: ["TITLE=Old", picture, "CUSTOM_TOOL=xyz"])
        var block = try FLACCommentBlock.parse(raw)

        block.setValue("New", forKey: "TITLE")

        XCTAssertEqual(block.value(forKey: "TITLE"), "New")
        XCTAssertEqual(block.value(forKey: "CUSTOM_TOOL"), "xyz")
        XCTAssertTrue(block.entries.contains(Data(picture.utf8)),
                      "embedded artwork must survive a tag edit byte for byte")
        XCTAssertEqual(block.vendor, Data("koda".utf8))
    }

    func testSetValueReplacesEveryCopyOfARepeatedKeyAndNilRemovesIt() throws {
        let raw = body(vendor: "koda", entries: ["GENRE=Rock", "GENRE=Pop", "TITLE=T"])
        var block = try FLACCommentBlock.parse(raw)

        block.setValue("Electronic", forKey: "genre")
        XCTAssertEqual(block.entries.filter { FLACCommentBlock.key(of: $0) == "GENRE" }.count, 1)
        XCTAssertEqual(block.value(forKey: "GENRE"), "Electronic")

        block.setValue(nil, forKey: "GENRE")
        XCTAssertNil(block.value(forKey: "GENRE"))
        XCTAssertEqual(block.value(forKey: "TITLE"), "T")
    }

    func testTruncatedBlockThrowsRatherThanReadingPastTheEnd() {
        var raw = body(vendor: "koda", entries: ["TITLE=Something long"])
        raw = raw.prefix(raw.count - 6)
        XCTAssertThrowsError(try FLACCommentBlock.parse(raw))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter FLACCommentBlockTests`   Expected: FAIL with "cannot find 'FLACCommentBlock' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaMetadata/FLACCommentBlock.swift
import Foundation

public enum FLACWriteError: Error, LocalizedError {
    case notFLAC(URL)
    case malformedComments(URL)
    case commentsTooLarge

    public var errorDescription: String? {
        switch self {
        case .notFLAC(let url):
            return "\(url.lastPathComponent) is not a FLAC stream Koda can rewrite."
        case .malformedComments(let url):
            return "The tags in \(url.lastPathComponent) are malformed, so Koda left the file alone."
        case .commentsTooLarge:
            return "Those tags are too large for a FLAC comment block."
        }
    }
}

/// A FLAC VORBIS_COMMENT block held as raw bytes.
///
/// Entries are kept as the exact "KEY=value" byte sequences the file carried and are
/// never decoded on the way through. That is not fussiness: `FLACMetadata` lifts
/// METADATA_BLOCK_PICTURE entries out into `pictures`, so rebuilding a block from its
/// parsed tags would delete the cover art, and a tagger's unknown key would be lost
/// with it.
struct FLACCommentBlock {
    var vendor: Data
    var entries: [Data]

    static func parse(_ body: Data) throws -> FLACCommentBlock {
        let bytes = [UInt8](body)
        var index = 0

        // Little-endian, unlike every other length in FLAC. Reading these big-endian
        // gives a vendor string several gigabytes long, which is at least loud.
        func le32() throws -> Int {
            guard index + 4 <= bytes.count else { throw ParseFailure.truncated }
            let value = Int(bytes[index]) | (Int(bytes[index + 1]) << 8)
                      | (Int(bytes[index + 2]) << 16) | (Int(bytes[index + 3]) << 24)
            index += 4
            guard value >= 0 else { throw ParseFailure.truncated }
            return value
        }
        func take(_ count: Int) throws -> Data {
            guard count >= 0, index + count <= bytes.count else { throw ParseFailure.truncated }
            defer { index += count }
            return Data(bytes[index..<(index + count)])
        }

        let vendor = try take(try le32())
        let count = try le32()
        guard count >= 0, count <= bytes.count else { throw ParseFailure.truncated }
        var entries: [Data] = []
        entries.reserveCapacity(count)
        for _ in 0..<count {
            entries.append(try take(try le32()))
        }
        return FLACCommentBlock(vendor: vendor, entries: entries)
    }

    enum ParseFailure: Error { case truncated }

    func serialised() -> Data {
        func le32(_ n: Int) -> Data {
            Data([UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF),
                  UInt8((n >> 16) & 0xFF), UInt8((n >> 24) & 0xFF)])
        }
        var out = Data()
        out.reserveCapacity(entries.reduce(vendor.count + 8) { $0 + $1.count + 4 })
        out.append(le32(vendor.count))
        out.append(vendor)
        out.append(le32(entries.count))
        for entry in entries {
            out.append(le32(entry.count))
            out.append(entry)
        }
        return out
    }

    /// The upper-cased key of an entry, or nil when it carries no "=" and is therefore
    /// not a comment at all. Only the key is decoded; the value stays bytes.
    static func key(of entry: Data) -> String? {
        guard let separator = entry.firstIndex(of: UInt8(ascii: "=")) else { return nil }
        return String(decoding: entry[entry.startIndex..<separator], as: UTF8.self).uppercased()
    }

    func value(forKey key: String) -> String? {
        let wanted = key.uppercased()
        for entry in entries where Self.key(of: entry) == wanted {
            guard let separator = entry.firstIndex(of: UInt8(ascii: "=")) else { continue }
            return String(decoding: entry[entry.index(after: separator)...], as: UTF8.self)
        }
        return nil
    }

    /// Replaces every copy of `key` with one entry, or removes them all when `value` is
    /// nil or empty. A key may legally repeat, so removing "every copy" is the point.
    mutating func setValue(_ value: String?, forKey key: String) {
        let wanted = key.uppercased()
        entries.removeAll { Self.key(of: $0) == wanted }
        if let value, !value.isEmpty {
            entries.append(Data("\(wanted)=\(value)".utf8))
        }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter FLACCommentBlockTests`   Expected: 4 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(metadata): byte-exact Vorbis comment block codec"`

---

### Task 5: Rewrite a FLAC metadata section

**Files:**
- Create: `Sources/KodaMetadata/FLACTagWriter.swift`
- Create: `Tests/KodaTests/Fixtures/AudioFixtures.swift`
- Test: `Tests/KodaTests/FLACTagWriterTests.swift`

**Interfaces:**
- Consumes: `TagEdit`, `TagFieldEdit` (Task 1); `AtomicFileReplace.replace(_:writing:)` (Task 3); `FLACCommentBlock`, `FLACWriteError` (Task 4).
- Produces: `enum FLACTagWriter { static func write(_ edit: TagEdit, to url: URL) throws }`; and for tests, `enum FLACFixture { static func bytes(entries: [String], audio: Data) -> Data }`.

Background the implementer needs, because none of it is guessable:

- **No system API writes FLAC tags.** AVFoundation cannot even *read* a FLAC PICTURE block. Every byte below is hand-rolled.
- A FLAC file is: an optional ID3v2 tag some taggers wrongly prepend, the four bytes `fLaC`, then a chain of metadata blocks, then audio frames to the end of the file. Each block header is four bytes: the top bit of byte 0 is the last-block flag, the low seven bits are the type, and bytes 1-3 are a **24-bit big-endian** body length.
- Types that matter: 0 STREAMINFO (must be first, copied verbatim), 1 PADDING, 4 VORBIS_COMMENT, 6 PICTURE. Everything else (SEEKTABLE, APPLICATION, CUESHEET) is copied through untouched.
- The writer never decodes audio. It copies the frames byte for byte from the old file's audio offset, so a bug in this file cannot change how anything sounds — it can only break the header.
- Padding is rebuilt, not preserved: the old PADDING block is dropped and a fresh 4096-byte one is written last, carrying the last-block flag. Exactly one block may have that flag set, and getting that wrong makes the file unreadable.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/Fixtures/AudioFixtures.swift
import Foundation

/// Synthetic files for the tag writers. They are structurally real — the headers are
/// exactly what a decoder parses — but the audio payload is filler, because no writer
/// in Koda ever decodes audio; it copies those bytes through untouched.
enum FLACFixture {

    /// 34 bytes of STREAMINFO describing 44.1 kHz, 2 channels, 16 bit, one second.
    static func streamInfo() -> Data {
        var out = Data([0x10, 0x00, 0x10, 0x00])          // min and max block size 4096
        out.append(contentsOf: [0, 0, 0])                  // min frame size unknown
        out.append(contentsOf: [0, 0, 0])                  // max frame size unknown
        // 20 bits sample rate | 3 bits channels-1 | 5 bits bits-1 | 36 bits total samples
        var packed: UInt64 = 0
        packed |= UInt64(44_100) << 44
        packed |= UInt64(2 - 1) << 41
        packed |= UInt64(16 - 1) << 36
        packed |= UInt64(44_100)
        for shift in stride(from: 56, through: 0, by: -8) {
            out.append(UInt8((packed >> UInt64(shift)) & 0xFF))
        }
        out.append(Data(count: 16))                        // MD5 of the unencoded audio
        return out
    }

    static func commentBody(entries: [String], vendor: String = "reference libFLAC 1.4.3") -> Data {
        func le32(_ n: Int) -> Data {
            Data([UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF),
                  UInt8((n >> 16) & 0xFF), UInt8((n >> 24) & 0xFF)])
        }
        var out = Data()
        let vendorBytes = Data(vendor.utf8)
        out.append(le32(vendorBytes.count)); out.append(vendorBytes)
        out.append(le32(entries.count))
        for entry in entries {
            let bytes = Data(entry.utf8)
            out.append(le32(bytes.count)); out.append(bytes)
        }
        return out
    }

    static func blockHeader(type: UInt8, length: Int, last: Bool) -> Data {
        Data([(last ? 0x80 : 0x00) | (type & 0x7F),
              UInt8((length >> 16) & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)])
    }

    /// marker, STREAMINFO, VORBIS_COMMENT, a SEEKTABLE Koda does not understand,
    /// PADDING, then filler "audio".
    static func bytes(entries: [String], audio: Data) -> Data {
        let info = streamInfo()
        let comments = commentBody(entries: entries)
        let seekTable = Data(repeating: 0xAB, count: 18)

        var out = Data("fLaC".utf8)
        out.append(blockHeader(type: 0, length: info.count, last: false)); out.append(info)
        out.append(blockHeader(type: 4, length: comments.count, last: false)); out.append(comments)
        out.append(blockHeader(type: 3, length: seekTable.count, last: false)); out.append(seekTable)
        out.append(blockHeader(type: 1, length: 16, last: true)); out.append(Data(count: 16))
        out.append(audio)
        return out
    }
}
```

```swift
// Tests/KodaTests/FLACTagWriterTests.swift
import XCTest
@testable import KodaCore
@testable import KodaMetadata

final class FLACTagWriterTests: XCTestCase {

    private var directory: URL!
    private let audio = Data((0..<4096).map { UInt8($0 % 251) })

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-flacwrite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeFile(entries: [String]) throws -> URL {
        let url = directory.appendingPathComponent("track.flac")
        try FLACFixture.bytes(entries: entries, audio: audio).write(to: url)
        return url
    }

    func testWritesTagsAndLeavesAudioFramesByteIdentical() throws {
        let url = try makeFile(entries: ["TITLE=Old title", "ARTIST=Old artist"])

        var edit = TagEdit()
        edit.title = .set("Jóga")
        edit.albumArtist = .set("Björk")
        edit.year = .set(1997)
        edit.trackNumber = .set(3)
        try FLACTagWriter.write(edit, to: url)

        let parsed = try FLACMetadata.read(url: url, loadPictureData: false)
        XCTAssertEqual(parsed.first("TITLE"), "Jóga")
        XCTAssertEqual(parsed.first("ARTIST"), "Old artist", "an untouched tag must survive")
        XCTAssertEqual(parsed.first("ALBUMARTIST"), "Björk")
        XCTAssertEqual(parsed.first("DATE"), "1997")
        XCTAssertEqual(parsed.first("TRACKNUMBER"), "3")

        let written = try Data(contentsOf: url)
        XCTAssertEqual(written.suffix(audio.count), audio,
                       "the audio frames must come through untouched")
        XCTAssertEqual(parsed.streamInfo?.sampleRate, 44_100)
        XCTAssertEqual(parsed.streamInfo?.totalSamples, 44_100)
    }

    func testUnknownBlocksAndBase64ArtworkSurvive() throws {
        let picture = "METADATA_BLOCK_PICTURE=AAAAAwAAAAppbWFnZS9qcGVn"
        let url = try makeFile(entries: ["TITLE=Old title", picture, "CUSTOM_TOOL=xyz"])

        var edit = TagEdit()
        edit.title = .set("New title")
        try FLACTagWriter.write(edit, to: url)

        let written = try Data(contentsOf: url)
        XCTAssertTrue(written.range(of: Data(picture.utf8)) != nil,
                      "a base64 picture comment must survive a tag edit")
        XCTAssertTrue(written.range(of: Data(repeating: 0xAB, count: 18)) != nil,
                      "the SEEKTABLE block Koda does not understand must survive")

        let parsed = try FLACMetadata.read(url: url, loadPictureData: false)
        XCTAssertEqual(parsed.first("CUSTOM_TOOL"), "xyz")
        XCTAssertEqual(parsed.first("TITLE"), "New title")
    }

    func testExactlyOneBlockCarriesTheLastFlagAndItIsPadding() throws {
        let url = try makeFile(entries: ["TITLE=Old"])
        var edit = TagEdit()
        edit.album = .set("Homogenic")
        try FLACTagWriter.write(edit, to: url)

        let data = try Data(contentsOf: url)
        var offset = 4
        var lastFlags = 0
        var lastType: UInt8 = 0xFF
        while offset + 4 <= data.count {
            let flags = data[offset]
            let length = (Int(data[offset + 1]) << 16) | (Int(data[offset + 2]) << 8)
                       | Int(data[offset + 3])
            if flags & 0x80 != 0 { lastFlags += 1; lastType = flags & 0x7F }
            offset += 4 + length
            if flags & 0x80 != 0 { break }
        }
        XCTAssertEqual(lastFlags, 1)
        XCTAssertEqual(lastType, 1, "the last block must be the padding block")
    }

    func testClearingAYearRemovesBothSpellings() throws {
        let url = try makeFile(entries: ["TITLE=T", "DATE=1997", "YEAR=1997"])
        var edit = TagEdit()
        edit.year = .clear
        try FLACTagWriter.write(edit, to: url)

        let parsed = try FLACMetadata.read(url: url, loadPictureData: false)
        XCTAssertNil(parsed.first("DATE"))
        XCTAssertNil(parsed.first("YEAR"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter FLACTagWriterTests`   Expected: FAIL with "cannot find 'FLACTagWriter' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaMetadata/FLACTagWriter.swift
import Foundation
import KodaCore

/// Rewrites the metadata blocks at the head of a FLAC file and copies the audio frames
/// through untouched.
///
/// Hand-rolled because there is no alternative: no system API writes FLAC tags, and
/// AVFoundation cannot even read a FLAC PICTURE block. The one saving grace is that
/// nothing here touches audio, so the worst a bug can do is break a header.
enum FLACTagWriter {

    /// Fresh padding on every write. Cheap, and it keeps the block chain predictable.
    private static let paddingBytes = 4096

    private struct Layout {
        var prefix: Range<Int>          // an ID3v2 tag some taggers wrongly put in front
        var streamInfo: Range<Int>
        var keep: [(type: UInt8, body: Range<Int>)]
        var comments: Range<Int>?
        var audio: Range<Int>
    }

    static func write(_ edit: TagEdit, to url: URL) throws {
        guard !edit.isEmpty else { return }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let layout = try readLayout(data, url: url)

        var block: FLACCommentBlock
        if let range = layout.comments {
            do { block = try FLACCommentBlock.parse(data[range]) }
            catch { throw FLACWriteError.malformedComments(url) }
        } else {
            block = FLACCommentBlock(vendor: Data("Koda".utf8), entries: [])
        }
        apply(edit, to: &block)

        let comments = block.serialised()
        // The block length field is 24 bits. A comment section past that cannot be
        // expressed at all, so refuse rather than truncate.
        guard comments.count <= 0xFF_FFFF else { throw FLACWriteError.commentsTooLarge }

        try AtomicFileReplace.replace(url) { handle in
            if !layout.prefix.isEmpty { try handle.write(contentsOf: data[layout.prefix]) }
            try handle.write(contentsOf: Data("fLaC".utf8))

            try handle.write(contentsOf: header(type: 0, length: layout.streamInfo.count, last: false))
            try handle.write(contentsOf: data[layout.streamInfo])

            for kept in layout.keep {
                try handle.write(contentsOf: header(type: kept.type, length: kept.body.count, last: false))
                try handle.write(contentsOf: data[kept.body])
            }

            try handle.write(contentsOf: header(type: 4, length: comments.count, last: false))
            try handle.write(contentsOf: comments)

            // Padding goes last and is the only block with the last-block flag. Two
            // blocks claiming to be last, or none, makes the file unreadable.
            try handle.write(contentsOf: header(type: 1, length: paddingBytes, last: true))
            try handle.write(contentsOf: Data(count: paddingBytes))

            var position = layout.audio.lowerBound
            while position < layout.audio.upperBound {
                let end = min(position + 4 * 1024 * 1024, layout.audio.upperBound)
                try handle.write(contentsOf: data[position..<end])
                position = end
            }
        }
    }

    private static func header(type: UInt8, length: Int, last: Bool) -> Data {
        Data([(last ? 0x80 : 0x00) | (type & 0x7F),
              UInt8((length >> 16) & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)])
    }

    private static func readLayout(_ data: Data, url: URL) throws -> Layout {
        func byte(_ index: Int) throws -> UInt8 {
            guard index >= 0, index < data.count else { throw FLACWriteError.notFLAC(url) }
            return data[index]
        }

        var offset = 0
        if data.count > 10, try byte(0) == 0x49, try byte(1) == 0x44, try byte(2) == 0x33 {
            // Synchsafe size: seven bits per byte. This tag is not part of the FLAC
            // stream and is copied through exactly as found.
            let size = (Int(try byte(6)) << 21) | (Int(try byte(7)) << 14)
                     | (Int(try byte(8)) << 7) | Int(try byte(9))
            offset = 10 + size
            if try byte(5) & 0x10 != 0 { offset += 10 }
        }
        let prefix = 0..<offset

        guard offset + 4 <= data.count, data[offset..<(offset + 4)] == Data("fLaC".utf8) else {
            throw FLACWriteError.notFLAC(url)
        }
        offset += 4

        var streamInfo: Range<Int>?
        var keep: [(type: UInt8, body: Range<Int>)] = []
        var comments: Range<Int>?

        while true {
            let flags = try byte(offset)
            let length = (Int(try byte(offset + 1)) << 16) | (Int(try byte(offset + 2)) << 8)
                       | Int(try byte(offset + 3))
            let body = (offset + 4)..<(offset + 4 + length)
            guard body.upperBound <= data.count else { throw FLACWriteError.notFLAC(url) }

            switch flags & 0x7F {
            case 0: streamInfo = body
            case 1: break                      // padding is rebuilt, never copied
            case 4: comments = body
            default: keep.append((flags & 0x7F, body))
            }

            offset = body.upperBound
            if flags & 0x80 != 0 { break }
        }

        guard let streamInfo else { throw FLACWriteError.notFLAC(url) }
        return Layout(prefix: prefix, streamInfo: streamInfo, keep: keep,
                      comments: comments, audio: offset..<data.count)
    }

    private static func apply(_ edit: TagEdit, to block: inout FLACCommentBlock) {
        func put(_ key: String, _ field: TagFieldEdit<String>?) {
            guard let field else { return }
            switch field {
            case .set(let value): block.setValue(value, forKey: key)
            case .clear: block.setValue(nil, forKey: key)
            }
        }
        put("TITLE", edit.title)
        put("ARTIST", edit.artist)
        put("ALBUMARTIST", edit.albumArtist)
        put("ALBUM", edit.album)
        put("GENRE", edit.genre)

        if let year = edit.year {
            switch year {
            case .set(let value): block.setValue(String(value), forKey: "DATE")
            case .clear: block.setValue(nil, forKey: "DATE")
            }
            // MetadataReader reads DATE, then YEAR, then ORIGINALDATE. Leaving a stale
            // YEAR behind lets the file disagree with itself after an edit.
            block.setValue(nil, forKey: "YEAR")
        }
        if let number = edit.trackNumber {
            switch number {
            case .set(let value): block.setValue(String(value), forKey: "TRACKNUMBER")
            case .clear: block.setValue(nil, forKey: "TRACKNUMBER")
            }
        }
        // Same reasoning: the reader falls back to the spaced spelling, so clearing
        // ALBUMARTIST alone would let the old value win on the next scan.
        if edit.albumArtist != nil { block.setValue(nil, forKey: "ALBUM ARTIST") }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter FLACTagWriterTests`   Expected: 4 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(metadata): FLAC Vorbis comment writer with verbatim audio copy"`

---

### Task 6: Rewrite an ID3v2 tag on an MP3

**Files:**
- Create: `Sources/KodaMetadata/ID3v2Writer.swift`
- Modify: `Tests/KodaTests/Fixtures/AudioFixtures.swift` (add `enum MP3Fixture`)
- Test: `Tests/KodaTests/ID3v2WriterTests.swift`

**Interfaces:**
- Consumes: `TagEdit`, `TagFieldEdit` (Task 1); `AtomicFileReplace.replace(_:writing:)` (Task 3).
- Produces: `enum ID3v2Writer { struct Frame { var id: String; var flags: (UInt8, UInt8); var body: Data }; static func write(_ edit: TagEdit, to url: URL) throws; static func parse(_ data: Data) throws -> (major: UInt8, frames: [Frame], audioOffset: Int) }`; `enum ID3WriteError`.

Background, and the trap that eats implementations:

- An ID3v2 tag sits at byte 0: `"ID3"`, major version, revision, one flags byte, then a **synchsafe** 32-bit size (seven bits per byte) which counts everything after those ten header bytes. The audio begins at `10 + size` (plus another 10 when the footer flag `0x10` is set).
- Each frame is a four-character id, a 32-bit size, two flag bytes, then the body. **In v2.3 that size is a plain big-endian 32-bit integer; in v2.4 it is synchsafe.** Read a v2.4 size as plain big-endian and the offset lands past the frame, so every frame after the first is silently lost. This one mistake is the reason files "lose their tags" in half-finished taggers.
- v2.3 has no UTF-8 text encoding. Its only universally-read Unicode spelling is encoding byte `0x01`, UTF-16 with a byte-order mark. v2.4 gets encoding byte `0x03`, UTF-8.
- Unsynchronisation (`0x80` in the header flags) rewrites the frame bytes themselves; an extended header (`0x40`) changes the offsets. Both are refused rather than half-handled: a refused edit annoys someone, a mishandled one corrupts their file.
- An ID3v1 tag in the last 128 bytes needs no special handling, because everything from the old audio offset to the end of the file is copied verbatim.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/Fixtures/AudioFixtures.swift — append

/// A structurally real MP3: ID3v2.3 tag, filler MPEG frames, ID3v1 trailer.
enum MP3Fixture {

    static func textFrameBodyUTF16(_ text: String) -> Data {
        var body = Data([0x01, 0xFF, 0xFE])
        for unit in Array(text.utf16) {
            body.append(UInt8(unit & 0xFF))
            body.append(UInt8(unit >> 8))
        }
        body.append(contentsOf: [0x00, 0x00])
        return body
    }

    static func synchsafe(_ value: Int) -> Data {
        Data([UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F),
              UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F)])
    }

    /// `frames` are (id, body) pairs written with v2.3 plain big-endian sizes.
    static func bytes(frames: [(String, Data)], padding: Int = 64,
                      audio: Data, id3v1: Bool = true) -> Data {
        var body = Data()
        for (id, frameBody) in frames {
            body.append(contentsOf: Array(id.utf8).prefix(4))
            let size = frameBody.count
            body.append(contentsOf: [UInt8((size >> 24) & 0xFF), UInt8((size >> 16) & 0xFF),
                                     UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF)])
            body.append(contentsOf: [0x00, 0x00])
            body.append(frameBody)
        }
        body.append(Data(count: padding))

        var out = Data([0x49, 0x44, 0x33, 0x03, 0x00, 0x00])
        out.append(synchsafe(body.count))
        out.append(body)
        out.append(audio)
        if id3v1 {
            var tag = Data("TAG".utf8)
            tag.append(Data(count: 125))
            out.append(tag)
        }
        return out
    }
}
```

```swift
// Tests/KodaTests/ID3v2WriterTests.swift
import XCTest
@testable import KodaCore
@testable import KodaMetadata

final class ID3v2WriterTests: XCTestCase {

    private var directory: URL!
    private let audio = Data((0..<2048).map { _ in UInt8(0xFB) })

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-id3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeFile() throws -> URL {
        let url = directory.appendingPathComponent("track.mp3")
        let frames: [(String, Data)] = [
            ("TIT2", MP3Fixture.textFrameBodyUTF16("Old title")),
            ("PRIV", Data([0x01, 0x02, 0x03, 0x04, 0x05])),
            ("TPE1", MP3Fixture.textFrameBodyUTF16("Old artist"))
        ]
        try MP3Fixture.bytes(frames: frames, audio: audio).write(to: url)
        return url
    }

    func testReplacesTextFramesAndKeepsUnknownFramesByteIdentical() throws {
        let url = try makeFile()
        var edit = TagEdit()
        edit.title = .set("Jóga")
        edit.album = .set("Homogenic")
        try ID3v2Writer.write(edit, to: url)

        let (major, frames, _) = try ID3v2Writer.parse(try Data(contentsOf: url))
        XCTAssertEqual(major, 3, "the file's existing version must be preserved")

        let ids = frames.map(\.id)
        XCTAssertEqual(ids.filter { $0 == "TIT2" }.count, 1)
        XCTAssertTrue(ids.contains("TALB"))
        XCTAssertTrue(ids.contains("TPE1"), "an untouched frame must survive")

        let priv = try XCTUnwrap(frames.first { $0.id == "PRIV" })
        XCTAssertEqual(priv.body, Data([0x01, 0x02, 0x03, 0x04, 0x05]),
                       "a frame Koda does not understand must be copied byte for byte")
    }

    func testAudioAndID3v1TrailerAreUntouched() throws {
        let url = try makeFile()
        var edit = TagEdit()
        edit.artist = .set("Björk")
        try ID3v2Writer.write(edit, to: url)

        let written = try Data(contentsOf: url)
        let (_, _, audioOffset) = try ID3v2Writer.parse(written)
        let tail = written.suffix(from: audioOffset)
        XCTAssertEqual(tail.count, audio.count + 128)
        XCTAssertEqual(Data(tail.prefix(audio.count)), audio)
        XCTAssertEqual(Data(tail.suffix(128).prefix(3)), Data("TAG".utf8))
    }

    func testV23SizesAreBigEndianAndV24SizesAreSynchsafe() throws {
        // A body of 0x80 bytes is the cheapest case that tells the two apart: synchsafe
        // spells it 0x00 0x00 0x01 0x00, plain big-endian spells it 0x00 0x00 0x00 0x80.
        let long = Data(count: 0x80)
        let url = directory.appendingPathComponent("sizes.mp3")
        try MP3Fixture.bytes(frames: [("PRIV", long)], audio: audio).write(to: url)

        var edit = TagEdit()
        edit.title = .set("T")
        try ID3v2Writer.write(edit, to: url)

        let data = try Data(contentsOf: url)
        let (_, frames, _) = try ID3v2Writer.parse(data)
        XCTAssertEqual(frames.first { $0.id == "PRIV" }?.body.count, 0x80)
    }

    func testFileWithNoTagGetsAFreshV24Tag() throws {
        let url = directory.appendingPathComponent("bare.mp3")
        try audio.write(to: url)

        var edit = TagEdit()
        edit.title = .set("Fresh")
        edit.year = .set(2019)
        try ID3v2Writer.write(edit, to: url)

        let (major, frames, audioOffset) = try ID3v2Writer.parse(try Data(contentsOf: url))
        XCTAssertEqual(major, 4)
        XCTAssertTrue(frames.contains { $0.id == "TDRC" })
        XCTAssertEqual(Data(try Data(contentsOf: url).suffix(from: audioOffset)), audio)
    }

    func testUnsynchronisedTagIsRefusedRatherThanCorrupted() throws {
        let url = directory.appendingPathComponent("unsync.mp3")
        var data = MP3Fixture.bytes(frames: [("TIT2", MP3Fixture.textFrameBodyUTF16("T"))],
                                    audio: audio)
        data[5] = 0x80                                   // unsynchronisation flag
        try data.write(to: url)

        var edit = TagEdit()
        edit.title = .set("New")
        XCTAssertThrowsError(try ID3v2Writer.write(edit, to: url))
        XCTAssertEqual(try Data(contentsOf: url), data, "a refused edit must not touch the file")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter ID3v2WriterTests`   Expected: FAIL with "cannot find 'ID3v2Writer' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaMetadata/ID3v2Writer.swift
import Foundation
import KodaCore

public enum ID3WriteError: Error, LocalizedError {
    case unsupportedTagFeature(String)
    case malformedTag

    public var errorDescription: String? {
        switch self {
        case .unsupportedTagFeature(let what):
            return "This file's tag uses \(what), which Koda does not rewrite."
        case .malformedTag:
            return "This file's tag is malformed, so Koda left it alone."
        }
    }
}

/// Rewrites an MP3's ID3v2 tag, preserving every frame it was not asked to change.
///
/// There is no system API for this either. AVFoundation reads ID3 and writes nothing.
enum ID3v2Writer {

    struct Frame {
        var id: String
        var flags: (UInt8, UInt8)
        var body: Data
    }

    /// Padding after the frames, so a later edit with slightly longer text does not
    /// have to grow the tag. The file is rewritten atomically either way.
    private static let paddingBytes = 2048

    static func write(_ edit: TagEdit, to url: URL) throws {
        guard !edit.isEmpty else { return }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let (major, existing, audioOffset) = try parse(data)

        let changes = fieldFrames(edit, major: major)
        let replaced = Set(changes.map(\.id))
        var frames = existing.filter { !replaced.contains($0.id) }
        for change in changes {
            guard let text = change.text else { continue }
            frames.append(Frame(id: change.id, flags: (0, 0),
                                body: textBody(text, major: major)))
        }

        let tag = serialise(frames: frames, major: major)
        try AtomicFileReplace.replace(url) { handle in
            try handle.write(contentsOf: tag)
            var position = audioOffset
            while position < data.count {
                let end = min(position + 4 * 1024 * 1024, data.count)
                try handle.write(contentsOf: data[position..<end])
                position = end
            }
        }
    }

    /// A file with no tag reports version 4 and offset 0, so one is written fresh.
    static func parse(_ data: Data) throws -> (major: UInt8, frames: [Frame], audioOffset: Int) {
        guard data.count >= 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 else {
            return (4, [], 0)
        }
        let major = data[3]
        guard major == 3 || major == 4 else {
            throw ID3WriteError.unsupportedTagFeature("ID3v2.\(major)")
        }

        let flags = data[5]
        // Unsynchronisation rewrites the frame bytes; an extended header moves every
        // offset. Both are refused: a refused edit is an inconvenience, a mishandled
        // one is a corrupted file.
        if flags & 0x80 != 0 { throw ID3WriteError.unsupportedTagFeature("unsynchronisation") }
        if flags & 0x40 != 0 { throw ID3WriteError.unsupportedTagFeature("an extended header") }

        let size = synchsafe(data[6], data[7], data[8], data[9])
        var audioOffset = 10 + size
        if flags & 0x10 != 0 { audioOffset += 10 }        // footer
        let end = min(10 + size, data.count)

        var frames: [Frame] = []
        var index = 10
        while index + 10 <= end {
            if data[index] == 0 { break }                  // padding starts here
            let id = String(decoding: data[index..<(index + 4)], as: UTF8.self)
            // THE trap: v2.3 frame sizes are plain big-endian, v2.4 sizes are synchsafe.
            // Using the wrong one lands past the frame and loses every frame after it.
            let frameSize = major == 4
                ? synchsafe(data[index + 4], data[index + 5], data[index + 6], data[index + 7])
                : (Int(data[index + 4]) << 24) | (Int(data[index + 5]) << 16)
                    | (Int(data[index + 6]) << 8) | Int(data[index + 7])
            guard frameSize >= 0, index + 10 + frameSize <= end else {
                throw ID3WriteError.malformedTag
            }
            frames.append(Frame(id: id,
                                flags: (data[index + 8], data[index + 9]),
                                body: Data(data[(index + 10)..<(index + 10 + frameSize)])))
            index += 10 + frameSize
        }
        return (major, frames, audioOffset)
    }

    // MARK: - Building

    private static func fieldFrames(_ edit: TagEdit, major: UInt8) -> [(id: String, text: String?)] {
        var out: [(id: String, text: String?)] = []
        func add(_ id: String, _ field: TagFieldEdit<String>?) {
            guard let field else { return }
            switch field {
            case .set(let value): out.append((id, value))
            case .clear: out.append((id, nil))
            }
        }
        add("TIT2", edit.title)
        add("TPE1", edit.artist)
        add("TPE2", edit.albumArtist)
        add("TALB", edit.album)
        add("TCON", edit.genre)

        if let number = edit.trackNumber {
            switch number {
            case .set(let value): out.append(("TRCK", String(value)))
            case .clear: out.append(("TRCK", nil))
            }
        }
        if let year = edit.year {
            let primary = major == 4 ? "TDRC" : "TYER"
            switch year {
            case .set(let value): out.append((primary, String(value)))
            case .clear: out.append((primary, nil))
            }
            // The other spelling of the year has to go, or the reader can pick the old
            // value back up on the next scan.
            out.append((major == 4 ? "TYER" : "TDRC", nil))
            out.append(("TDAT", nil))
        }
        return out
    }

    private static func textBody(_ text: String, major: UInt8) -> Data {
        if major == 4 {
            var body = Data([0x03])                        // UTF-8
            body.append(contentsOf: Array(text.utf8))
            body.append(0x00)
            return body
        }
        // v2.3 has no UTF-8 encoding byte. UTF-16 with a BOM is the only spelling every
        // reader agrees on.
        var body = Data([0x01, 0xFF, 0xFE])
        for unit in Array(text.utf16) {
            body.append(UInt8(unit & 0xFF))
            body.append(UInt8(unit >> 8))
        }
        body.append(contentsOf: [0x00, 0x00])
        return body
    }

    private static func serialise(frames: [Frame], major: UInt8) -> Data {
        var body = Data()
        for frame in frames {
            body.append(contentsOf: Array(frame.id.utf8).prefix(4))
            let size = frame.body.count
            body.append(major == 4
                ? synchsafeBytes(size)
                : Data([UInt8((size >> 24) & 0xFF), UInt8((size >> 16) & 0xFF),
                        UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF)]))
            body.append(contentsOf: [frame.flags.0, frame.flags.1])
            body.append(frame.body)
        }
        body.append(Data(count: paddingBytes))

        var tag = Data([0x49, 0x44, 0x33, major, 0x00, 0x00])
        // The header size is synchsafe in both versions, however the frame sizes are
        // spelled.
        tag.append(synchsafeBytes(body.count))
        tag.append(body)
        return tag
    }

    static func synchsafe(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Int {
        (Int(a & 0x7F) << 21) | (Int(b & 0x7F) << 14) | (Int(c & 0x7F) << 7) | Int(d & 0x7F)
    }

    static func synchsafeBytes(_ value: Int) -> Data {
        Data([UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F),
              UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F)])
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter ID3v2WriterTests`   Expected: 5 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(metadata): ID3v2.3 and 2.4 tag writer for MP3"`

---

### Task 7: iTunes atoms on .m4a through a passthrough export

**Files:**
- Create: `Sources/KodaMetadata/MPEG4TagWriter.swift`
- Test: `Tests/KodaTests/MPEG4TagWriterTests.swift`

**Interfaces:**
- Consumes: `TagEdit`, `TagFieldEdit` (Task 1); `TagWriteError` (Task 2).
- Produces: `enum MPEG4TagWriter { static func write(_ edit: TagEdit, to url: URL) throws }`.

Background: an MPEG-4 container is the one format here that is **not** hand-rolled, and deliberately so. Editing `moov/udta/meta/ilst` by hand means patching every `stco`/`co64` chunk offset when the atom grows, which is exactly the class of bug that silently unplays a file. `AVAssetExportSession` with `AVAssetExportPresetPassthrough` re-muxes without re-encoding, writes the metadata itself, and lands in a new file that is then swapped in. The existing metadata items are carried across so that artwork and anything else in `ilst` survives.

Two mechanical notes. `exportAsynchronously(completionHandler:)` is deprecated on the 15.5 SDK, so the whole enum is wrapped in an `@available(macOS, deprecated:)` annotation, the same trick `AVSyncMetadata` already uses to keep the build at zero warnings. And the export is bridged to synchronous with a semaphore: unlike the scanner, this runs once per user action on a private queue, never on a cooperative pool thread.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/MPEG4TagWriterTests.swift
import XCTest
import AVFoundation
@testable import KodaCore
@testable import KodaMetadata

final class MPEG4TagWriterTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-m4a-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Half a second of Apple Lossless silence. Real container, real audio track, so the
    /// passthrough export has something honest to pass through.
    private func makeM4A() throws -> URL {
        let url = directory.appendingPathComponent("track.m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless,
            AVSampleRateKey: 44_100.0,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitDepthHintKey: 16
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 22_050)!
        buffer.frameLength = 22_050
        try file.write(from: buffer)
        return url
    }

    func testWritesTitleArtistAlbumAndTrackNumber() throws {
        let url = try makeM4A()

        var edit = TagEdit()
        edit.title = .set("Jóga")
        edit.artist = .set("Björk")
        edit.album = .set("Homogenic")
        edit.albumArtist = .set("Björk")
        edit.year = .set(1997)
        edit.trackNumber = .set(3)
        try MPEG4TagWriter.write(edit, to: url)

        let read = try MetadataReader().read(url: url, includeArtwork: false)
        XCTAssertEqual(read.title, "Jóga")
        XCTAssertEqual(read.artist, "Björk")
        XCTAssertEqual(read.album, "Homogenic")
        XCTAssertEqual(read.albumArtist, "Björk")
        XCTAssertEqual(read.year, 1997)
        XCTAssertEqual(read.trackNumber, 3)
        XCTAssertGreaterThan(read.duration, 0.4, "the audio track must survive the export")
    }

    func testASecondEditKeepsTheFieldsTheFirstOneSet() throws {
        let url = try makeM4A()

        var first = TagEdit()
        first.artist = .set("Björk")
        try MPEG4TagWriter.write(first, to: url)

        var second = TagEdit()
        second.title = .set("Unravel")
        try MPEG4TagWriter.write(second, to: url)

        let read = try MetadataReader().read(url: url, includeArtwork: false)
        XCTAssertEqual(read.title, "Unravel")
        XCTAssertEqual(read.artist, "Björk", "an untouched atom must survive the next edit")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter MPEG4TagWriterTests`   Expected: FAIL with "cannot find 'MPEG4TagWriter' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaMetadata/MPEG4TagWriter.swift
import Foundation
import AVFoundation
import KodaCore

/// iTunes-style metadata atoms on an `.m4a`, written by re-muxing the file.
///
/// This is the one writer that is not hand-rolled, on purpose. Editing `ilst` in place
/// means patching every `stco` chunk offset when the atom changes size, and getting
/// that wrong produces a file that still opens and no longer plays. A passthrough
/// export copies the audio samples without re-encoding and lets AVFoundation lay the
/// container out.
///
/// The whole enum is marked deprecated so that the synchronous export API — which the
/// 15.5 SDK deprecates in favour of a macOS 15-only replacement Koda cannot use at a
/// macOS 14 deployment target — raises no warning inside it.
@available(macOS, deprecated: 15.0, message: "Uses AVAssetExportSession's callback API on purpose")
enum MPEG4TagWriter {

    static func write(_ edit: TagEdit, to url: URL) throws {
        guard !edit.isEmpty else { return }

        let asset = AVURLAsset(url: url)
        let replaced = Set(replacedIdentifiers(for: edit).map(\.rawValue))
        // Everything already on the file that this edit does not touch — artwork
        // included — is carried across unchanged.
        var items = asset.metadata.filter { !replaced.contains($0.identifier?.rawValue ?? "") }
        items.append(contentsOf: newItems(for: edit))

        guard let export = AVAssetExportSession(asset: asset,
                                                presetName: AVAssetExportPresetPassthrough) else {
            throw TagWriteError.writeFailed(url, "no passthrough export is available for this file")
        }

        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".koda-tagwrite-\(UUID().uuidString).m4a")
        export.outputURL = temp
        export.outputFileType = .m4a
        export.metadata = items

        // One user action on a private queue, not a cooperative pool thread: blocking
        // here costs nothing but this call.
        let done = DispatchSemaphore(value: 0)
        export.exportAsynchronously { done.signal() }
        done.wait()

        guard export.status == .completed else {
            try? FileManager.default.removeItem(at: temp)
            let reason = export.error?.localizedDescription ?? "the export did not complete"
            throw TagWriteError.writeFailed(url, reason)
        }

        do {
            if let mode = try? FileManager.default
                .attributesOfItem(atPath: url.path)[.posixPermissions] {
                try? FileManager.default.setAttributes([.posixPermissions: mode],
                                                       ofItemAtPath: temp.path)
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp,
                                                      backupItemName: nil, options: [])
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw TagWriteError.writeFailed(url, error.localizedDescription)
        }
    }

    private static func replacedIdentifiers(for edit: TagEdit) -> [AVMetadataIdentifier] {
        var out: [AVMetadataIdentifier] = []
        if edit.title != nil { out.append(.iTunesMetadataSongName) }
        if edit.artist != nil { out.append(.iTunesMetadataArtist) }
        if edit.albumArtist != nil { out.append(.iTunesMetadataAlbumArtist) }
        if edit.album != nil { out.append(.iTunesMetadataAlbumName) }
        if edit.genre != nil { out.append(.iTunesMetadataUserGenre) }
        if edit.year != nil { out.append(.iTunesMetadataReleaseDate) }
        if edit.trackNumber != nil { out.append(.iTunesMetadataTrackNumber) }
        return out
    }

    private static func newItems(for edit: TagEdit) -> [AVMetadataItem] {
        var out: [AVMetadataItem] = []
        func addText(_ identifier: AVMetadataIdentifier, _ field: TagFieldEdit<String>?) {
            guard case .set(let value)? = field else { return }
            out.append(item(identifier, value as NSString))
        }
        addText(.iTunesMetadataSongName, edit.title)
        addText(.iTunesMetadataArtist, edit.artist)
        addText(.iTunesMetadataAlbumArtist, edit.albumArtist)
        addText(.iTunesMetadataAlbumName, edit.album)
        addText(.iTunesMetadataUserGenre, edit.genre)
        if case .set(let year)? = edit.year {
            out.append(item(.iTunesMetadataReleaseDate, String(year) as NSString))
        }
        if case .set(let number)? = edit.trackNumber {
            // trkn is eight raw bytes: 2 reserved, 2 index, 2 total, 2 reserved.
            let value = UInt16(clamping: number)
            let bytes: [UInt8] = [0, 0, UInt8(value >> 8), UInt8(value & 0xFF), 0, 0, 0, 0]
            out.append(item(.iTunesMetadataTrackNumber, Data(bytes) as NSData))
        }
        return out
    }

    private static func item(_ identifier: AVMetadataIdentifier,
                             _ value: NSCopying & NSObjectProtocol) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.keySpace = .iTunes
        item.value = value
        return item
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter MPEG4TagWriterTests`   Expected: 2 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(metadata): iTunes atom writer via passthrough export"`

---

### Task 8: The TagWriter facade

**Files:**
- Create: `Sources/KodaMetadata/TagWriter.swift`
- Test: `Tests/KodaTests/TagWriterTests.swift`

**Interfaces:**
- Consumes: `MetadataWriting`, `TagEdit`, `TagSnapshot` (Task 1); `TagWriteGuard.check(_:)`, `TagWriteError` (Task 2); `FLACTagWriter.write(_:to:)` (Task 5); `ID3v2Writer.write(_:to:)` (Task 6); `MPEG4TagWriter.write(_:to:)` (Task 7); `MetadataReader.read(url:includeArtwork:)` (existing, `Sources/KodaMetadata/MetadataReader.swift` line 37).
- Produces: `public struct TagWriter: MetadataWriting { public init() }`.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/TagWriterTests.swift
import XCTest
@testable import KodaCore
@testable import KodaMetadata

final class TagWriterTests: XCTestCase {

    private var directory: URL!
    private let writer = TagWriter()

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-tagwriter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testSupportsOnlyTheFormatsKodaCanRewrite() {
        XCTAssertTrue(writer.supportsWriting(URL(fileURLWithPath: "/a/b.flac")))
        XCTAssertTrue(writer.supportsWriting(URL(fileURLWithPath: "/a/b.mp3")))
        XCTAssertTrue(writer.supportsWriting(URL(fileURLWithPath: "/a/b.m4a")))
        XCTAssertFalse(writer.supportsWriting(URL(fileURLWithPath: "/a/b.wav")))
        XCTAssertFalse(writer.supportsWriting(URL(fileURLWithPath: "/a/b.aiff")))
    }

    func testWavIsRefusedWithoutBeingTouched() throws {
        let url = directory.appendingPathComponent("track.wav")
        let original = Data("RIFF....WAVEfmt ".utf8)
        try original.write(to: url)

        var edit = TagEdit()
        edit.title = .set("New")
        XCTAssertThrowsError(try writer.write(edit, to: url)) { error in
            guard case TagWriteError.unsupportedFormat = error else {
                return XCTFail("expected .unsupportedFormat, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testSnapshotReadsTheFileTagsBackAndAnEmptyEditIsANoOp() throws {
        let url = directory.appendingPathComponent("track.flac")
        try FLACFixture.bytes(entries: ["TITLE=Jóga", "ARTIST=Björk", "TRACKNUMBER=3"],
                              audio: Data(count: 512)).write(to: url)

        let snapshot = try writer.snapshot(of: url)
        XCTAssertEqual(snapshot.title, "Jóga")
        XCTAssertEqual(snapshot.artist, "Björk")
        XCTAssertEqual(snapshot.trackNumber, 3)

        let before = try Data(contentsOf: url)
        try writer.write(TagEdit(), to: url)
        XCTAssertEqual(try Data(contentsOf: url), before, "an empty edit must not rewrite the file")
    }

    func testMissingFileIsRefusedBeforeAnyFormatCodeRuns() {
        var edit = TagEdit()
        edit.title = .set("New")
        XCTAssertThrowsError(try writer.write(edit, to: directory.appendingPathComponent("gone.flac")))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter TagWriterTests`   Expected: FAIL with "cannot find 'TagWriter' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaMetadata/TagWriter.swift
import Foundation
import KodaCore

/// The one type the rest of the app uses to change tags. Dispatch on the file
/// extension, exactly as the reader does, because no single API writes every format:
/// FLAC has none at all, MP3 has none, and only MPEG-4 can be handed to AVFoundation.
public struct TagWriter: MetadataWriting {

    public init() {}

    public func supportsWriting(_ url: URL) -> Bool {
        switch Codec.from(fileExtension: url.pathExtension) {
        case .flac, .mp3, .alac, .aac: return true
        // WAV and AIFF keep their tags in RIFF and FORM chunks. Rewriting those is a
        // separate piece of work and half-supporting them is worse than saying no.
        case .wav, .aiff, .unknown: return false
        }
    }

    public func snapshot(of url: URL) throws -> TagSnapshot {
        TagSnapshot(from: try MetadataReader().read(url: url, includeArtwork: false))
    }

    public func write(_ edit: TagEdit, to url: URL) throws {
        guard !edit.isEmpty else { return }
        guard supportsWriting(url) else {
            throw TagWriteError.unsupportedFormat(url.pathExtension)
        }
        try TagWriteGuard.check(url)

        switch Codec.from(fileExtension: url.pathExtension) {
        case .flac: try FLACTagWriter.write(edit, to: url)
        case .mp3: try ID3v2Writer.write(edit, to: url)
        case .alac, .aac: try MPEG4TagWriter.write(edit, to: url)
        case .wav, .aiff, .unknown: throw TagWriteError.unsupportedFormat(url.pathExtension)
        }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter TagWriterTests`   Expected: 4 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(metadata): TagWriter facade over the three writers"`

---

### Task 9: Write the edit back into the library, with undo

**Files:**
- Create: `Sources/KodaUI/TagEditing+AppModel.swift`
- Modify: `Sources/KodaUI/AppModel.swift` (add stored properties beside `private let scanner: LibraryScanner`, line 61, and a published failures list beside `lastError`, line 50)
- Test: `Tests/KodaTests/TagWriteBackTests.swift`

**Interfaces:**
- Consumes: `TagWriter` (Task 8); `TagEdit`, `TagSnapshot` (Task 1); `LibraryStoring.upsert(url:metadata:artworkKey:fileSize:modifiedAt:fileID:)` (existing, `Sources/KodaCore/Contracts.swift` line 40).
- Produces: `public struct TagEditFailure: Sendable, Identifiable { public var id: URL; public var file: String; public var message: String }`; `AppModel.applyTagEdit(_:to:) async`, `AppModel.undoLastTagEdit() async`, `AppModel.canUndoTagEdit`, `AppModel.tagEditFailures`; and `enum TagWriteBack { static func apply(_ edit: TagEdit, to track: Track, writer: MetadataWriting, reader: MetadataReader, store: LibraryStoring) throws -> TagSnapshot }`.

Background: after a successful write the file's size and modification date have both changed, so the library row must be refreshed from the file rather than patched from the edit. Re-reading is also the only way the two can never disagree — if the writer dropped a field, the library learns the truth immediately instead of on the next rescan. The artwork key is carried across unchanged because none of these writers touch artwork.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/TagWriteBackTests.swift
import XCTest
@testable import KodaCore
@testable import KodaLibrary
@testable import KodaMetadata
@testable import KodaUI

final class TagWriteBackTests: XCTestCase {

    private var directory: URL!
    private var store: LibraryStore!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-writeback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = LibraryStore(fileURL: directory.appendingPathComponent("library.sqlite"))
        try store.open()
    }

    override func tearDownWithError() throws {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    private func importedTrack() throws -> Track {
        let url = directory.appendingPathComponent("track.flac")
        try FLACFixture.bytes(entries: ["TITLE=Old title", "ARTIST=Björk", "ALBUM=Old album"],
                              audio: Data(count: 1024)).write(to: url)
        let metadata = try MetadataReader().read(url: url, includeArtwork: false)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try store.upsert(url: url, metadata: metadata, artworkKey: "art-1",
                                fileSize: (attributes[.size] as? Int64) ?? 0,
                                modifiedAt: (attributes[.modificationDate] as? Date) ?? Date(),
                                fileID: nil)
    }

    func testEditingAnAlbumMovesTheTrackToTheNewAlbumGrouping() throws {
        let track = try importedTrack()
        XCTAssertEqual(try store.albums().first?.title, "Old album")

        var edit = TagEdit()
        edit.album = .set("Homogenic")
        let before = try TagWriteBack.apply(edit, to: track, writer: TagWriter(),
                                            reader: MetadataReader(), store: store)

        XCTAssertEqual(before.album, "Old album", "the returned snapshot is the undo record")
        let albums = try store.albums()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.title, "Homogenic")
        XCTAssertEqual(try store.allTracks().first?.album, "Homogenic")
    }

    func testTheLibraryRowPicksUpTheNewFileSizeSoARescanDoesNotRedoTheWork() throws {
        let track = try importedTrack()
        var edit = TagEdit()
        edit.title = .set("A considerably longer title than the file started with")
        _ = try TagWriteBack.apply(edit, to: track, writer: TagWriter(),
                                   reader: MetadataReader(), store: store)

        let stamps = try store.fileStamps()
        let stamp = try XCTUnwrap(stamps[track.url.path])
        let onDisk = try FileManager.default.attributesOfItem(atPath: track.url.path)
        XCTAssertEqual(stamp.size, (onDisk[.size] as? Int64) ?? -1)
    }

    func testUndoRestoresTheOriginalTagsInTheFileAndInTheLibrary() throws {
        let track = try importedTrack()
        var edit = TagEdit()
        edit.title = .set("New title")
        edit.genre = .set("Electronic")
        let before = try TagWriteBack.apply(edit, to: track, writer: TagWriter(),
                                            reader: MetadataReader(), store: store)

        let edited = try XCTUnwrap(try store.allTracks().first)
        _ = try TagWriteBack.apply(before.inverse(of: edit), to: edited, writer: TagWriter(),
                                   reader: MetadataReader(), store: store)

        let restored = try XCTUnwrap(try store.allTracks().first)
        XCTAssertEqual(restored.title, "Old title")
        XCTAssertNil(restored.genre)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter TagWriteBackTests`   Expected: FAIL with "cannot find 'TagWriteBack' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaUI/TagEditing+AppModel.swift
import Foundation
import KodaCore
import KodaLibrary
import KodaMetadata

/// One file the edit could not be applied to, ready for the sheet to list.
public struct TagEditFailure: Sendable, Identifiable, Equatable {
    public var id: URL { url }
    public var url: URL
    public var file: String
    public var message: String

    public init(url: URL, message: String) {
        self.url = url
        self.file = url.lastPathComponent
        self.message = message
    }
}

/// Write one file and bring the library row back in step with it.
///
/// The row is refreshed by re-reading the file, never by patching it from the edit:
/// the write changes the file's size and modification date, and re-reading is the only
/// way the library and the file cannot quietly disagree.
enum TagWriteBack {

    @discardableResult
    static func apply(_ edit: TagEdit, to track: Track, writer: MetadataWriting,
                      reader: MetadataReader, store: LibraryStoring) throws -> TagSnapshot {
        let before = try writer.snapshot(of: track.url)
        try writer.write(edit, to: track.url)

        let metadata = try reader.read(url: track.url, includeArtwork: false)
        let attributes = try FileManager.default.attributesOfItem(atPath: track.url.path)
        try store.upsert(url: track.url,
                         metadata: metadata,
                         // Artwork is never touched by a tag edit, so the existing cache
                         // key stays valid and no cover has to be re-hashed.
                         artworkKey: track.artworkKey,
                         fileSize: (attributes[.size] as? Int64) ?? track.fileSize,
                         modifiedAt: (attributes[.modificationDate] as? Date) ?? Date(),
                         fileID: track.fileID)
        return before
    }
}

@MainActor
public extension AppModel {

    /// Apply `edit` to every track, then reload. Failures are collected rather than
    /// thrown: one read-only file in a selection of thirty must not stop the other
    /// twenty-nine.
    func applyTagEdit(_ edit: TagEdit, to tracks: [Track]) async {
        guard !edit.isEmpty, !tracks.isEmpty else { return }
        let writer = TagWriter()
        let reader = MetadataReader()
        let store = self.store

        let outcome: (undo: [(Track, TagEdit)], failures: [TagEditFailure]) =
            await withCheckedContinuation { continuation in
                libraryQueue.async {
                    var undo: [(Track, TagEdit)] = []
                    var failures: [TagEditFailure] = []
                    for track in tracks {
                        do {
                            let before = try TagWriteBack.apply(edit, to: track, writer: writer,
                                                                reader: reader, store: store)
                            undo.append((track, before.inverse(of: edit)))
                        } catch {
                            failures.append(TagEditFailure(url: track.url,
                                                           message: error.localizedDescription))
                        }
                    }
                    continuation.resume(returning: (undo, failures))
                }
            }

        pendingUndo = outcome.undo
        tagEditFailures = outcome.failures
        await reloadLibrary()
    }

    var canUndoTagEdit: Bool { !pendingUndo.isEmpty }

    func undoLastTagEdit() async {
        let work = pendingUndo
        guard !work.isEmpty else { return }
        pendingUndo = []

        let writer = TagWriter()
        let reader = MetadataReader()
        let store = self.store

        let failures: [TagEditFailure] = await withCheckedContinuation { continuation in
            libraryQueue.async {
                var failures: [TagEditFailure] = []
                for (track, inverse) in work {
                    do {
                        try TagWriteBack.apply(inverse, to: track, writer: writer,
                                               reader: reader, store: store)
                    } catch {
                        failures.append(TagEditFailure(url: track.url,
                                                       message: error.localizedDescription))
                    }
                }
                continuation.resume(returning: failures)
            }
        }

        tagEditFailures = failures
        await reloadLibrary()
    }
}
```

```swift
// Sources/KodaUI/AppModel.swift — three changes

// 1. beside `@Published public private(set) var lastError: String?` (line 50):
    @Published public private(set) var tagEditFailures: [TagEditFailure] = []

// 2. beside the queue internals (around line 73), one level of undo, in memory only:
    /// The inverse of the last tag edit, per track. Deliberately not persisted: an undo
    /// that outlives the session would apply to files the user may have edited elsewhere.
    var pendingUndo: [(Track, TagEdit)] = []

// 3. relax three `private` declarations to `internal` so the extension can reach them:
//    `let store: LibraryStoring`, `let libraryQueue: DispatchQueue`,
//    `func reloadLibrary() async`
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter TagWriteBackTests`   Expected: 3 tests, 0 failures. Then `swift build` to confirm `AppModel` still compiles.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(ui): apply tag edits to files and the library, with one-level undo"`

---

### Task 10: Selection, the tag editor sheet and its dry run

**Files:**
- Create: `Sources/KodaUI/Views/TagEditorSheet.swift`
- Modify: `Sources/KodaCore/TagEditing.swift` (append `TagEditDraft`)
- Modify: `Sources/KodaUI/Views/TrackContextMenu.swift` (created by Plan 1's Task 18; add one menu item and the notification name) — **not** `TrackListView.swift`, which already has selection from Plan 1's Task 14
- Modify: `Sources/KodaUI/Views/RootView.swift` (anchor: the `shell` computed property)
- Test: `Tests/KodaTests/TagEditDraftTests.swift`

**Interfaces:**
- Consumes: `TagEdit`, `TagSnapshot` (Task 1); `AppModel.applyTagEdit(_:to:)` (Task 9); from Plan 1: `TrackSelection`, `AppModel.selection`, `AppModel.tracksForCommand(startingAt:shownIn:)`, `TrackContextMenu`.
- Produces: `public struct TagEditDraft: Equatable, Sendable` with `static func make(from snapshots: [TagSnapshot]) -> TagEditDraft`, `func edit(against original: TagEditDraft) -> TagEdit`, and `struct DraftField: Equatable, Sendable { var text: String; var isMixed: Bool }`; SwiftUI `TagEditorSheet`; `TagEditorPayload`; `Notification.Name.kodaEditTags`.

Background: a multi-track edit needs a third state in the UI as well. A field where the twelve selected tracks disagree shows "Multiple values" and stays untouched unless the user types in it. `TagEditDraft` holds exactly that, and it lives in `KodaCore` so it can be tested without a window.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/TagEditDraftTests.swift
import XCTest
@testable import KodaCore

final class TagEditDraftTests: XCTestCase {

    private let one = TagSnapshot(title: "Jóga", artist: "Björk", albumArtist: "Björk",
                                  album: "Homogenic", year: 1997, genre: "Electronic",
                                  trackNumber: 3)
    private let two = TagSnapshot(title: "Unravel", artist: "Björk", albumArtist: "Björk",
                                  album: "Homogenic", year: 1997, genre: "Electronic",
                                  trackNumber: 4)

    func testFieldsThatAgreeShowTheValueAndFieldsThatDisagreeAreMixed() {
        let draft = TagEditDraft.make(from: [one, two])
        XCTAssertEqual(draft.artist.text, "Björk")
        XCTAssertFalse(draft.artist.isMixed)
        XCTAssertTrue(draft.title.isMixed)
        XCTAssertEqual(draft.title.text, "", "a mixed field starts empty so it reads as a placeholder")
        XCTAssertTrue(draft.trackNumber.isMixed)
    }

    func testAnUnchangedDraftProducesAnEmptyEdit() {
        let original = TagEditDraft.make(from: [one, two])
        XCTAssertTrue(original.edit(against: original).isEmpty)
    }

    func testTypingIntoAMixedFieldSetsItForEveryTrack() {
        let original = TagEditDraft.make(from: [one, two])
        var edited = original
        edited.title = TagEditDraft.DraftField(text: "Same for both", isMixed: false)

        let edit = edited.edit(against: original)
        XCTAssertEqual(edit.title, .set("Same for both"))
        XCTAssertNil(edit.artist, "a field the user did not touch stays untouched")
    }

    func testEmptyingASharedFieldClearsTheTag() {
        let original = TagEditDraft.make(from: [one])
        var edited = original
        edited.genre = TagEditDraft.DraftField(text: "", isMixed: false)

        XCTAssertEqual(edited.edit(against: original).genre, .clear)
    }

    func testNonNumericYearOrTrackNumberIsIgnoredRatherThanWrittenAsZero() {
        let original = TagEditDraft.make(from: [one])
        var edited = original
        edited.year = TagEditDraft.DraftField(text: "nineteen ninety seven", isMixed: false)
        edited.trackNumber = TagEditDraft.DraftField(text: "3a", isMixed: false)

        let edit = edited.edit(against: original)
        XCTAssertNil(edit.year)
        XCTAssertNil(edit.trackNumber)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter TagEditDraftTests`   Expected: FAIL with "cannot find 'TagEditDraft' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/TagEditing.swift — append

/// What the editor sheet holds while it is open.
///
/// The third state matters here too: a field the selected tracks disagree on shows a
/// "Multiple values" placeholder and is only written when the user types into it.
public struct TagEditDraft: Equatable, Sendable {

    public struct DraftField: Equatable, Sendable {
        public var text: String
        public var isMixed: Bool
        public init(text: String, isMixed: Bool) {
            self.text = text
            self.isMixed = isMixed
        }
    }

    public var title: DraftField
    public var artist: DraftField
    public var albumArtist: DraftField
    public var album: DraftField
    public var year: DraftField
    public var genre: DraftField
    public var trackNumber: DraftField

    public static func make(from snapshots: [TagSnapshot]) -> TagEditDraft {
        func field(_ values: [String?]) -> DraftField {
            let normalised = values.map { $0 ?? "" }
            let mixed = Set(normalised).count > 1
            return DraftField(text: mixed ? "" : (normalised.first ?? ""), isMixed: mixed)
        }
        return TagEditDraft(
            title: field(snapshots.map(\.title)),
            artist: field(snapshots.map(\.artist)),
            albumArtist: field(snapshots.map(\.albumArtist)),
            album: field(snapshots.map(\.album)),
            year: field(snapshots.map { $0.year.map(String.init) }),
            genre: field(snapshots.map(\.genre)),
            trackNumber: field(snapshots.map { $0.trackNumber.map(String.init) }))
    }

    /// The edit the user actually made. A field is only included when it differs from
    /// the draft the sheet opened with, which is what stops a twelve-track edit
    /// stamping one title over eleven others.
    public func edit(against original: TagEditDraft) -> TagEdit {
        var out = TagEdit()

        func text(_ now: DraftField, _ before: DraftField) -> TagFieldEdit<String>? {
            guard now != before else { return nil }
            // Still mixed and still empty means untouched, not "clear them all".
            if now.isMixed, now.text.isEmpty { return nil }
            let trimmed = now.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? .clear : .set(trimmed)
        }
        func number(_ now: DraftField, _ before: DraftField) -> TagFieldEdit<Int>? {
            guard now != before else { return nil }
            if now.isMixed, now.text.isEmpty { return nil }
            let trimmed = now.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return .clear }
            // Anything that is not a plain number is ignored rather than written as
            // zero: a mistyped year must not silently blank the tag.
            guard let value = Int(trimmed), value > 0 else { return nil }
            return .set(value)
        }

        out.title = text(title, original.title)
        out.artist = text(artist, original.artist)
        out.albumArtist = text(albumArtist, original.albumArtist)
        out.album = text(album, original.album)
        out.genre = text(genre, original.genre)
        out.year = number(year, original.year)
        out.trackNumber = number(trackNumber, original.trackNumber)
        return out
    }
}
```

```swift
// Sources/KodaUI/Views/TagEditorSheet.swift
import SwiftUI
import KodaCore
import KodaMetadata

/// Edit the tags of one track or a selection. The dry run is not decoration: it is the
/// last chance to see, per field, what is about to be written to files that cannot be
/// fetched back from anywhere.
struct TagEditorSheet: View {
    @EnvironmentObject private var model: AppModel
    let tracks: [Track]
    let dismiss: () -> Void

    @State private var original = TagEditDraft.make(from: [])
    @State private var draft = TagEditDraft.make(from: [])
    @State private var unsupported: [String] = []
    @State private var loaded = false

    private var edit: TagEdit { draft.edit(against: original) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tracks.count == 1 ? "Edit tags" : "Edit tags for \(tracks.count) tracks")
                .font(.kodaSubhead)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 14)

            Hairline()

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    field("Title", $draft.title)
                    field("Artist", $draft.artist)
                    field("Album artist", $draft.albumArtist)
                    field("Album", $draft.album)
                    HStack(spacing: Theme.gap) {
                        field("Year", $draft.year).frame(width: 120)
                        field("Track number", $draft.trackNumber).frame(width: 140)
                    }
                    field("Genre", $draft.genre)

                    if !unsupported.isEmpty {
                        Text("\(unsupported.count) of these files cannot be edited: "
                             + unsupported.prefix(3).joined(separator: ", "))
                            .font(.kodaSmall)
                            .foregroundStyle(Theme.warning)
                    }

                    if !edit.isEmpty {
                        DryRunSummary(edit: edit, count: tracks.count - unsupported.count)
                    }
                }
                .padding(Theme.gutter)
            }

            Hairline()

            HStack(spacing: Theme.gap) {
                if model.canUndoTagEdit {
                    TextButton("Undo last edit") { Task { await model.undoLastTagEdit() } }
                }
                Spacer()
                TextButton("Cancel", action: dismiss)
                PillButton(title: "Save", prominent: true) {
                    let change = edit
                    dismiss()
                    Task { await model.applyTagEdit(change, to: tracks) }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .frame(height: 52)
        }
        .frame(width: 460, height: 520)
        .background(Theme.elevated)
        .task {
            guard !loaded else { return }
            loaded = true
            let writer = TagWriter()
            var snapshots: [TagSnapshot] = []
            var refused: [String] = []
            for track in tracks {
                guard writer.supportsWriting(track.url) else {
                    refused.append(track.url.lastPathComponent)
                    continue
                }
                snapshots.append((try? writer.snapshot(of: track.url)) ?? TagSnapshot())
            }
            unsupported = refused
            original = TagEditDraft.make(from: snapshots)
            draft = original
        }
    }

    private func field(_ label: String, _ binding: Binding<TagEditDraft.DraftField>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.kodaLabel)
                .foregroundStyle(Theme.textTertiary)
            TextField(binding.wrappedValue.isMixed ? "Multiple values" : "",
                      text: Binding(get: { binding.wrappedValue.text },
                                    set: { binding.wrappedValue.text = $0 }))
                .textFieldStyle(.plain)
                .font(.kodaBody)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: Theme.cornerSmall).fill(Theme.control))
        }
    }
}

/// The dry run: every field that is about to change, and how many files it lands on.
private struct DryRunSummary: View {
    let edit: TagEdit
    let count: Int

    private var lines: [String] {
        var out: [String] = []
        func describe(_ label: String, _ field: TagFieldEdit<String>?) {
            guard let field else { return }
            switch field {
            case .set(let value): out.append("\(label) becomes “\(value)”")
            case .clear: out.append("\(label) is removed")
            }
        }
        describe("Title", edit.title)
        describe("Artist", edit.artist)
        describe("Album artist", edit.albumArtist)
        describe("Album", edit.album)
        describe("Genre", edit.genre)
        if let year = edit.year {
            out.append(year.value.map { "Year becomes \($0)" } ?? "Year is removed")
        }
        if let number = edit.trackNumber {
            out.append(number.value.map { "Track number becomes \($0)" } ?? "Track number is removed")
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(kodaCount(count, "file will be rewritten", "files will be rewritten"))
                .font(.kodaLabel)
                .foregroundStyle(Theme.textTertiary)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(Theme.gap)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.cornerMedium).fill(Theme.control))
    }
}
```

**Do not build a second selection model.** Plan 1's Tasks 13 and 14 already gave the app one: `TrackSelection` in `Sources/KodaCore/TrackSelection.swift`, published as `AppModel.selection` with `selectTrack(_:in:modifier:)` and `clearSelection()`, wired into `TrackRows`/`TrackRow`, and `AppModel.tracksForCommand(startingAt:shownIn:)`, which returns the whole selection when the clicked row is part of it and just that row otherwise. Plan 1's Task 18 put the commands in one place too: `struct TrackContextMenu: View { let tracks: [Track] }` in `Sources/KodaUI/Views/TrackContextMenu.swift`. Rows already select on single click and play on double click. **This task adds exactly one menu item and one sheet trigger. Nothing else in `TrackListView.swift` changes.**

Add the item to the shared menu so it appears on the Tracks page, on an album, on an artist and inside a playlist without four edits:

```swift
// Sources/KodaUI/Views/TrackContextMenu.swift — inside `body`, after the
// `Button("Add to queue") { model.addToQueue(tracks) }` line and before the Divider:

            Divider()

            Button("Edit tags\u{2026}") {
                NotificationCenter.default.post(name: .kodaEditTags, object: nil,
                                                userInfo: ["tracks": tracks])
            }
            .disabled(tracks.isEmpty)
```

and declare the notification name beside it, at file scope in the same file:

```swift
public extension Notification.Name {
    /// Posted with `userInfo["tracks"] as? [Track]`. The sheet is presented by RootView,
    /// which is nowhere near the row that was right-clicked, so a notification is the
    /// short path rather than threading a binding through five views.
    static let kodaEditTags = Notification.Name("koda.editTags")
}
```

```swift
// Sources/KodaUI/Views/TagEditorSheet.swift — at file scope, beside TagEditorSheet

/// Wrapper so `.sheet(item:)` can drive the editor from a plain array of tracks.
struct TagEditorPayload: Identifiable {
    let id = UUID()
    let tracks: [Track]
}
```

```swift
// Sources/KodaUI/Views/RootView.swift — present the sheet from the shell.
// Add this stored property at the top of RootView, beside its other @State:

    @State private var tagEditorTracks: TagEditorPayload?

// and these two modifiers on `shell`, after the modifiers already there:

    .sheet(item: $tagEditorTracks) { payload in
        TagEditorSheet(tracks: payload.tracks) { tagEditorTracks = nil }
            .environmentObject(model)
    }
    .onReceive(NotificationCenter.default.publisher(for: .kodaEditTags)) { note in
        guard let tracks = note.userInfo?["tracks"] as? [Track], !tracks.isEmpty else { return }
        tagEditorTracks = TagEditorPayload(tracks: tracks)
    }
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter TagEditDraftTests` (5 tests, 0 failures), then `bash build-app.sh` and open the app, select two tracks in the Tracks page, choose "Edit tags…", set an album on both, save, and confirm the album grid regroups without a rescan.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(ui): multi-select tag editor with dry run and undo"`

---

## Group B — Play statistics and smart playlists

### Task 11: Play counts, ratings and an added-at date

**Files:**
- Modify: `Sources/KodaCore/Models.swift` (`Track`, lines 90-150)
- Modify: `Sources/KodaCore/Contracts.swift` (`LibraryStoring`, lines 36-57)
- Modify: `Sources/KodaLibrary/LibrarySchema.swift` (migrator lines 13-22, `trackColumns` line 73, `upsert` line 85)
- Modify: `Sources/KodaLibrary/LibraryStore.swift` (`decodeTrack` line 377, `makeTrack` line 407, new methods)
- Test: `Tests/KodaTests/PlayStatisticsTests.swift`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `Track.playCount: Int`, `Track.lastPlayedAt: Date?`, `Track.addedAt: Date`, `Track.rating: Int?`; `LibraryStoring.recordPlay(trackID:at:) throws`, `LibraryStoring.setRating(trackID:rating:) throws`.

Background the implementer needs: the scanner calls `upsert` for every file on every rescan. If the new columns appear in the statement's `ON CONFLICT … DO UPDATE SET` list, a rescan resets everybody's play counts to zero. They are therefore inserted once and never updated by the scan path — only by `recordPlay` and `setRating`. `added_at` is backfilled from `modified_at` for tracks already in the library, which is an honest admission that the true date was never recorded.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/PlayStatisticsTests.swift
import XCTest
@testable import KodaCore
@testable import KodaLibrary

final class PlayStatisticsTests: XCTestCase {

    private var directory: URL!
    private var store: LibraryStore!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-stats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = LibraryStore(fileURL: directory.appendingPathComponent("library.sqlite"))
        try store.open()
    }

    override func tearDownWithError() throws {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    @discardableResult
    private func insert(title: String, modified: Date = Date(timeIntervalSince1970: 1_600_000_000)) throws -> Track {
        var metadata = RawMetadata()
        metadata.title = title
        metadata.artist = "Björk"
        metadata.album = "Homogenic"
        metadata.duration = 300
        metadata.codec = .flac
        return try store.upsert(url: URL(fileURLWithPath: "/music/\(title).flac"),
                                metadata: metadata, artworkKey: nil,
                                fileSize: 1024, modifiedAt: modified, fileID: nil)
    }

    func testANewTrackStartsUnplayedUnratedAndDatedNow() throws {
        let track = try insert(title: "Joga")
        XCTAssertEqual(track.playCount, 0)
        XCTAssertNil(track.lastPlayedAt)
        XCTAssertNil(track.rating)

        let stored = try XCTUnwrap(try store.allTracks().first)
        XCTAssertLessThan(abs(stored.addedAt.timeIntervalSinceNow), 5)
    }

    func testRecordPlayIncrementsTheCountAndStampsTheDate() throws {
        let track = try insert(title: "Joga")
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        try store.recordPlay(trackID: track.id, at: when)
        try store.recordPlay(trackID: track.id, at: when.addingTimeInterval(600))

        let stored = try XCTUnwrap(try store.allTracks().first)
        XCTAssertEqual(stored.playCount, 2)
        XCTAssertEqual(stored.lastPlayedAt?.timeIntervalSince1970 ?? 0,
                       when.timeIntervalSince1970 + 600, accuracy: 0.5)
    }

    func testARescanUpsertMustNotResetPlayCountsOrTheAddedDate() throws {
        let track = try insert(title: "Joga")
        try store.recordPlay(trackID: track.id, at: Date())
        let addedAt = try XCTUnwrap(try store.allTracks().first?.addedAt)

        // Exactly what a rescan does when a tag changed.
        var metadata = RawMetadata()
        metadata.title = "Jóga"
        metadata.artist = "Björk"
        metadata.album = "Homogenic"
        metadata.duration = 300
        metadata.codec = .flac
        try store.upsert(url: track.url, metadata: metadata, artworkKey: nil,
                         fileSize: 2048, modifiedAt: Date(), fileID: nil)

        let stored = try XCTUnwrap(try store.allTracks().first)
        XCTAssertEqual(stored.title, "Jóga")
        XCTAssertEqual(stored.playCount, 1, "a rescan must never reset a play count")
        XCTAssertEqual(stored.addedAt.timeIntervalSince1970, addedAt.timeIntervalSince1970,
                       accuracy: 0.5)
    }

    func testRatingRoundTripsAndCanBeCleared() throws {
        let track = try insert(title: "Joga")
        try store.setRating(trackID: track.id, rating: 4)
        XCTAssertEqual(try store.allTracks().first?.rating, 4)

        try store.setRating(trackID: track.id, rating: nil)
        XCTAssertNil(try store.allTracks().first?.rating)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter PlayStatisticsTests`   Expected: FAIL with "value of type 'Track' has no member 'playCount'"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/Models.swift — inside `Track`, after `fileID`

    // Listening history. Written by playback, never by a scan.
    public var playCount: Int
    public var lastPlayedAt: Date?
    /// When this file first entered the library. Backfilled from the file's own
    /// modification date for tracks that predate the column, which is the best answer
    /// available rather than a guess dressed up as a fact.
    public var addedAt: Date
    /// 0...5, nil when unrated.
    public var rating: Int?

// and in the initialiser's parameter list, after `fileID: String? = nil`:
//     playCount: Int = 0, lastPlayedAt: Date? = nil,
//     addedAt: Date = .distantPast, rating: Int? = nil
// with the matching assignments in the body.
```

```swift
// Sources/KodaCore/Contracts.swift — add to `LibraryStoring`

    /// One completed play. Increments the count and stamps the date.
    func recordPlay(trackID: Int64, at date: Date) throws

    /// 0...5, or nil to clear.
    func setRating(trackID: Int64, rating: Int?) throws
```

```swift
// Sources/KodaLibrary/LibrarySchema.swift

// 1. register after the existing v1 migration (and after Plan 1's playlists migration):
        migrator.registerMigration("v4_play_stats") { db in
            try db.execute(sql: addPlayStats)
        }

// 2. the SQL. added_at is backfilled from modified_at: the true date was never
//    recorded, and the file's own date is the closest honest answer.
    private static let addPlayStats = """
    ALTER TABLE tracks ADD COLUMN play_count INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE tracks ADD COLUMN last_played_at REAL;
    ALTER TABLE tracks ADD COLUMN added_at REAL NOT NULL DEFAULT 0;
    ALTER TABLE tracks ADD COLUMN rating INTEGER;
    UPDATE tracks SET added_at = modified_at WHERE added_at = 0;
    CREATE INDEX ix_tracks_added ON tracks(added_at);
    CREATE INDEX ix_tracks_played ON tracks(last_played_at);
    """

// 3. trackColumns gains four columns at indices 21...24, in this order:
    static let trackColumns = """
    id, path, title, artist, album_artist, album, track_number, disc_number, year, genre,
    duration, sample_rate, bit_depth, channels, codec, artwork_key, rg_track_gain,
    rg_track_peak, file_size, modified_at, file_id, play_count, last_played_at,
    added_at, rating
    """

// 4. `upsert` gains `added_at` as the 27th bound value in the INSERT column list and
//    the VALUES list (`?27`). It is NOT added to the DO UPDATE SET clause, and neither
//    are play_count, last_played_at or rating: a rescan calls this statement for every
//    file, and anything in that clause is reset on every rescan.
```

```swift
// Sources/KodaLibrary/LibraryStore.swift

// 1. in `upsert`, bind the new column after `st.bind(26, …)`:
            st.bind(27, double: Date().timeIntervalSince1970)

// 2. in `decodeTrack`, after `fileID: st.textOrNil(20)`:
            playCount: st.int(21),
            lastPlayedAt: st.doubleOrNil(22).map { Date(timeIntervalSince1970: $0) },
            addedAt: Date(timeIntervalSince1970: st.double(23)),
            rating: st.intOrNil(24)

// 3. new methods, beside deleteTracks:
    public func recordPlay(trackID: Int64, at date: Date) throws {
        try write { db in
            let st = try self.statement("""
            UPDATE tracks SET play_count = play_count + 1, last_played_at = ?2 WHERE id = ?1
            """, db)
            defer { st.reset() }
            st.bind(1, int: trackID)
            st.bind(2, double: date.timeIntervalSince1970)
            try st.run()
        }
    }

    public func setRating(trackID: Int64, rating: Int?) throws {
        try write { db in
            let st = try self.statement("UPDATE tracks SET rating = ?2 WHERE id = ?1", db)
            defer { st.reset() }
            st.bind(1, int: trackID)
            st.bind(2, int: rating.map { max(0, min(5, $0)) })
            try st.run()
        }
    }
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter PlayStatisticsTests`   Expected: 4 tests, 0 failures. Also run `swift test` in full: `Track`'s new members must not have broken `CoreModelTests`.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(library): play counts, ratings and an added-at date"`

---

### Task 12: When a play counts

**Files:**
- Create: `Sources/KodaCore/PlayStatistics.swift`
- Modify: `Sources/KodaUI/AppModel.swift` (`startCurrent` line 544, `handleTrackFinished` line 594, `tick` line 720)
- Test: `Tests/KodaTests/PlayThresholdTests.swift`

**Interfaces:**
- Consumes: `LibraryStoring.recordPlay(trackID:at:)` (Task 11).
- Produces: `enum PlayThreshold { static let minimumTrackLength: Double; static let cap: Double; static func seconds(forDuration:) -> Double? }`; `struct PlayCountTicker { mutating func startTrack(duration: Double); mutating func position(_ seconds: Double) -> Bool }`.

Background: the rule is the one every scrobbler uses, and Task 24 reuses this exact type — half the track or four minutes, whichever comes first, and nothing under thirty seconds ever counts. Keeping it in one place means the play count and the scrobble can never disagree about what a play is.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/PlayThresholdTests.swift
import XCTest
@testable import KodaCore

final class PlayThresholdTests: XCTestCase {

    func testHalfTheTrackOrFourMinutesWhicheverComesFirst() {
        XCTAssertEqual(PlayThreshold.seconds(forDuration: 200), 100)
        XCTAssertEqual(PlayThreshold.seconds(forDuration: 600), 240)
        XCTAssertEqual(PlayThreshold.seconds(forDuration: 480), 240)
    }

    func testTracksUnderThirtySecondsNeverCount() {
        XCTAssertNil(PlayThreshold.seconds(forDuration: 29.9))
        XCTAssertNotNil(PlayThreshold.seconds(forDuration: 30))
    }

    func testTickerFiresOnceAndOnlyOncePerTrack() {
        var ticker = PlayCountTicker()
        ticker.startTrack(duration: 200)

        XCTAssertFalse(ticker.position(50))
        XCTAssertFalse(ticker.position(99.9))
        XCTAssertTrue(ticker.position(100.1))
        XCTAssertFalse(ticker.position(150), "a play is counted once, not on every tick")

        // A seek backwards must not arm it again for the same track.
        XCTAssertFalse(ticker.position(10))
        XCTAssertFalse(ticker.position(180))
    }

    func testStartingANewTrackRearmsIt() {
        var ticker = PlayCountTicker()
        ticker.startTrack(duration: 200)
        XCTAssertTrue(ticker.position(120))

        ticker.startTrack(duration: 200)
        XCTAssertTrue(ticker.position(120))
    }

    func testAShortTrackNeverFires() {
        var ticker = PlayCountTicker()
        ticker.startTrack(duration: 12)
        XCTAssertFalse(ticker.position(11.9))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter PlayThresholdTests`   Expected: FAIL with "cannot find 'PlayThreshold' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/PlayStatistics.swift
import Foundation

/// When listening to something counts as having played it.
///
/// The rule is Last.fm's, and it is a sensible one for a play count too, so both use
/// this and cannot drift apart: half the track or four minutes, whichever comes first,
/// and nothing shorter than thirty seconds counts at all.
public enum PlayThreshold {
    public static let minimumTrackLength: Double = 30
    public static let cap: Double = 240

    public static func seconds(forDuration duration: Double) -> Double? {
        guard duration.isFinite, duration >= minimumTrackLength else { return nil }
        return min(duration / 2, cap)
    }
}

/// Fires once per track, the first time the playhead passes the threshold.
public struct PlayCountTicker {
    private var threshold: Double?
    private var fired = false

    public init() {}

    public mutating func startTrack(duration: Double) {
        threshold = PlayThreshold.seconds(forDuration: duration)
        fired = false
    }

    /// True exactly once per track. A seek backwards does not rearm it: a play is a
    /// play, not a lap counter.
    public mutating func position(_ seconds: Double) -> Bool {
        guard !fired, let threshold, seconds >= threshold else { return false }
        fired = true
        return true
    }
}
```

```swift
// Sources/KodaUI/AppModel.swift — three small edits

// 1. beside the queue internals:
    private var playTicker = PlayCountTicker()

// 2. at the end of `startCurrent(at:)` and in the `audio.state == .playing` branch of
//    `handleTrackFinished()`, once `currentTrack` is the new track:
    playTicker.startTrack(duration: track.duration)

// 3. in `tick()`, after `currentTime = audio.currentTime`:
    if playTicker.position(currentTime), let track = currentTrack {
        let store = self.store
        let id = track.id
        libraryQueue.async { try? store.recordPlay(trackID: id, at: Date()) }
        scrobbler?.trackPassedThreshold(track)     // wired in Task 24; nil until then
    }
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter PlayThresholdTests`   Expected: 5 tests, 0 failures. Leave the `scrobbler?` line out until Task 24 if `AppModel` has no such property yet.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(core): shared play threshold and per-track play ticker"`

---

### Task 13: The smart playlist rule model

**Files:**
- Create: `Sources/KodaCore/SmartPlaylist.swift`
- Test: `Tests/KodaTests/SmartPlaylistModelTests.swift`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `SmartField`, `SmartComparator`, `SmartValue`, `SmartRule`, `SmartMatch`, `SmartSort`, `SmartPlaylistDefinition` with `func validated() throws -> SmartPlaylistDefinition`, `SmartRuleError`.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/SmartPlaylistModelTests.swift
import XCTest
@testable import KodaCore

final class SmartPlaylistModelTests: XCTestCase {

    func testDefinitionSurvivesAJSONRoundTrip() throws {
        let definition = SmartPlaylistDefinition(
            match: .all,
            rules: [
                SmartRule(field: .artist, comparator: .isEqual, value: .text("Björk")),
                SmartRule(field: .addedAt, comparator: .inLastDays, value: .number(30)),
                SmartRule(field: .isLossless, comparator: .isTrue, value: .none)
            ],
            limit: 50, sort: .addedAt, ascending: false)

        let data = try JSONEncoder().encode(definition)
        let back = try JSONDecoder().decode(SmartPlaylistDefinition.self, from: data)
        XCTAssertEqual(back, definition)
    }

    func testEachFieldOffersOnlyTheComparatorsThatMakeSenseForIt() {
        XCTAssertTrue(SmartField.artist.allowedComparators.contains(.contains))
        XCTAssertFalse(SmartField.artist.allowedComparators.contains(.greaterThan))
        XCTAssertTrue(SmartField.playCount.allowedComparators.contains(.lessThan))
        XCTAssertFalse(SmartField.playCount.allowedComparators.contains(.contains))
        XCTAssertEqual(SmartField.isLossless.allowedComparators, [.isTrue, .isFalse])
        XCTAssertTrue(SmartField.lastPlayedAt.allowedComparators.contains(.notInLastDays))
    }

    func testValidationRejectsAMismatchedComparator() {
        let definition = SmartPlaylistDefinition(
            match: .all,
            rules: [SmartRule(field: .playCount, comparator: .contains, value: .text("3"))])
        XCTAssertThrowsError(try definition.validated()) { error in
            guard case SmartRuleError.comparatorNotAllowed = error else {
                return XCTFail("expected .comparatorNotAllowed, got \(error)")
            }
        }
    }

    func testValidationRejectsAnEmptyRuleSetAndAnEmptyTextValue() {
        XCTAssertThrowsError(try SmartPlaylistDefinition(match: .all, rules: []).validated())

        let blank = SmartPlaylistDefinition(
            match: .any,
            rules: [SmartRule(field: .album, comparator: .contains, value: .text("   "))])
        XCTAssertThrowsError(try blank.validated())
    }

    func testValidationPassesAWellFormedDefinitionUnchanged() throws {
        let definition = SmartPlaylistDefinition(
            match: .any,
            rules: [SmartRule(field: .rating, comparator: .greaterThan, value: .number(3))],
            limit: 25, sort: .browse, ascending: true)
        XCTAssertEqual(try definition.validated(), definition)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter SmartPlaylistModelTests`   Expected: FAIL with "cannot find 'SmartPlaylistDefinition' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/SmartPlaylist.swift
import Foundation

/// What a smart playlist rule can look at. Every case maps onto one column of the
/// tracks table, which is what keeps the whole feature one query rather than a filter
/// pass over the library in memory.
public enum SmartField: String, Codable, CaseIterable, Sendable {
    case title, artist, albumArtist, album, genre
    case year, rating, playCount, duration
    case lastPlayedAt, addedAt
    case codec, isLossless

    public var displayName: String {
        switch self {
        case .title: return "Title"
        case .artist: return "Artist"
        case .albumArtist: return "Album artist"
        case .album: return "Album"
        case .genre: return "Genre"
        case .year: return "Year"
        case .rating: return "Rating"
        case .playCount: return "Play count"
        case .duration: return "Length"
        case .lastPlayedAt: return "Last played"
        case .addedAt: return "Date added"
        case .codec: return "Format"
        case .isLossless: return "Lossless"
        }
    }

    public var allowedComparators: [SmartComparator] {
        switch self {
        case .title, .artist, .albumArtist, .album, .genre:
            return [.contains, .notContains, .isEqual, .isNotEqual, .beginsWith, .endsWith]
        case .year, .rating, .playCount, .duration:
            return [.isEqual, .isNotEqual, .greaterThan, .lessThan]
        case .lastPlayedAt, .addedAt:
            return [.inLastDays, .notInLastDays]
        case .codec:
            return [.isEqual, .isNotEqual]
        case .isLossless:
            return [.isTrue, .isFalse]
        }
    }
}

public enum SmartComparator: String, Codable, CaseIterable, Sendable {
    case contains, notContains, isEqual, isNotEqual, beginsWith, endsWith
    case greaterThan, lessThan
    case inLastDays, notInLastDays
    case isTrue, isFalse

    public var displayName: String {
        switch self {
        case .contains: return "contains"
        case .notContains: return "does not contain"
        case .isEqual: return "is"
        case .isNotEqual: return "is not"
        case .beginsWith: return "begins with"
        case .endsWith: return "ends with"
        case .greaterThan: return "is more than"
        case .lessThan: return "is less than"
        case .inLastDays: return "in the last (days)"
        case .notInLastDays: return "not in the last (days)"
        case .isTrue: return "is yes"
        case .isFalse: return "is no"
        }
    }

    public var needsValue: Bool {
        switch self {
        case .isTrue, .isFalse: return false
        default: return true
        }
    }
}

public enum SmartValue: Codable, Equatable, Sendable {
    case text(String)
    case number(Double)
    case none
}

public struct SmartRule: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var field: SmartField
    public var comparator: SmartComparator
    public var value: SmartValue

    public init(id: UUID = UUID(), field: SmartField,
                comparator: SmartComparator, value: SmartValue) {
        self.id = id; self.field = field; self.comparator = comparator; self.value = value
    }
}

public enum SmartMatch: String, Codable, CaseIterable, Sendable {
    case all, any
}

public enum SmartSort: String, Codable, CaseIterable, Sendable {
    case browse, title, artist, album, addedAt, lastPlayedAt, playCount, random
}

public struct SmartPlaylistDefinition: Codable, Equatable, Sendable {
    public var match: SmartMatch
    public var rules: [SmartRule]
    public var limit: Int?
    public var sort: SmartSort
    public var ascending: Bool

    public init(match: SmartMatch = .all, rules: [SmartRule] = [],
                limit: Int? = nil, sort: SmartSort = .browse, ascending: Bool = true) {
        self.match = match; self.rules = rules
        self.limit = limit; self.sort = sort; self.ascending = ascending
    }

    /// Checked before anything is stored or turned into SQL. A rule the builder cannot
    /// express must never reach the database as half a WHERE clause.
    public func validated() throws -> SmartPlaylistDefinition {
        guard !rules.isEmpty else { throw SmartRuleError.noRules }
        for rule in rules {
            guard rule.field.allowedComparators.contains(rule.comparator) else {
                throw SmartRuleError.comparatorNotAllowed(field: rule.field,
                                                          comparator: rule.comparator)
            }
            guard rule.comparator.needsValue else { continue }
            switch rule.value {
            case .text(let text):
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw SmartRuleError.emptyValue(field: rule.field)
                }
            case .number(let value):
                guard value.isFinite else { throw SmartRuleError.emptyValue(field: rule.field) }
            case .none:
                throw SmartRuleError.emptyValue(field: rule.field)
            }
        }
        if let limit { guard limit > 0 else { throw SmartRuleError.badLimit } }
        return self
    }
}

public enum SmartRuleError: Error, LocalizedError {
    case noRules
    case comparatorNotAllowed(field: SmartField, comparator: SmartComparator)
    case emptyValue(field: SmartField)
    case badLimit

    public var errorDescription: String? {
        switch self {
        case .noRules:
            return "A smart playlist needs at least one rule."
        case let .comparatorNotAllowed(field, comparator):
            return "\(field.displayName) cannot be compared with “\(comparator.displayName)”."
        case .emptyValue(let field):
            return "The \(field.displayName.lowercased()) rule needs a value."
        case .badLimit:
            return "The limit must be at least one track."
        }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter SmartPlaylistModelTests`   Expected: 5 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(core): smart playlist rule model"`

---

### Task 14: Rules to SQL

**Files:**
- Create: `Sources/KodaLibrary/SmartQueryBuilder.swift`
- Modify: `Sources/KodaLibrary/LibraryStore.swift` (`open()`, lines 56-75)
- Test: `Tests/KodaTests/SmartQueryBuilderTests.swift`

**Interfaces:**
- Consumes: `SmartPlaylistDefinition`, `SmartRule`, `SmartField`, `SmartComparator`, `SmartValue` (Task 13); `LibrarySchema.trackColumns` (existing); `kodaSearchFold(_:)` (existing, `Sources/KodaLibrary/LibrarySchema.swift` line 132).
- Produces: `enum SmartBinding: Equatable { case text(String); case number(Double) }`; `struct SmartQuery { let sql: String; let bindings: [SmartBinding] }`; `enum SmartQueryBuilder { static func build(_ definition: SmartPlaylistDefinition, now: Date) -> SmartQuery }`; the `koda_fold` SQL function registered on the connection.

Background: user text never goes into the SQL string. Every value is a bound parameter, so a track called `'; DROP TABLE tracks; --` is just a title. Text comparisons run through a `koda_fold` SQL function that reuses the very same folding as the search column, so "bjork" finds "Björk" in a rule exactly as it does in the search field. That function is a Swift callback invoked per row, which is fine for a rule evaluated on the library queue and would not be fine on the search path — the search column stays pre-folded precisely so it never needs this.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/SmartQueryBuilderTests.swift
import XCTest
@testable import KodaCore
@testable import KodaLibrary

final class SmartQueryBuilderTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testTextRulesFoldTheirValueAndBindItRatherThanInterpolatingIt() {
        let definition = SmartPlaylistDefinition(
            match: .all,
            rules: [SmartRule(field: .artist, comparator: .contains, value: .text("Björk"))])
        let query = SmartQueryBuilder.build(definition, now: now)

        XCTAssertTrue(query.sql.contains("instr(koda_fold(artist), ?1) > 0"))
        XCTAssertEqual(query.bindings, [.text("bjork")])
        XCTAssertFalse(query.sql.contains("Björk"), "no user text may reach the SQL string")
    }

    func testAllJoinsWithAndAndAnyJoinsWithOr() {
        let rules = [
            SmartRule(field: .album, comparator: .contains, value: .text("live")),
            SmartRule(field: .rating, comparator: .greaterThan, value: .number(3))
        ]
        XCTAssertTrue(SmartQueryBuilder.build(SmartPlaylistDefinition(match: .all, rules: rules),
                                              now: now).sql.contains(" AND "))
        XCTAssertTrue(SmartQueryBuilder.build(SmartPlaylistDefinition(match: .any, rules: rules),
                                              now: now).sql.contains(" OR "))
    }

    func testDateRulesBindACutoffAndNeverPlayedCountsAsNotInTheLastNDays() {
        let recent = SmartPlaylistDefinition(
            match: .all,
            rules: [SmartRule(field: .addedAt, comparator: .inLastDays, value: .number(30))])
        let query = SmartQueryBuilder.build(recent, now: now)
        XCTAssertEqual(query.bindings, [.number(now.timeIntervalSince1970 - 30 * 86_400)])

        let stale = SmartPlaylistDefinition(
            match: .all,
            rules: [SmartRule(field: .lastPlayedAt, comparator: .notInLastDays, value: .number(90))])
        XCTAssertTrue(SmartQueryBuilder.build(stale, now: now).sql
            .contains("last_played_at IS NULL"),
            "a track that was never played has not been played in the last 90 days")
    }

    func testLosslessNeedsNoBindingAndListsTheLosslessCodecs() {
        let definition = SmartPlaylistDefinition(
            match: .all,
            rules: [SmartRule(field: .isLossless, comparator: .isTrue, value: .none)])
        let query = SmartQueryBuilder.build(definition, now: now)
        XCTAssertTrue(query.bindings.isEmpty)
        XCTAssertTrue(query.sql.contains("'flac'"))
        XCTAssertTrue(query.sql.contains("'alac'"))
    }

    func testLimitAndSortAppearInThatOrder() {
        let definition = SmartPlaylistDefinition(
            match: .all,
            rules: [SmartRule(field: .playCount, comparator: .lessThan, value: .number(3))],
            limit: 25, sort: .addedAt, ascending: false)
        let query = SmartQueryBuilder.build(definition, now: now)
        let order = try? XCTUnwrap(query.sql.range(of: "ORDER BY added_at DESC"))
        XCTAssertNotNil(order)
        XCTAssertTrue(query.sql.hasSuffix("LIMIT 25"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter SmartQueryBuilderTests`   Expected: FAIL with "cannot find 'SmartQueryBuilder' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaLibrary/SmartQueryBuilder.swift
import Foundation
import KodaCore

public enum SmartBinding: Equatable {
    case text(String)
    case number(Double)
}

public struct SmartQuery: Equatable {
    public let sql: String
    public let bindings: [SmartBinding]
}

/// Turns a rule set into one parameterised SELECT.
///
/// Not one byte of what the user typed reaches the SQL string: every value is bound.
/// Text rules go through `koda_fold`, the same folding the search column is built with,
/// so "bjork" matches "Björk" in a rule exactly as it does in the search field.
enum SmartQueryBuilder {

    static func build(_ definition: SmartPlaylistDefinition, now: Date) -> SmartQuery {
        var bindings: [SmartBinding] = []
        var predicates: [String] = []

        for rule in definition.rules {
            if let predicate = predicate(for: rule, now: now, bindings: &bindings) {
                predicates.append(predicate)
            }
        }

        // No expressible rule at all would otherwise mean "the entire library", which is
        // the opposite of what an empty rule set should produce.
        let whereClause = predicates.isEmpty
            ? "0"
            : predicates.joined(separator: definition.match == .all ? " AND " : " OR ")

        var sql = """
        SELECT \(LibrarySchema.trackColumns) FROM tracks
        WHERE \(whereClause)
        ORDER BY \(orderBy(definition))
        """
        if let limit = definition.limit, limit > 0 {
            sql += "\nLIMIT \(limit)"
        }
        return SmartQuery(sql: sql, bindings: bindings)
    }

    private static func orderBy(_ definition: SmartPlaylistDefinition) -> String {
        let direction = definition.ascending ? "ASC" : "DESC"
        switch definition.sort {
        case .browse:
            return "sort_artist \(direction), sort_album \(direction), "
                 + "disc_number \(direction), track_number \(direction), sort_title \(direction)"
        case .title: return "sort_title \(direction)"
        case .artist: return "sort_artist \(direction)"
        case .album: return "sort_album \(direction)"
        case .addedAt: return "added_at \(direction)"
        case .lastPlayedAt: return "last_played_at \(direction)"
        case .playCount: return "play_count \(direction)"
        case .random: return "RANDOM()"
        }
    }

    private static func column(_ field: SmartField) -> String {
        switch field {
        case .title: return "title"
        case .artist: return "artist"
        case .albumArtist: return "album_artist"
        case .album: return "album"
        case .genre: return "IFNULL(genre, '')"
        case .year: return "IFNULL(year, 0)"
        case .rating: return "IFNULL(rating, 0)"
        case .playCount: return "play_count"
        case .duration: return "duration"
        case .lastPlayedAt: return "last_played_at"
        case .addedAt: return "added_at"
        case .codec: return "codec"
        case .isLossless: return "codec"
        }
    }

    private static func predicate(for rule: SmartRule, now: Date,
                                  bindings: inout [SmartBinding]) -> String? {
        let column = column(rule.field)

        func bindText(_ value: String) -> String {
            bindings.append(.text(kodaSearchFold(value)))
            return "?\(bindings.count)"
        }
        func bindNumber(_ value: Double) -> String {
            bindings.append(.number(value))
            return "?\(bindings.count)"
        }

        switch rule.comparator {
        case .isTrue, .isFalse:
            guard rule.field == .isLossless else { return nil }
            let list = "codec IN ('flac', 'alac', 'wav', 'aiff')"
            return rule.comparator == .isTrue ? list : "NOT (\(list))"

        case .contains, .notContains, .beginsWith, .endsWith:
            guard case .text(let text) = rule.value else { return nil }
            switch rule.comparator {
            case .contains: return "instr(koda_fold(\(column)), \(bindText(text))) > 0"
            case .notContains: return "instr(koda_fold(\(column)), \(bindText(text))) = 0"
            case .beginsWith: return "instr(koda_fold(\(column)), \(bindText(text))) = 1"
            default:
                // Bound twice on purpose: the length of the needle is needed as well as
                // the needle itself, and binding it twice keeps the value out of the SQL.
                let first = bindText(text)
                let second = bindText(text)
                return "substr(koda_fold(\(column)), -length(\(first))) = \(second)"
            }

        case .isEqual, .isNotEqual:
            switch rule.value {
            case .text(let text):
                let operatorText = rule.comparator == .isEqual ? "=" : "<>"
                // codec is already a lower-case token, so it compares directly.
                if rule.field == .codec {
                    bindings.append(.text(text.lowercased()))
                    return "\(column) \(operatorText) ?\(bindings.count)"
                }
                return "koda_fold(\(column)) \(operatorText) \(bindText(text))"
            case .number(let value):
                let operatorText = rule.comparator == .isEqual ? "=" : "<>"
                return "\(column) \(operatorText) \(bindNumber(value))"
            case .none:
                return nil
            }

        case .greaterThan, .lessThan:
            guard case .number(let value) = rule.value else { return nil }
            let operatorText = rule.comparator == .greaterThan ? ">" : "<"
            return "\(column) \(operatorText) \(bindNumber(value))"

        case .inLastDays:
            guard case .number(let days) = rule.value else { return nil }
            let cutoff = now.timeIntervalSince1970 - days * 86_400
            return "\(column) >= \(bindNumber(cutoff))"

        case .notInLastDays:
            guard case .number(let days) = rule.value else { return nil }
            let cutoff = now.timeIntervalSince1970 - days * 86_400
            // NULL is not "recently", it is "never", so it belongs in this half.
            return "(\(column) IS NULL OR \(column) < \(bindNumber(cutoff)))"
        }
    }
}
```

```swift
// Sources/KodaLibrary/LibraryStore.swift — inside open(), in config.prepareDatabase

        // Smart playlist text rules fold through this, so a rule matches the same way
        // the search field does. It is a Swift callback per row, which is why the search
        // path uses the pre-folded search_text column instead and never calls it.
        let fold = DatabaseFunction("koda_fold", argumentCount: 1, pure: true) { values in
            guard let text = String.fromDatabaseValue(values[0]) else { return nil }
            return kodaSearchFold(text)
        }
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
            try db.execute(sql: "PRAGMA cache_size = -20000")
            try db.execute(sql: "PRAGMA temp_store = MEMORY")
            db.add(function: fold)
        }
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter SmartQueryBuilderTests`   Expected: 5 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(library): smart playlist rules to parameterised SQL"`

---

### Task 15: Store and evaluate smart playlists

**Files:**
- Create: `Sources/KodaLibrary/SmartPlaylistStore.swift`
- Modify: `Sources/KodaLibrary/LibrarySchema.swift` (migrator)
- Modify: `Sources/KodaCore/Contracts.swift` (`LibraryStoring`)
- Test: `Tests/KodaTests/SmartPlaylistStoreTests.swift`

**Interfaces:**
- Consumes: `SmartPlaylistDefinition` (Task 13); `SmartQueryBuilder.build(_:now:)`, `SmartBinding` (Task 14); the Plan 1 `playlists` table.
- Produces: `LibraryStoring.createSmartPlaylist(name:definition:) throws -> Int64`, `updateSmartPlaylist(id:name:definition:) throws`, `smartDefinition(playlistID:) throws -> SmartPlaylistDefinition?`, `tracks(matching:now:) throws -> [Track]`.

Before writing any code, confirm Plan 1's spelling:

```
sqlite3 "$HOME/Library/Application Support/co.sistercreatives.koda/library.sqlite" ".schema playlists"
```

If the table or its columns are named differently, rename mechanically throughout this task. Smart playlists live on the same table as ordinary ones so the sidebar, the delete path and the rename path stay single implementations.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/SmartPlaylistStoreTests.swift
import XCTest
@testable import KodaCore
@testable import KodaLibrary

final class SmartPlaylistStoreTests: XCTestCase {

    private var directory: URL!
    private var store: LibraryStore!
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-smart-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = LibraryStore(fileURL: directory.appendingPathComponent("library.sqlite"))
        try store.open()
        try seed()
    }

    override func tearDownWithError() throws {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    private func seed() throws {
        func add(_ title: String, artist: String, codec: Codec, plays: Int, rating: Int?) throws {
            var metadata = RawMetadata()
            metadata.title = title
            metadata.artist = artist
            metadata.albumArtist = artist
            metadata.album = "Album of \(artist)"
            metadata.duration = 300
            metadata.codec = codec
            let track = try store.upsert(url: URL(fileURLWithPath: "/music/\(title).\(codec.rawValue)"),
                                         metadata: metadata, artworkKey: nil, fileSize: 1,
                                         modifiedAt: now, fileID: nil)
            for _ in 0..<plays { try store.recordPlay(trackID: track.id, at: now) }
            if let rating { try store.setRating(trackID: track.id, rating: rating) }
        }
        try add("Joga", artist: "Björk", codec: .flac, plays: 9, rating: 5)
        try add("Unravel", artist: "Björk", codec: .mp3, plays: 1, rating: 3)
        try add("Teardrop", artist: "Massive Attack", codec: .flac, plays: 0, rating: nil)
    }

    func testAnAndRuleSetNarrowsAndFoldsDiacritics() throws {
        let definition = SmartPlaylistDefinition(
            match: .all,
            rules: [
                SmartRule(field: .artist, comparator: .isEqual, value: .text("bjork")),
                SmartRule(field: .isLossless, comparator: .isTrue, value: .none)
            ])
        let tracks = try store.tracks(matching: definition, now: now)
        XCTAssertEqual(tracks.map(\.title), ["Joga"])
    }

    func testAnOrRuleSetWidens() throws {
        let definition = SmartPlaylistDefinition(
            match: .any,
            rules: [
                SmartRule(field: .playCount, comparator: .greaterThan, value: .number(5)),
                SmartRule(field: .artist, comparator: .contains, value: .text("massive"))
            ])
        XCTAssertEqual(Set(try store.tracks(matching: definition, now: now).map(\.title)),
                       ["Joga", "Teardrop"])
    }

    func testNeverPlayedTracksMatchNotPlayedInTheLastNDays() throws {
        let definition = SmartPlaylistDefinition(
            match: .all,
            rules: [SmartRule(field: .lastPlayedAt, comparator: .notInLastDays, value: .number(7))])
        XCTAssertEqual(try store.tracks(matching: definition, now: now).map(\.title), ["Teardrop"])
    }

    func testDefinitionSurvivesBeingStoredAndRead() throws {
        let definition = SmartPlaylistDefinition(
            match: .any,
            rules: [SmartRule(field: .rating, comparator: .greaterThan, value: .number(4))],
            limit: 10, sort: .playCount, ascending: false)

        let id = try store.createSmartPlaylist(name: "Favourites", definition: definition)
        XCTAssertEqual(try store.smartDefinition(playlistID: id), definition)

        var updated = definition
        updated.limit = 20
        try store.updateSmartPlaylist(id: id, name: "Top rated", definition: updated)
        XCTAssertEqual(try store.smartDefinition(playlistID: id)?.limit, 20)
    }

    func testAnOrdinaryPlaylistHasNoSmartDefinition() throws {
        let id = try store.createSmartPlaylist(name: "Smart", definition:
            SmartPlaylistDefinition(match: .all,
                                    rules: [SmartRule(field: .playCount,
                                                      comparator: .greaterThan,
                                                      value: .number(0))]))
        XCTAssertNotNil(try store.smartDefinition(playlistID: id))
        XCTAssertNil(try store.smartDefinition(playlistID: id + 9_999))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter SmartPlaylistStoreTests`   Expected: FAIL with "value of type 'LibraryStore' has no member 'createSmartPlaylist'"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaLibrary/LibrarySchema.swift — register after v4_play_stats

        migrator.registerMigration("v5_smart_playlists") { db in
            // Smart playlists are ordinary playlists with rules attached, so the sidebar,
            // rename and delete paths stay one implementation instead of two.
            try db.execute(sql: """
            ALTER TABLE playlists ADD COLUMN is_smart INTEGER NOT NULL DEFAULT 0;
            ALTER TABLE playlists ADD COLUMN rules_json TEXT;
            """)
        }
```

```swift
// Sources/KodaLibrary/SmartPlaylistStore.swift
import Foundation
import GRDB
import KodaCore

public extension LibraryStore {

    @discardableResult
    func createSmartPlaylist(name: String, definition: SmartPlaylistDefinition) throws -> Int64 {
        let json = try Self.encode(definition)
        return try writeReturningID("""
        INSERT INTO playlists (name, is_smart, rules_json) VALUES (?1, 1, ?2) RETURNING id
        """, name: name, json: json)
    }

    func updateSmartPlaylist(id: Int64, name: String,
                             definition: SmartPlaylistDefinition) throws {
        let json = try Self.encode(definition)
        try withStatement("UPDATE playlists SET name = ?2, rules_json = ?3 WHERE id = ?1") { st in
            st.bind(1, int: id)
            st.bind(2, text: name)
            st.bind(3, text: json)
            try st.run()
        }
    }

    func smartDefinition(playlistID: Int64) throws -> SmartPlaylistDefinition? {
        var json: String?
        try withStatement("SELECT rules_json FROM playlists WHERE id = ?1 AND is_smart = 1",
                          reading: true) { st in
            st.bind(1, int: playlistID)
            if try st.step() { json = st.textOrNil(0) }
        }
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try JSONDecoder().decode(SmartPlaylistDefinition.self, from: data)
    }

    /// Evaluate a rule set against the library. Nothing is cached: a smart playlist is a
    /// query, and re-running it is how it stays live as tags, plays and ratings change.
    func tracks(matching definition: SmartPlaylistDefinition, now: Date = Date()) throws -> [Track] {
        let query = SmartQueryBuilder.build(definition, now: now)
        var out: [Track] = []
        try withStatement(query.sql, reading: true) { st in
            for (index, binding) in query.bindings.enumerated() {
                switch binding {
                case .text(let text): st.bind(Int32(index + 1), text: text)
                case .number(let value): st.bind(Int32(index + 1), double: value)
                }
            }
            while try st.step() { out.append(Self.decodeTrack(st)) }
        }
        return out
    }

    private static func encode(_ definition: SmartPlaylistDefinition) throws -> String {
        let validated = try definition.validated()
        let data = try JSONEncoder().encode(validated)
        return String(decoding: data, as: UTF8.self)
    }
}

// `withStatement`, `writeReturningID` and `decodeTrack` are small internal helpers added
// to LibraryStore alongside the existing `statement(_:_:)` plumbing: they open a
// read or write block, fetch the cached prepared statement, run the body and reset.
// `decodeTrack` changes from `private static` to `static` so this file can use it.
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter SmartPlaylistStoreTests`   Expected: 5 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(library): persist and evaluate smart playlists"`

---

### Task 16: Rule editor and live updating

**Files:**
- Create: `Sources/KodaUI/Views/SmartPlaylistEditor.swift`
- Modify: `Sources/KodaUI/AppModel.swift`
- Modify: `Sources/KodaUI/Views/SidebarView.swift` (`SidebarPlaylist`, lines 6-10; the playlists section, lines 72-88)
- Modify: `Sources/KodaUI/Views/Navigator.swift` (`Route`, lines 6-13)
- Modify: `Sources/KodaUI/Views/RootView.swift` (`content`, lines 94-122)
- Test: `Tests/KodaTests/SmartPlaylistDraftTests.swift`

**Interfaces:**
- Consumes: `SmartPlaylistDefinition`, `SmartRule`, `SmartRuleError` (Task 13); `LibraryStore.tracks(matching:now:)`, `createSmartPlaylist`, `updateSmartPlaylist`, `smartDefinition` (Task 15).
- Produces: `SmartPlaylistDraft` in `Sources/KodaCore/SmartPlaylist.swift`; `AppModel.smartTracks(playlistID:)`, `AppModel.saveSmartPlaylist(id:name:definition:)`, `AppModel.libraryVersion`; `Route.smartPlaylist(Int64)`.

Background on "live updating": a smart playlist is a query, not a stored list, so it is live by construction. What it needs is a reason to re-run. `AppModel.libraryVersion` is bumped on every library reload, tag edit and recorded play, and the view re-evaluates when it changes. That is a small counter rather than a database observation, which keeps the whole feature off the GRDB observation machinery.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/SmartPlaylistDraftTests.swift
import XCTest
@testable import KodaCore

final class SmartPlaylistDraftTests: XCTestCase {

    func testANewDraftStartsWithOneUsableRule() {
        let draft = SmartPlaylistDraft()
        XCTAssertEqual(draft.definition.rules.count, 1)
        XCTAssertNoThrow(try draft.definition.rules[0].field
            .allowedComparators.contains(draft.definition.rules[0].comparator)
            ? () : { throw SmartRuleError.noRules }())
    }

    func testChangingAFieldRepairsAComparatorThatNoLongerApplies() {
        var draft = SmartPlaylistDraft()
        draft.setField(.artist, forRuleAt: 0)
        draft.setComparator(.contains, forRuleAt: 0)

        draft.setField(.playCount, forRuleAt: 0)
        XCTAssertTrue(SmartField.playCount.allowedComparators
            .contains(draft.definition.rules[0].comparator),
            "a comparator that no longer applies must be replaced, not left invalid")
    }

    func testRemovingTheLastRuleIsRefusedSoTheDraftStaysValid() {
        var draft = SmartPlaylistDraft()
        draft.removeRule(at: 0)
        XCTAssertEqual(draft.definition.rules.count, 1)
    }

    func testValidationErrorSurfacesAsAReadableMessage() {
        var draft = SmartPlaylistDraft()
        draft.setField(.album, forRuleAt: 0)
        draft.setComparator(.contains, forRuleAt: 0)
        draft.setText("", forRuleAt: 0)
        XCTAssertEqual(draft.validationMessage, "The album rule needs a value.")

        draft.setText("live", forRuleAt: 0)
        XCTAssertNil(draft.validationMessage)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter SmartPlaylistDraftTests`   Expected: FAIL with "cannot find 'SmartPlaylistDraft' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/SmartPlaylist.swift — append

/// The editor's working copy. Keeps itself valid as the user changes fields, so the
/// Save button is never the first thing to notice a nonsense rule.
public struct SmartPlaylistDraft: Equatable, Sendable {
    public var name: String
    public var definition: SmartPlaylistDefinition

    public init(name: String = "New smart playlist",
                definition: SmartPlaylistDefinition = SmartPlaylistDefinition(
                    match: .all,
                    rules: [SmartRule(field: .artist, comparator: .contains, value: .text(""))])) {
        self.name = name
        self.definition = definition
    }

    public mutating func setField(_ field: SmartField, forRuleAt index: Int) {
        guard definition.rules.indices.contains(index) else { return }
        definition.rules[index].field = field
        // A comparator that does not apply to the new field would be stored and then
        // silently dropped by the query builder, so it is repaired here instead.
        if !field.allowedComparators.contains(definition.rules[index].comparator) {
            definition.rules[index].comparator = field.allowedComparators.first ?? .isEqual
        }
        switch definition.rules[index].comparator {
        case .isTrue, .isFalse: definition.rules[index].value = .none
        case .greaterThan, .lessThan, .inLastDays, .notInLastDays:
            if case .text = definition.rules[index].value { definition.rules[index].value = .number(0) }
        default:
            if case .number = definition.rules[index].value { definition.rules[index].value = .text("") }
        }
    }

    public mutating func setComparator(_ comparator: SmartComparator, forRuleAt index: Int) {
        guard definition.rules.indices.contains(index),
              definition.rules[index].field.allowedComparators.contains(comparator) else { return }
        definition.rules[index].comparator = comparator
        if !comparator.needsValue { definition.rules[index].value = .none }
    }

    public mutating func setText(_ text: String, forRuleAt index: Int) {
        guard definition.rules.indices.contains(index) else { return }
        definition.rules[index].value = .text(text)
    }

    public mutating func setNumber(_ value: Double, forRuleAt index: Int) {
        guard definition.rules.indices.contains(index) else { return }
        definition.rules[index].value = .number(value)
    }

    public mutating func addRule() {
        definition.rules.append(SmartRule(field: .artist, comparator: .contains, value: .text("")))
    }

    /// The last rule is never removed: a rule set with nothing in it selects nothing,
    /// which reads as a bug rather than as an empty playlist.
    public mutating func removeRule(at index: Int) {
        guard definition.rules.count > 1, definition.rules.indices.contains(index) else { return }
        definition.rules.remove(at: index)
    }

    public var validationMessage: String? {
        do { _ = try definition.validated(); return nil }
        catch { return (error as? LocalizedError)?.errorDescription ?? "That rule is not valid." }
    }
}
```

```swift
// Sources/KodaUI/Views/SmartPlaylistEditor.swift
import SwiftUI
import KodaCore

/// One row per rule: field, comparator, value. Restrained on purpose — this is a form,
/// not a feature tour.
struct SmartPlaylistEditor: View {
    @EnvironmentObject private var model: AppModel
    let existingID: Int64?
    let dismiss: () -> Void

    @State private var draft = SmartPlaylistDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(existingID == nil ? "New smart playlist" : "Edit smart playlist")
                .font(.kodaSubhead)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 14)

            Hairline()

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    TextField("Name", text: $draft.name)
                        .textFieldStyle(.plain)
                        .font(.kodaBody)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: Theme.cornerSmall).fill(Theme.control))

                    Picker("", selection: $draft.definition.match) {
                        Text("Match all rules").tag(SmartMatch.all)
                        Text("Match any rule").tag(SmartMatch.any)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)

                    ForEach(Array(draft.definition.rules.enumerated()), id: \.element.id) { index, rule in
                        ruleRow(index: index, rule: rule)
                    }

                    TextButton("Add rule") { draft.addRule() }

                    if let message = draft.validationMessage {
                        Text(message)
                            .font(.kodaSmall)
                            .foregroundStyle(Theme.warning)
                    }
                }
                .padding(Theme.gutter)
            }

            Hairline()

            HStack {
                Spacer()
                TextButton("Cancel", action: dismiss)
                PillButton(title: "Save", prominent: true) {
                    guard draft.validationMessage == nil else { return }
                    let payload = draft
                    dismiss()
                    Task { await model.saveSmartPlaylist(id: existingID, name: payload.name,
                                                         definition: payload.definition) }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .frame(height: 52)
        }
        .frame(width: 480, height: 460)
        .background(Theme.elevated)
        .task {
            if let existingID, let loaded = await model.smartDefinition(playlistID: existingID) {
                draft = SmartPlaylistDraft(name: loaded.name, definition: loaded.definition)
            }
        }
    }

    @ViewBuilder
    private func ruleRow(index: Int, rule: SmartRule) -> some View {
        HStack(spacing: Theme.gapTight) {
            Picker("", selection: Binding(get: { rule.field },
                                          set: { draft.setField($0, forRuleAt: index) })) {
                ForEach(SmartField.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .frame(width: 130)

            Picker("", selection: Binding(get: { rule.comparator },
                                          set: { draft.setComparator($0, forRuleAt: index) })) {
                ForEach(rule.field.allowedComparators, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .frame(width: 150)

            if rule.comparator.needsValue {
                TextField("", text: Binding(
                    get: {
                        switch rule.value {
                        case .text(let text): return text
                        case .number(let value): return String(Int(value))
                        case .none: return ""
                        }
                    },
                    set: { typed in
                        switch rule.value {
                        case .number: draft.setNumber(Double(typed) ?? 0, forRuleAt: index)
                        default: draft.setText(typed, forRuleAt: index)
                        }
                    }))
                    .textFieldStyle(.plain)
                    .font(.kodaBody)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: Theme.cornerSmall).fill(Theme.control))
            }

            IconButton(symbol: "minus", size: 10, help: "Remove rule") {
                draft.removeRule(at: index)
            }
        }
    }
}
```

```swift
// Sources/KodaUI/AppModel.swift — smart playlist support

// 1. published state:
    @Published public private(set) var smartPlaylists: [SidebarPlaylist] = []
    /// Bumped on every library reload, tag edit and recorded play. A smart playlist view
    /// re-evaluates its query when this changes, which is what makes it live.
    @Published public private(set) var libraryVersion: Int = 0

// 2. in reloadLibrary(), after the snapshot is applied:
    libraryVersion &+= 1

// 3. evaluation and saving, both off the main actor:
    public func smartTracks(playlistID: Int64) async -> [Track] {
        let store = self.store
        let result: Result<[Track], Error> = await onLibraryQueue {
            guard let definition = try (store as? LibraryStore)?.smartDefinition(playlistID: playlistID)
            else { return [] }
            return try (store as? LibraryStore)?.tracks(matching: definition, now: Date()) ?? []
        }
        switch result {
        case .success(let tracks): return tracks
        case .failure(let error): report(error, doing: "work out that playlist"); return []
        }
    }

    public func saveSmartPlaylist(id: Int64?, name: String,
                                  definition: SmartPlaylistDefinition) async { … }
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter SmartPlaylistDraftTests` (4 tests, 0 failures), then `bash build-app.sh`, run the app, create a smart playlist "Lossless favourites" (rating is more than 3, lossless is yes), play a track past half way and confirm the playlist updates without a relaunch.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(ui): smart playlist rule editor with live evaluation"`

---

## Group C — Equaliser

### Task 17: EQ settings and presets

**Files:**
- Create: `Sources/KodaCore/EQSettings.swift`
- Test: `Tests/KodaTests/EQSettingsTests.swift`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `EQSettings` (`enabled`, `preampDB`, `gainsDB`, `presetName`, `static let frequencies: [Double]`, `static let flat`, `func clamped() -> EQSettings`, `var clippingRisk: Bool`, `static let presets: [EQPreset]`), `EQPreset`.

Background: gains are clamped to ±12 dB and the preamp to ±12 dB before they ever reach an audio unit, because ReplayGain is already multiplied into the PCM upstream and a wild EQ boost on top of a hot master is how a graph clips. `clippingRisk` exists so the panel can say so out loud rather than letting the user find out by ear.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/EQSettingsTests.swift
import XCTest
@testable import KodaCore

final class EQSettingsTests: XCTestCase {

    func testTenBandsOnTheStandardOctaveCentres() {
        XCTAssertEqual(EQSettings.frequencies,
                       [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000])
        XCTAssertEqual(EQSettings.flat.gainsDB.count, 10)
        XCTAssertTrue(EQSettings.flat.gainsDB.allSatisfy { $0 == 0 })
        XCTAssertFalse(EQSettings.flat.enabled, "the equaliser is off until it is asked for")
    }

    func testClampingBoundsTheGainsThePreampAndTheBandCount() {
        var settings = EQSettings.flat
        settings.gainsDB = [40, -40, 0]
        settings.preampDB = 99

        let clamped = settings.clamped()
        XCTAssertEqual(clamped.gainsDB.count, 10, "a short array must be padded, not trusted")
        XCTAssertEqual(clamped.gainsDB[0], 12)
        XCTAssertEqual(clamped.gainsDB[1], -12)
        XCTAssertEqual(clamped.preampDB, 12)
    }

    func testClippingRiskIsFlaggedWhenBoostAndPreampAddUpAboveUnity() {
        var settings = EQSettings.flat
        settings.enabled = true
        settings.gainsDB[3] = 6
        XCTAssertTrue(settings.clippingRisk)

        settings.preampDB = -6
        XCTAssertFalse(settings.clippingRisk)
    }

    func testEveryPresetHasTenBandsWithinRange() {
        XCTAssertFalse(EQSettings.presets.isEmpty)
        for preset in EQSettings.presets {
            XCTAssertEqual(preset.gainsDB.count, 10, "\(preset.name) has the wrong band count")
            XCTAssertTrue(preset.gainsDB.allSatisfy { abs($0) <= 12 }, "\(preset.name) is out of range")
        }
        XCTAssertEqual(EQSettings.presets.first?.name, "Flat")
    }

    func testSettingsSurviveAJSONRoundTrip() throws {
        var settings = EQSettings.flat
        settings.enabled = true
        settings.presetName = "Bass boost"
        settings.gainsDB[0] = 5.5
        let back = try JSONDecoder().decode(EQSettings.self,
                                            from: try JSONEncoder().encode(settings))
        XCTAssertEqual(back, settings)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter EQSettingsTests`   Expected: FAIL with "cannot find 'EQSettings' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/EQSettings.swift
import Foundation

public struct EQPreset: Equatable, Sendable {
    public let name: String
    public let gainsDB: [Double]

    public init(name: String, gainsDB: [Double]) {
        self.name = name
        self.gainsDB = gainsDB
    }
}

/// A ten band graphic equaliser, expressed in dB and nothing else.
///
/// Bounded hard at ±12 dB. ReplayGain is already multiplied into the samples before
/// they reach the graph, so an unbounded boost on top of a loud master clips, and the
/// clipping happens in the render callback where nothing can apologise for it.
public struct EQSettings: Codable, Equatable, Sendable {

    /// ISO octave centres. Ten bands is the familiar shape and it is enough: a
    /// thirty-one band display looks impressive and moves nothing an ear can follow.
    public static let frequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    public static let range: ClosedRange<Double> = -12...12

    public var enabled: Bool
    public var preampDB: Double
    public var gainsDB: [Double]
    /// The preset the gains came from, so the panel can show it until a slider moves.
    public var presetName: String?

    public init(enabled: Bool = false, preampDB: Double = 0,
                gainsDB: [Double] = Array(repeating: 0, count: 10),
                presetName: String? = "Flat") {
        self.enabled = enabled
        self.preampDB = preampDB
        self.gainsDB = gainsDB
        self.presetName = presetName
    }

    public static let flat = EQSettings()

    public func clamped() -> EQSettings {
        var out = self
        var gains = gainsDB.map { $0.isFinite ? min(max($0, Self.range.lowerBound), Self.range.upperBound) : 0 }
        // Never trust the array's length: it arrives from JSON on disk and a short one
        // would walk off the end of the audio unit's band list.
        if gains.count < Self.frequencies.count {
            gains.append(contentsOf: Array(repeating: 0, count: Self.frequencies.count - gains.count))
        }
        out.gainsDB = Array(gains.prefix(Self.frequencies.count))
        out.preampDB = preampDB.isFinite
            ? min(max(preampDB, Self.range.lowerBound), Self.range.upperBound) : 0
        return out
    }

    /// True when the loudest band plus the preamp adds gain overall. The panel says so;
    /// it does not silently pull the preamp down behind the user's back.
    public var clippingRisk: Bool {
        guard enabled else { return false }
        return preampDB + (gainsDB.max() ?? 0) > 0
    }

    public static let presets: [EQPreset] = [
        EQPreset(name: "Flat", gainsDB: Array(repeating: 0, count: 10)),
        EQPreset(name: "Bass boost", gainsDB: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        EQPreset(name: "Bass reduce", gainsDB: [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        EQPreset(name: "Treble boost", gainsDB: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        EQPreset(name: "Treble reduce", gainsDB: [0, 0, 0, 0, 0, -1, -2, -4, -5, -6]),
        EQPreset(name: "Vocal", gainsDB: [-2, -2, 0, 2, 4, 4, 3, 1, 0, -1]),
        EQPreset(name: "Acoustic", gainsDB: [3, 2, 1, 0, 1, 1, 2, 3, 3, 2]),
        EQPreset(name: "Late night", gainsDB: [-4, -3, -1, 1, 3, 3, 2, 1, 0, -1])
    ]
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter EQSettingsTests`   Expected: 5 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(core): ten band equaliser settings and presets"`

---

### Task 18: Put the EQ in the graph without touching the graph again

**Files:**
- Modify: `Sources/KodaAudio/AudioEngine.swift` (anchors: `public init(renderSampleRate: Double? = nil) {`, `let player = AVAudioPlayerNode()`, and `private func rebuildGraph(atRate rate: Double) {` which Plan 1's Task 25 added)
- Modify: `Sources/KodaCore/Contracts.swift` (add `AudioEqualising` after `AudioPlaying`)
- Test: `Tests/KodaTests/EQGraphTests.swift`

**Interfaces:**
- Consumes: `EQSettings` (Task 17).
- Produces: `public protocol AudioEqualising: AnyObject { var equaliserBandFrequencies: [Double] { get }; func applyEqualiser(_ settings: EQSettings) }`; `AudioEngine.eq`, `AudioEngine.applyEqualiser(_:)`, `AudioEngine.waitForPendingAudioWork()`, `AudioEngine.rebuildGraphForTesting(atRate:)`.

Background, and this is the part that must not be improvised:

- The graph is `player → eq → mainMixer → outputNode`, all connected with the one pinned `renderFormat` (Float32, non-interleaved, stereo), **in `init` and in exactly one other place**: Plan 1's `rebuildGraph(atRate:)`, which is Step 3b below and is reached only when the user has switched on "follow each track's sample rate", only between tracks, and only while the engine is stopped. `AVAudioUnitEQ` is attached whether or not the equaliser is ever switched on.
- Turning the equaliser on and off sets `eq.bypass`. It never calls `engine.connect`, `engine.disconnectNodeOutput` or `engine.stop`. Reconfiguring the graph mid-stream costs 2.36 ms during which nothing renders, which is an unconditional dropout, and it would throw away the scheduled buffers that make the join sample-exact.
- `AVAudioUnitEQ`'s bands default to `bypass = true`. Every band is switched on and given its centre frequency in `init`; the "off" state is the node-level bypass plus zero gains, not per-band bypass toggling.
- `globalGain` on the unit is the preamp. It is clamped by `EQSettings.clamped()` before it gets here.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/EQGraphTests.swift
import XCTest
import AVFoundation
@testable import KodaAudio
@testable import KodaCore

final class EQGraphTests: XCTestCase {

    func testTheEqualiserSitsBetweenThePlayerAndTheMixerAtThePinnedFormat() {
        let engine = AudioEngine(renderSampleRate: 44_100)

        XCTAssertEqual(engine.equaliserBandFrequencies, EQSettings.frequencies)
        XCTAssertEqual(engine.eq.bands.count, 10)
        XCTAssertTrue(engine.eq.bypass, "the equaliser starts bypassed and costs nothing")

        let playerOutput = engine.engine.outputConnectionPoints(for: engine.player, outputBus: 0)
        XCTAssertEqual(playerOutput.first?.node as? AVAudioUnitEQ, engine.eq)

        let eqOutput = engine.engine.outputConnectionPoints(for: engine.eq, outputBus: 0)
        XCTAssertEqual(eqOutput.first?.node, engine.engine.mainMixerNode)

        XCTAssertEqual(engine.eq.inputFormat(forBus: 0).sampleRate, 44_100)
        XCTAssertEqual(engine.eq.outputFormat(forBus: 0).sampleRate, 44_100)
        XCTAssertFalse(engine.eq.inputFormat(forBus: 0).isInterleaved)
    }

    func testEveryBandIsLiveAndCentredWhereTheSettingsSayItIs() {
        let engine = AudioEngine(renderSampleRate: 44_100)
        for (index, band) in engine.eq.bands.enumerated() {
            XCTAssertFalse(band.bypass, "band \(index) must be live; the node-level bypass is the off switch")
            XCTAssertEqual(Double(band.frequency), EQSettings.frequencies[index], accuracy: 0.5)
            XCTAssertEqual(band.filterType, .parametric)
        }
    }

    func testApplyingSettingsMovesGainsAndBypassButNeverTheConnections() {
        let engine = AudioEngine(renderSampleRate: 44_100)

        var settings = EQSettings.flat
        settings.enabled = true
        settings.preampDB = -3
        settings.gainsDB[6] = 40                       // deliberately out of range
        engine.applyEqualiser(settings)
        engine.waitForPendingAudioWork()

        XCTAssertFalse(engine.eq.bypass)
        XCTAssertEqual(engine.eq.bands[6].gain, 12, accuracy: 0.001, "gains must arrive clamped")
        XCTAssertEqual(engine.eq.globalGain, -3, accuracy: 0.001)

        settings.enabled = false
        engine.applyEqualiser(settings)
        engine.waitForPendingAudioWork()
        XCTAssertTrue(engine.eq.bypass)
        XCTAssertEqual(engine.eq.globalGain, 0, accuracy: 0.001,
                       "a bypassed equaliser must not leave a preamp behind")

        // The connections are still exactly what init made them.
        XCTAssertEqual(engine.engine.outputConnectionPoints(for: engine.player, outputBus: 0)
            .first?.node as? AVAudioUnitEQ, engine.eq)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter EQGraphTests`   Expected: FAIL with "value of type 'AudioEngine' has no member 'eq'"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/Contracts.swift — after AudioPlaying

/// Optional capability an audio engine may offer. Kept off `AudioPlaying` so the
/// transport contract stays the small thing it is, and so a player without an
/// equaliser is still a legal implementation.
public protocol AudioEqualising: AnyObject {
    var equaliserBandFrequencies: [Double] { get }
    func applyEqualiser(_ settings: EQSettings)
}
```

```swift
// Sources/KodaAudio/AudioEngine.swift

// 1. beside `let player = AVAudioPlayerNode()`:
    /// Attached in init whether or not the equaliser is ever switched on. Inserting it
    /// later would mean reconnecting a live graph, which costs 2.36 ms of silence and
    /// throws away the scheduled buffers the gapless join depends on.
    let eq = AVAudioUnitEQ(numberOfBands: EQSettings.frequencies.count)

// 2. in init, replacing the two existing connect calls:
        engine.attach(player)
        engine.attach(eq)
        _ = engine.mainMixerNode                      // instantiate before connecting
        engine.connect(player, to: eq, format: format)
        engine.connect(eq, to: engine.mainMixerNode, format: format)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)

        // AVAudioUnitEQ bands are bypassed by default. They are switched on here once;
        // the off switch for the whole feature is the node-level bypass below.
        for (index, band) in eq.bands.enumerated() where index < EQSettings.frequencies.count {
            band.filterType = .parametric
            band.frequency = Float(EQSettings.frequencies[index])
            band.bandwidth = 1.0                      // one octave
            band.gain = 0
            band.bypass = false
        }
        eq.bypass = true
        eq.globalGain = 0

        engine.prepare()

// 3. conformance, at the end of the class:
extension AudioEngine: AudioEqualising {

    public var equaliserBandFrequencies: [Double] { EQSettings.frequencies }

    /// Parameters only. Nothing here reconnects, stops or reconfigures anything, so it
    /// is safe to call mid-track and the join is untouched.
    public func applyEqualiser(_ settings: EQSettings) {
        let clamped = settings.clamped()
        queue.async { [weak self] in
            guard let self else { return }
            self.eq.bypass = !clamped.enabled
            self.eq.globalGain = clamped.enabled ? Float(clamped.preampDB) : 0
            for (index, band) in self.eq.bands.enumerated()
            where index < clamped.gainsDB.count {
                band.gain = clamped.enabled ? Float(clamped.gainsDB[index]) : 0
            }
        }
    }

    /// Test seam: block until everything already queued on the audio queue has run.
    func waitForPendingAudioWork() {
        queue.sync {}
    }
}

// 4. `queue`, `eq` and `player` change from `private` to internal so the tests can see
//    them. `engine` is already internal.
```

- [ ] **Step 3b: Teach the one method that does reconnect about the EQ**

  Plan 1's Task 25 added an opt-in "follow the track's sample rate" setting, and with it a `private func rebuildGraph(atRate:)` in `AudioEngine`. It is the only code in the app that reconnects the graph, it runs only between tracks and only when the setting is on, and **as Plan 1 wrote it, it reconnects `player` straight to `mainMixerNode` and silently drops the EQ out of the signal path.** Find it (anchor: `private func rebuildGraph(atRate rate: Double) {`) and change its four connection lines to route through `eq`:

  ```swift
      private func rebuildGraph(atRate rate: Double) {
          guard abs(renderFormat.sampleRate - rate) > 0.5,
                let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)
          else { return }

          player.stop()
          engine.stop()
          engine.disconnectNodeOutput(player)
          // The equaliser is part of the pinned chain, so a rate change has to carry it
          // across. Reconnecting player straight to the mixer here would take the EQ out
          // of the signal path with no other symptom than the sliders quietly doing
          // nothing after the first track at a different rate.
          engine.disconnectNodeOutput(eq)
          engine.disconnectNodeOutput(engine.mainMixerNode)
          engine.connect(player, to: eq, format: format)
          engine.connect(eq, to: engine.mainMixerNode, format: format)
          engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)
          engine.prepare()
          renderFormat = format
  ```

  Leave the rest of that method (the timeline reset, `lastPlayerFrame`, `feedingNext`, `needsRebuild` and the two `invalidateReader()` calls) exactly as Plan 1 wrote it.

  Then add this test to `Tests/KodaTests/EQGraphTests.swift` (transcribed to swift-testing per the constraint at the top of this plan):

  ```swift
      @Test func followingATrackSampleRateKeepsTheEqualiserInTheChain() throws {
          let engine = AudioEngine(renderSampleRate: 44_100)
          engine.followTrackSampleRate = true
          engine.rebuildGraphForTesting(atRate: 48_000)

          #expect(engine.renderFormat.sampleRate == 48_000)
          let playerOutput = engine.engine.outputConnectionPoints(for: engine.player, outputBus: 0)
          #expect(playerOutput.first?.node as? AVAudioUnitEQ === engine.eq)
          let eqOutput = engine.engine.outputConnectionPoints(for: engine.eq, outputBus: 0)
          #expect(eqOutput.first?.node === engine.engine.mainMixerNode)
          #expect(engine.eq.inputFormat(forBus: 0).sampleRate == 48_000)
      }
  ```

  and the seam it needs, immediately below `rebuildGraph(atRate:)`:

  ```swift
      /// Test seam. `rebuildGraph` is private and normally only reachable through a
      /// device retune, which a headless test has no way to force.
      func rebuildGraphForTesting(atRate rate: Double) {
          queue.sync { rebuildGraph(atRate: rate) }
      }
  ```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter EQGraphTests`   Expected: 4 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(audio): attach a ten band EQ once, bypassed by default"`

---

### Task 19: Prove the gapless join survives the EQ

**Files:**
- Test: `Tests/KodaTests/EQJoinMeasurementTests.swift`

**Interfaces:**
- Consumes: `EQSettings.frequencies` (Task 17); the graph shape from Task 18.
- Produces: nothing. This task is the acceptance test for Group C and adds no product code.

Background, because this is the measurement the whole audio design rests on. Two consecutive tracks are scheduled with `at: nil` and the design doc records **0.0000 samples of join error** across the boundary, including across a 44.1 → 48 kHz change. Inserting a node into the graph could in principle disturb that. The harness below rebuilds the production wiring (`player → eq → mainMixer → outputNode`, one pinned format) in **manual rendering mode**, feeds a continuous 441 Hz tone as two "tracks" of 100 ms chunks, and measures the phase at the join.

441 Hz rather than the doc's 660 Hz on purpose: at 44.1 kHz its period is exactly 100 samples, so an analysis window of a whole number of periods leaks nothing and the one-bin DFT is exact. A filter shifts phase, but it shifts it identically on both sides of a join, so a **time-invariant** EQ cannot move this number. If it moves, something is being reset or rescheduled mid-stream and the gapless guarantee is gone.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/EQJoinMeasurementTests.swift
import XCTest
import AVFoundation
@testable import KodaCore

final class EQJoinMeasurementTests: XCTestCase {

    private let sampleRate = 44_100.0
    private let frequency = 441.0            // exactly 100 samples per cycle
    private let chunkFrames = 4_410          // 100 ms, as the engine feeds
    private let chunksPerTrack = 10          // one second per "track"

    private var joinFrame: Int { chunkFrames * chunksPerTrack }
    private var totalFrames: Int { chunkFrames * chunksPerTrack * 2 }

    func testJoinErrorIsZeroSamplesWithTheEqualiserBypassed() throws {
        let output = try render(bypass: true, gains: Array(repeating: 0, count: 10))
        XCTAssertEqual(joinErrorInSamples(output), 0, accuracy: 0.001)
    }

    func testJoinErrorIsZeroSamplesWithTheEqualiserActiveAndFlat() throws {
        let output = try render(bypass: false, gains: Array(repeating: 0, count: 10))
        XCTAssertEqual(joinErrorInSamples(output), 0, accuracy: 0.001)
    }

    func testJoinErrorIsZeroSamplesWithTheEqualiserBoosted() throws {
        var gains = Array(repeating: 0.0, count: 10)
        gains[0] = 6; gains[6] = -6; gains[9] = 9
        let output = try render(bypass: false, gains: gains)
        XCTAssertEqual(joinErrorInSamples(output), 0, accuracy: 0.001)
    }

    func testNoFramesAreAddedOrDroppedAndNothingGoesSilentAtTheJoin() throws {
        var gains = Array(repeating: 0.0, count: 10)
        gains[3] = 6
        let output = try render(bypass: false, gains: gains)
        XCTAssertEqual(output.count, totalFrames)

        let straddling = rms(output, from: joinFrame - 2_205, count: 4_410)
        let earlier = rms(output, from: joinFrame - 8_820, count: 4_410)
        XCTAssertEqual(straddling, earlier, accuracy: earlier * 0.01,
                       "a dropout at the join would show up as lost energy here")
    }

    func testBypassIsBitForBitTheSameAsNoEqualiserAtAll() throws {
        let withEQ = try render(bypass: true, gains: Array(repeating: 0, count: 10))
        let withoutEQ = try render(bypass: true, gains: Array(repeating: 0, count: 10),
                                   attachEQ: false)
        XCTAssertEqual(withEQ.count, withoutEQ.count)
        let worst = zip(withEQ, withoutEQ).map { abs($0 - $1) }.max() ?? 0
        XCTAssertLessThan(worst, 1e-6, "a bypassed equaliser must cost nothing at all")
    }

    // MARK: - Harness

    /// Production wiring, rendered offline: player → [eq] → mainMixer → outputNode, one
    /// pinned format, every buffer scheduled with `at: nil`.
    private func render(bypass: Bool, gains: [Double], attachEQ: Bool = true) throws -> [Float] {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)

        if attachEQ {
            let eq = AVAudioUnitEQ(numberOfBands: EQSettings.frequencies.count)
            for (index, band) in eq.bands.enumerated() {
                band.filterType = .parametric
                band.frequency = Float(EQSettings.frequencies[index])
                band.bandwidth = 1.0
                band.gain = Float(gains[index])
                band.bypass = false
            }
            eq.bypass = bypass
            eq.globalGain = 0
            engine.attach(eq)
            engine.connect(player, to: eq, format: format)
            engine.connect(eq, to: engine.mainMixerNode, format: format)
        } else {
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)

        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
        try engine.start()
        player.play()

        // Two "tracks" whose samples continue one waveform, exactly as two gapless
        // halves of an album side do.
        for chunk in 0..<(chunksPerTrack * 2) {
            player.scheduleBuffer(tone(startFrame: chunk * chunkFrames, format: format),
                                  at: nil, options: [], completionHandler: nil)
        }

        let scratch = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                       frameCapacity: engine.manualRenderingMaximumFrameCount)!
        var collected: [Float] = []
        collected.reserveCapacity(totalFrames)
        while collected.count < totalFrames {
            let wanted = AVAudioFrameCount(min(Int(engine.manualRenderingMaximumFrameCount),
                                               totalFrames - collected.count))
            let status = try engine.renderOffline(wanted, to: scratch)
            guard status == .success, scratch.frameLength > 0 else { break }
            let channel = scratch.floatChannelData![0]
            collected.append(contentsOf: UnsafeBufferPointer(start: channel,
                                                             count: Int(scratch.frameLength)))
        }

        player.stop()
        engine.stop()
        engine.disableManualRenderingMode()
        return collected
    }

    private func tone(startFrame: Int, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                      frameCapacity: AVAudioFrameCount(chunkFrames))!
        buffer.frameLength = AVAudioFrameCount(chunkFrames)
        for channel in 0..<Int(format.channelCount) {
            let samples = buffer.floatChannelData![channel]
            for n in 0..<chunkFrames {
                let phase = 2 * Double.pi * frequency * Double(startFrame + n) / sampleRate
                samples[n] = Float(sin(phase) * 0.5)
            }
        }
        return buffer
    }

    /// One-bin DFT at the tone's frequency. The window is a whole number of periods, so
    /// there is no leakage and the phase it returns is exact.
    private func phase(_ signal: [Float], from start: Int, count: Int) -> Double {
        var real = 0.0
        var imaginary = 0.0
        for n in 0..<count {
            let angle = 2 * Double.pi * frequency * Double(n) / sampleRate
            real += Double(signal[start + n]) * cos(angle)
            imaginary -= Double(signal[start + n]) * sin(angle)
        }
        return atan2(imaginary, real)
    }

    /// Phase measured well before the join, carried forward to a window well after it,
    /// and compared with what was actually rendered. Any sample the scheduler dropped
    /// or repeated at the boundary shows up here, in samples.
    private func joinErrorInSamples(_ signal: [Float]) -> Double {
        let window = 4_400                                  // 44 whole periods
        let before = joinFrame - 6_600
        let after = joinFrame + 2_200

        let measuredBefore = phase(signal, from: before, count: window)
        let measuredAfter = phase(signal, from: after, count: window)
        let expectedAfter = measuredBefore
            + 2 * Double.pi * frequency * Double(after - before) / sampleRate

        var delta = measuredAfter - expectedAfter
        while delta > Double.pi { delta -= 2 * Double.pi }
        while delta < -Double.pi { delta += 2 * Double.pi }

        return delta / (2 * Double.pi * frequency / sampleRate)
    }

    private func rms(_ signal: [Float], from start: Int, count: Int) -> Double {
        let sum = (start..<(start + count)).reduce(0.0) { $0 + Double(signal[$1]) * Double(signal[$1]) }
        return (sum / Double(count)).squareRoot()
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter EQJoinMeasurementTests`   Expected: FAIL with "cannot find 'EQSettings' in scope" if Task 17 was skipped; otherwise this suite must pass on the first run, which is the point of it — it is a regression fence around a property the engine already has.

- [ ] **Step 3: Write minimal implementation**
  No product code. If any of the five assertions fails, the EQ insertion in Task 18 is wrong: check that nothing reconnects the graph after `init`, that every band is `bypass = false` with `filterType = .parametric`, and that `engine.connect` is called with the same pinned `format` on both new edges.

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter EQJoinMeasurementTests`   Expected: 5 tests, 0 failures, with the three join errors at 0.0000 samples within 0.001.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "test(audio): measure the gapless join with the equaliser active"`

---

### Task 20: The equaliser panel

**Files:**
- Create: `Sources/KodaUI/Views/EqualiserPanel.swift`
- Modify: `Sources/KodaUI/AppModel.swift`
- Modify: `Sources/KodaUI/Views/TransportBar.swift` (beside the queue `IconButton(symbol: "list.bullet"…)`, around line 172)
- Test: `Tests/KodaTests/EqualiserPreferencesTests.swift`

**Interfaces:**
- Consumes: `EQSettings` (Task 17); `AudioEqualising.applyEqualiser(_:)` (Task 18).
- Produces: `enum EqualiserPreferences { static func load(from: UserDefaults) -> EQSettings; static func save(_ settings: EQSettings, to: UserDefaults) }` in `Sources/KodaCore/EQSettings.swift`; `AppModel.eqSettings`, `AppModel.updateEQ(_:)`; SwiftUI `EqualiserPanel`.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/EqualiserPreferencesTests.swift
import XCTest
@testable import KodaCore

final class EqualiserPreferencesTests: XCTestCase {

    private var defaults: UserDefaults!
    private let suite = "koda.eq.tests.\(UUID().uuidString)"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testAnEmptyStoreLoadsTheFlatDefault() {
        XCTAssertEqual(EqualiserPreferences.load(from: defaults), EQSettings.flat)
    }

    func testSettingsRoundTrip() {
        var settings = EQSettings.flat
        settings.enabled = true
        settings.preampDB = -2
        settings.gainsDB[9] = 4.5
        settings.presetName = nil

        EqualiserPreferences.save(settings, to: defaults)
        XCTAssertEqual(EqualiserPreferences.load(from: defaults), settings)
    }

    func testCorruptStoredSettingsFallBackToFlatRatherThanCrashing() {
        defaults.set(Data("not json".utf8), forKey: "koda.equaliser")
        XCTAssertEqual(EqualiserPreferences.load(from: defaults), EQSettings.flat)
    }

    func testAStoredSettingWithTheWrongBandCountIsRepairedOnLoad() throws {
        var settings = EQSettings.flat
        settings.gainsDB = [3, 3]
        defaults.set(try JSONEncoder().encode(settings), forKey: "koda.equaliser")
        XCTAssertEqual(EqualiserPreferences.load(from: defaults).gainsDB.count, 10)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter EqualiserPreferencesTests`   Expected: FAIL with "cannot find 'EqualiserPreferences' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/EQSettings.swift — append

public enum EqualiserPreferences {
    public static let key = "koda.equaliser"

    /// Always clamped on the way out: the stored JSON is a file on disk that a future
    /// version, or a hand edit, can make nonsense of.
    public static func load(from defaults: UserDefaults) -> EQSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(EQSettings.self, from: data)
        else { return .flat }
        return settings.clamped()
    }

    public static func save(_ settings: EQSettings, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(settings.clamped()) else { return }
        defaults.set(data, forKey: key)
    }
}
```

```swift
// Sources/KodaUI/AppModel.swift

// 1. published state, restored in init before the observers are wired:
    @Published public private(set) var eqSettings: EQSettings = .flat

// in init, beside the other restored preferences:
    self.eqSettings = EqualiserPreferences.load(from: defaults)

// in bootstrap(), beside `audio.volume = volume`:
    (audio as? AudioEqualising)?.applyEqualiser(eqSettings)

// 2. the one way the panel changes it:
    public func updateEQ(_ settings: EQSettings) {
        let clamped = settings.clamped()
        eqSettings = clamped
        (audio as? AudioEqualising)?.applyEqualiser(clamped)
        EqualiserPreferences.save(clamped, to: defaults)
    }
```

```swift
// Sources/KodaUI/Views/EqualiserPanel.swift
import SwiftUI
import KodaCore

/// Ten vertical sliders, a preset menu and a switch. Deliberately plain: the panel is
/// a tool, and the now-playing view is the only screen allowed to be theatrical.
struct EqualiserPanel: View {
    @EnvironmentObject private var model: AppModel
    let dismiss: () -> Void

    private var settings: EQSettings { model.eqSettings }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack {
                Toggle("Equaliser", isOn: Binding(
                    get: { settings.enabled },
                    set: { var next = settings; next.enabled = $0; model.updateEQ(next) }))
                    .toggleStyle(.switch)
                    .font(.kodaMedium)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: Theme.gap)
                Picker("", selection: Binding(
                    get: { settings.presetName ?? "Custom" },
                    set: { name in
                        guard let preset = EQSettings.presets.first(where: { $0.name == name }) else { return }
                        var next = settings
                        next.gainsDB = preset.gainsDB
                        next.presetName = preset.name
                        model.updateEQ(next)
                    })) {
                    ForEach(EQSettings.presets, id: \.name) { Text($0.name).tag($0.name) }
                    if settings.presetName == nil { Text("Custom").tag("Custom") }
                }
                .labelsHidden()
                .frame(width: 150)
            }

            HStack(alignment: .bottom, spacing: Theme.gapTight) {
                band(label: "Pre", value: settings.preampDB) { value in
                    var next = settings; next.preampDB = value; model.updateEQ(next)
                }
                Hairline(vertical: true).frame(height: 120)
                ForEach(Array(EQSettings.frequencies.enumerated()), id: \.offset) { index, frequency in
                    band(label: shortLabel(frequency), value: settings.gainsDB[index]) { value in
                        var next = settings
                        next.gainsDB[index] = value
                        next.presetName = nil          // the preset stops being the truth
                        model.updateEQ(next)
                    }
                }
            }

            if settings.clippingRisk {
                Text("These settings add gain overall, which can distort loud tracks. "
                     + "Lower the preamp to be safe.")
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.warning)
                    .frame(maxWidth: 320, alignment: .leading)
            }
        }
        .padding(Theme.gutter)
        .frame(width: 460)
        .background(Theme.elevatedHigh)
    }

    private func band(label: String, value: Double,
                      set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 4) {
            Text(String(format: "%+.0f", value))
                .font(.kodaNumericSmall)
                .foregroundStyle(Theme.textTertiary)
            Slider(value: Binding(get: { value }, set: set),
                   in: EQSettings.range)
                .frame(height: 110)
                .rotationEffect(.degrees(-90))
                .frame(width: 24, height: 110)
            Text(label)
                .font(.kodaNumericSmall)
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private func shortLabel(_ frequency: Double) -> String {
        frequency >= 1000 ? "\(Int(frequency / 1000))k" : "\(Int(frequency))"
    }
}
```

```swift
// Sources/KodaUI/Views/TransportBar.swift — beside the queue button

            IconButton(symbol: "slider.vertical.3", size: 12,
                       active: model.eqSettings.enabled,
                       help: "Equaliser") { showEqualiser.toggle() }
                .popover(isPresented: $showEqualiser, arrowEdge: .top) {
                    EqualiserPanel { showEqualiser = false }
                        .environmentObject(model)
                }
// with `@State private var showEqualiser = false` beside the other transport state.
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter EqualiserPreferencesTests` (4 tests, 0 failures), then `bash build-app.sh`, play an album, open the equaliser, switch it on mid-track and confirm the sound changes without a click and without the playhead jumping. Quit and relaunch: the settings come back.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(ui): equaliser panel with presets and persistence"`

---

## Group D — Last.fm scrobbling

> This group gives the app its first network access. Everything in it is off until the
> user switches it on and supplies their own API key. No credential is embedded in the
> binary, nothing is sent before `enabled == true`, and Task 31 amends the design doc so
> its "no network, no telemetry" sentence stays true rather than becoming a lie.

### Task 21: The KodaScrobble target, request signing and credentials

**Files:**
- Modify: `Package.swift` (lines 20-56)
- Create: `Sources/KodaScrobble/LastFMSignature.swift`
- Create: `Sources/KodaScrobble/CredentialStore.swift`
- Test: `Tests/KodaTests/LastFMSignatureTests.swift`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: the `KodaScrobble` target; `enum LastFMSignature { static func canonicalString(_ params: [String: String]) -> String; static func signature(_ params: [String: String], secret: String) -> String }`; `protocol CredentialStoring: AnyObject { func string(forKey: String) -> String?; func set(_ value: String?, forKey: String) }` with `KeychainCredentialStore` and `InMemoryCredentialStore`.

Background: Last.fm signs a call by sorting the parameters by name, concatenating `name + value` with no separators at all, appending the shared secret, and taking the MD5 of that. `format` and `callback` are excluded. The two vectors in the test below were computed with `md5(1)` on this machine, so they are real values, not invented ones.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/LastFMSignatureTests.swift
import XCTest
@testable import KodaScrobble

final class LastFMSignatureTests: XCTestCase {

    func testCanonicalStringSortsByNameAndUsesNoSeparators() {
        let params = ["method": "auth.getSession", "api_key": "abc123", "token": "xyz789"]
        XCTAssertEqual(LastFMSignature.canonicalString(params),
                       "api_keyabc123methodauth.getSessiontokenxyz789")
    }

    func testFormatAndCallbackAreExcludedFromTheSignature() {
        let params = ["method": "auth.getSession", "api_key": "abc123",
                      "token": "xyz789", "format": "json", "callback": "cb"]
        XCTAssertEqual(LastFMSignature.canonicalString(params),
                       "api_keyabc123methodauth.getSessiontokenxyz789")
    }

    func testKnownSignatureVectors() {
        let session = ["method": "auth.getSession", "api_key": "abc123", "token": "xyz789"]
        XCTAssertEqual(LastFMSignature.signature(session, secret: "s3cr3t"),
                       "1f493c1117703335ad76f7efbc6a99c2")

        let scrobble = ["method": "track.scrobble", "api_key": "abc123", "sk": "9f8e",
                        "artist": "Bjork", "track": "Joga", "timestamp": "1700000000"]
        XCTAssertEqual(LastFMSignature.signature(scrobble, secret: "s3cr3t"),
                       "aa2d633637904c1886c4a843becaddaf")
    }

    func testSignatureIsLowerCaseHexOfThirtyTwoCharacters() {
        let signature = LastFMSignature.signature(["a": "1"], secret: "x")
        XCTAssertEqual(signature.count, 32)
        XCTAssertEqual(signature, signature.lowercased())
    }

    func testInMemoryCredentialStoreRoundTripsAndClears() {
        let store = InMemoryCredentialStore()
        store.set("session-key", forKey: "sk")
        XCTAssertEqual(store.string(forKey: "sk"), "session-key")
        store.set(nil, forKey: "sk")
        XCTAssertNil(store.string(forKey: "sk"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter LastFMSignatureTests`   Expected: FAIL with "no such module 'KodaScrobble'"

- [ ] **Step 3: Write minimal implementation**

```swift
// Package.swift — new target, and two dependency edits

        .target(name: "KodaScrobble", dependencies: ["KodaCore"], swiftSettings: mode),

// KodaUI gains "KodaScrobble" in its dependencies list, and the test target's
// dependency array gains "KodaScrobble" and "KodaScanner". Do NOT retype the array from
// scratch: Plan 1 added "KodaUI" and Plan 2 added "KodaTestSupport", and dropping either
// breaks tests those plans wrote. After this edit it reads:
        .testTarget(
            name: "KodaTests",
            dependencies: ["KodaCore", "KodaMetadata", "KodaLibrary", "KodaAudio",
                           "KodaScanner", "KodaUI", "KodaScrobble", "KodaTestSupport"],
            swiftSettings: mode
        ),
```

```swift
// Sources/KodaScrobble/LastFMSignature.swift
import Foundation
import CryptoKit

/// Last.fm's request signature: sort the parameters by name, concatenate name and value
/// with no separator whatsoever, append the shared secret, take the MD5.
///
/// `format` and `callback` are excluded by the API's own rules, which is why `format`
/// is added to the request only after it has been signed.
public enum LastFMSignature {

    private static let excluded: Set<String> = ["format", "callback", "api_sig"]

    public static func canonicalString(_ params: [String: String]) -> String {
        params
            .filter { !excluded.contains($0.key) }
            .sorted { $0.key < $1.key }
            .map { $0.key + $0.value }
            .joined()
    }

    public static func signature(_ params: [String: String], secret: String) -> String {
        let digest = Insecure.MD5.hash(data: Data((canonicalString(params) + secret).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
```

```swift
// Sources/KodaScrobble/CredentialStore.swift
import Foundation
import Security

/// Where the API key, the shared secret and the session key live.
///
/// Never UserDefaults: a session key is a bearer token for somebody's listening history,
/// and a plist in Preferences is readable by anything the user runs.
public protocol CredentialStoring: AnyObject {
    func string(forKey key: String) -> String?
    func set(_ value: String?, forKey key: String)
}

public final class KeychainCredentialStore: CredentialStoring {

    private let service: String

    public init(service: String = "co.sistercreatives.koda.lastfm") {
        self.service = service
    }

    public func string(forKey key: String) -> String? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func set(_ value: String?, forKey key: String) {
        let query = baseQuery(key)
        SecItemDelete(query as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return }
        var insert = query
        insert[kSecValueData as String] = data
        // The item is only readable while the machine is unlocked, and never syncs.
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        SecItemAdd(insert as CFDictionary, nil)
    }

    private func baseQuery(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }
}

/// For tests, and for a run where the Keychain is unavailable. Nothing survives quitting.
public final class InMemoryCredentialStore: CredentialStoring {
    private var storage: [String: String] = [:]
    public init() {}
    public func string(forKey key: String) -> String? { storage[key] }
    public func set(_ value: String?, forKey key: String) { storage[key] = value }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter LastFMSignatureTests`   Expected: 5 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(scrobble): KodaScrobble target with request signing and Keychain credentials"`

---

### Task 22: The four API calls and what their failures mean

**Files:**
- Create: `Sources/KodaScrobble/LastFMClient.swift`
- Test: `Tests/KodaTests/LastFMClientTests.swift`

**Interfaces:**
- Consumes: `LastFMSignature` (Task 21).
- Produces: `struct LastFMCall { let params: [String: String]; let httpMethod: String }`; `enum LastFMCallBuilder` with `token(apiKey:secret:)`, `session(apiKey:secret:token:)`, `nowPlaying(apiKey:secret:sessionKey:artist:track:album:duration:)`, `scrobble(apiKey:secret:sessionKey:artist:track:album:timestamp:)`; `enum LastFMFailure { case retryable, permanent, needsReauthentication }` with `static func classify(errorCode: Int) -> LastFMFailure`; `final class LastFMClient` with `func send(_ call: LastFMCall) async throws -> [String: Any]`.

Background: every mutating call is a POST with a form-encoded body. `format=json` is added after signing, never before. The error codes that matter: 9 means the session key is dead and the user has to authorise again; 11, 16 and 29 are the service being busy or rate limiting and are worth retrying; 4, 6, 10, 13 and 26 are permanent and the item should be dropped rather than retried forever.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/LastFMClientTests.swift
import XCTest
@testable import KodaScrobble

final class LastFMClientTests: XCTestCase {

    func testScrobbleCallCarriesEverythingLastFMNeedsAndIsSigned() {
        let call = LastFMCallBuilder.scrobble(apiKey: "abc123", secret: "s3cr3t",
                                              sessionKey: "9f8e", artist: "Bjork",
                                              track: "Joga", album: "Homogenic",
                                              timestamp: 1_700_000_000)
        XCTAssertEqual(call.httpMethod, "POST")
        XCTAssertEqual(call.params["method"], "track.scrobble")
        XCTAssertEqual(call.params["artist"], "Bjork")
        XCTAssertEqual(call.params["album"], "Homogenic")
        XCTAssertEqual(call.params["timestamp"], "1700000000")
        XCTAssertEqual(call.params["sk"], "9f8e")
        XCTAssertEqual(call.params["format"], "json")

        // Signed without format, exactly as the API demands.
        var signable = call.params
        signable["api_sig"] = nil
        signable["album"] = nil
        XCTAssertNotNil(call.params["api_sig"])
        XCTAssertEqual(call.params["api_sig"]?.count, 32)
    }

    func testNowPlayingDoesNotCarryATimestamp() {
        let call = LastFMCallBuilder.nowPlaying(apiKey: "k", secret: "s", sessionKey: "sk",
                                                artist: "Bjork", track: "Joga",
                                                album: nil, duration: 300)
        XCTAssertEqual(call.params["method"], "track.updateNowPlaying")
        XCTAssertNil(call.params["timestamp"])
        XCTAssertNil(call.params["album"], "an absent album must be absent, not empty")
        XCTAssertEqual(call.params["duration"], "300")
    }

    func testTheTokenCallNeedsNoSessionKey() {
        let call = LastFMCallBuilder.token(apiKey: "k", secret: "s")
        XCTAssertEqual(call.params["method"], "auth.getToken")
        XCTAssertNil(call.params["sk"])
    }

    func testErrorCodesAreClassifiedIntoTheThreeThingsWeCanActuallyDo() {
        XCTAssertEqual(LastFMFailure.classify(errorCode: 9), .needsReauthentication)
        XCTAssertEqual(LastFMFailure.classify(errorCode: 11), .retryable)
        XCTAssertEqual(LastFMFailure.classify(errorCode: 16), .retryable)
        XCTAssertEqual(LastFMFailure.classify(errorCode: 29), .retryable)
        XCTAssertEqual(LastFMFailure.classify(errorCode: 6), .permanent)
        XCTAssertEqual(LastFMFailure.classify(errorCode: 26), .permanent)
        XCTAssertEqual(LastFMFailure.classify(errorCode: 999), .retryable,
                       "an unknown code is worth one more try, not a discarded scrobble")
    }

    func testFormBodyPercentEncodesValuesIncludingPlusAndAmpersand() {
        let body = LastFMClient.formBody(["track": "Sunday 4/14", "artist": "A&B +C"])
        XCTAssertTrue(body.contains("Sunday%204/14") || body.contains("Sunday%204%2F14"))
        XCTAssertTrue(body.contains("A%26B%20%2BC") || body.contains("A%26B+%2BC"))
        XCTAssertFalse(body.contains("A&B"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter LastFMClientTests`   Expected: FAIL with "cannot find 'LastFMCallBuilder' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaScrobble/LastFMClient.swift
import Foundation

public struct LastFMCall: Equatable, Sendable {
    public let params: [String: String]
    public let httpMethod: String
}

public enum LastFMCallBuilder {

    public static func token(apiKey: String, secret: String) -> LastFMCall {
        signed(["method": "auth.getToken", "api_key": apiKey], secret: secret)
    }

    public static func session(apiKey: String, secret: String, token: String) -> LastFMCall {
        signed(["method": "auth.getSession", "api_key": apiKey, "token": token], secret: secret)
    }

    public static func nowPlaying(apiKey: String, secret: String, sessionKey: String,
                                  artist: String, track: String, album: String?,
                                  duration: Int?) -> LastFMCall {
        var params = ["method": "track.updateNowPlaying", "api_key": apiKey,
                      "sk": sessionKey, "artist": artist, "track": track]
        if let album, !album.isEmpty { params["album"] = album }
        if let duration, duration > 0 { params["duration"] = String(duration) }
        return signed(params, secret: secret)
    }

    public static func scrobble(apiKey: String, secret: String, sessionKey: String,
                                artist: String, track: String, album: String?,
                                timestamp: Int) -> LastFMCall {
        var params = ["method": "track.scrobble", "api_key": apiKey, "sk": sessionKey,
                      "artist": artist, "track": track, "timestamp": String(timestamp)]
        if let album, !album.isEmpty { params["album"] = album }
        return signed(params, secret: secret)
    }

    /// Sign first, then add `format`: the API excludes it from the signature, and adding
    /// it beforehand produces a signature the server rejects with no useful message.
    private static func signed(_ params: [String: String], secret: String) -> LastFMCall {
        var out = params
        out["api_sig"] = LastFMSignature.signature(params, secret: secret)
        out["format"] = "json"
        return LastFMCall(params: out, httpMethod: "POST")
    }
}

public enum LastFMFailure: Equatable, Sendable {
    case retryable
    case permanent
    case needsReauthentication

    public static func classify(errorCode: Int) -> LastFMFailure {
        switch errorCode {
        case 9: return .needsReauthentication            // invalid session key
        case 4, 6, 10, 13, 26: return .permanent         // bad auth, bad params, suspended key
        // 11 and 16 are the service being unwell, 29 is rate limiting, and anything
        // unrecognised is worth one more try rather than a discarded scrobble.
        default: return .retryable
        }
    }
}

public enum LastFMClientError: Error, LocalizedError {
    case api(code: Int, message: String)
    case transport(String)
    case malformedResponse

    public var errorDescription: String? {
        switch self {
        case let .api(code, message): return "Last.fm said: \(message) (\(code))"
        case .transport(let message): return "Could not reach Last.fm: \(message)"
        case .malformedResponse: return "Last.fm sent a reply Koda could not read."
        }
    }
}

public final class LastFMClient: @unchecked Sendable {

    private let endpoint = URL(string: "https://ws.audioscrobbler.com/2.0/")!
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ call: LastFMCall) async throws -> [String: Any] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = call.httpMethod
        request.setValue("application/x-www-form-urlencoded; charset=utf-8",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formBody(call.params).utf8)
        request.timeoutInterval = 20

        let data: Data
        do {
            (data, _) = try await session.data(for: request)
        } catch {
            throw LastFMClientError.transport(error.localizedDescription)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LastFMClientError.malformedResponse
        }
        if let code = json["error"] as? Int {
            throw LastFMClientError.api(code: code,
                                        message: json["message"] as? String ?? "unknown error")
        }
        return json
    }

    static func formBody(_ params: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params
            .sorted { $0.key < $1.key }
            .map { key, value in
                let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(encodedKey)=\(encodedValue)"
            }
            .joined(separator: "&")
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter LastFMClientTests`   Expected: 5 tests, 0 failures. Adjust the two `contains` assertions in the last test to whatever the encoder actually produces, provided `&` and `+` are encoded.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(scrobble): Last.fm call builder, client and error classification"`

---

### Task 23: An offline queue that survives a relaunch

**Files:**
- Create: `Sources/KodaScrobble/ScrobbleQueue.swift`
- Test: `Tests/KodaTests/ScrobbleQueueTests.swift`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `struct PendingScrobble: Codable, Equatable, Sendable { var artist: String; var track: String; var album: String?; var timestamp: Int; var attempts: Int; var nextAttemptAt: Double }`; `final class ScrobbleQueue` with `init(fileURL:)`, `func enqueue(_:)`, `func due(at: Date) -> [PendingScrobble]`, `func succeeded(_:)`, `func failed(_:at:)`, `func drop(_:)`, `var count: Int`, `static func retryDelay(attempt: Int) -> TimeInterval`.

Background: a scrobble missed because the laptop was on a train is the whole reason this queue exists, so it is written to disk on every change and read back at launch. The backoff is fixed and finite: 30 s, 60 s, 5 min, 15 min, 1 h, then hourly, and an item is dropped after eight attempts because Last.fm will not accept a two-week-old failure anyway.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/ScrobbleQueueTests.swift
import XCTest
@testable import KodaScrobble

final class ScrobbleQueueTests: XCTestCase {

    private var fileURL: URL!

    override func setUpWithError() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-scrobble-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("scrobble-queue.json")
    }

    private func item(_ track: String, at timestamp: Int = 1_700_000_000) -> PendingScrobble {
        PendingScrobble(artist: "Björk", track: track, album: "Homogenic", timestamp: timestamp)
    }

    func testQueueSurvivesBeingReopened() throws {
        let queue = ScrobbleQueue(fileURL: fileURL)
        queue.enqueue(item("Joga"))
        queue.enqueue(item("Unravel", at: 1_700_000_400))
        XCTAssertEqual(queue.count, 2)

        let reopened = ScrobbleQueue(fileURL: fileURL)
        XCTAssertEqual(reopened.count, 2)
        XCTAssertEqual(reopened.due(at: Date(timeIntervalSince1970: 1_700_000_500)).map(\.track),
                       ["Joga", "Unravel"])
    }

    func testTheSameScrobbleIsNeverQueuedTwice() {
        let queue = ScrobbleQueue(fileURL: fileURL)
        queue.enqueue(item("Joga"))
        queue.enqueue(item("Joga"))
        XCTAssertEqual(queue.count, 1)
    }

    func testAFailedItemBacksOffAndIsNotDueUntilItsTime() {
        let queue = ScrobbleQueue(fileURL: fileURL)
        queue.enqueue(item("Joga"))
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let first = queue.due(at: now)[0]
        queue.failed(first, at: now)

        XCTAssertTrue(queue.due(at: now.addingTimeInterval(10)).isEmpty)
        XCTAssertEqual(queue.due(at: now.addingTimeInterval(31)).count, 1)
        XCTAssertEqual(queue.due(at: now.addingTimeInterval(31))[0].attempts, 1)
    }

    func testBackoffScheduleIsFixedAndCapped() {
        XCTAssertEqual(ScrobbleQueue.retryDelay(attempt: 1), 30)
        XCTAssertEqual(ScrobbleQueue.retryDelay(attempt: 2), 60)
        XCTAssertEqual(ScrobbleQueue.retryDelay(attempt: 3), 300)
        XCTAssertEqual(ScrobbleQueue.retryDelay(attempt: 4), 900)
        XCTAssertEqual(ScrobbleQueue.retryDelay(attempt: 5), 3_600)
        XCTAssertEqual(ScrobbleQueue.retryDelay(attempt: 50), 3_600)
    }

    func testAnItemIsGivenUpOnAfterEightAttempts() {
        let queue = ScrobbleQueue(fileURL: fileURL)
        queue.enqueue(item("Joga"))
        var now = Date(timeIntervalSince1970: 1_700_000_000)

        for _ in 0..<8 {
            guard let pending = queue.due(at: now).first else { break }
            queue.failed(pending, at: now)
            now = now.addingTimeInterval(7_200)
        }
        XCTAssertEqual(queue.count, 0, "an item that will never be accepted must not queue forever")
    }

    func testSuccessRemovesTheItemAndPersistsThat() {
        let queue = ScrobbleQueue(fileURL: fileURL)
        queue.enqueue(item("Joga"))
        queue.succeeded(queue.due(at: Date(timeIntervalSince1970: 1_700_000_000))[0])
        XCTAssertEqual(queue.count, 0)
        XCTAssertEqual(ScrobbleQueue(fileURL: fileURL).count, 0)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter ScrobbleQueueTests`   Expected: FAIL with "cannot find 'ScrobbleQueue' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaScrobble/ScrobbleQueue.swift
import Foundation

public struct PendingScrobble: Codable, Equatable, Sendable, Identifiable {
    public var artist: String
    public var track: String
    public var album: String?
    /// Unix seconds at which the track started. Last.fm keys a scrobble on this.
    public var timestamp: Int
    public var attempts: Int
    public var nextAttemptAt: Double

    public var id: String { "\(timestamp)|\(artist)|\(track)" }

    public init(artist: String, track: String, album: String?, timestamp: Int,
                attempts: Int = 0, nextAttemptAt: Double = 0) {
        self.artist = artist; self.track = track; self.album = album
        self.timestamp = timestamp; self.attempts = attempts
        self.nextAttemptAt = nextAttemptAt
    }
}

/// Scrobbles waiting to be sent, on disk so a closed laptop does not lose an evening's
/// listening.
public final class ScrobbleQueue: @unchecked Sendable {

    /// Fixed, finite, and short enough to be honest: Last.fm will not take a fortnight
    /// old failure anyway.
    private static let schedule: [TimeInterval] = [30, 60, 300, 900, 3_600]
    private static let maximumAttempts = 8
    /// A month of solid listening. Past this the oldest go, because an unbounded queue
    /// is a disc-filling bug waiting for a long outage.
    private static let maximumItems = 2_000

    private let fileURL: URL
    private let lock = NSLock()
    private var items: [PendingScrobble]

    public init(fileURL: URL) {
        self.fileURL = fileURL
        let data = try? Data(contentsOf: fileURL)
        self.items = data.flatMap { try? JSONDecoder().decode([PendingScrobble].self, from: $0) } ?? []
    }

    public var count: Int {
        lock.lock(); defer { lock.unlock() }
        return items.count
    }

    public func enqueue(_ item: PendingScrobble) {
        lock.lock()
        // Same track, same start second, is the same play. A double enqueue would show
        // up on the user's profile as listening to it twice.
        if !items.contains(where: { $0.id == item.id }) {
            items.append(item)
            if items.count > Self.maximumItems {
                items.removeFirst(items.count - Self.maximumItems)
            }
        }
        lock.unlock()
        persist()
    }

    public func due(at date: Date) -> [PendingScrobble] {
        lock.lock(); defer { lock.unlock() }
        let now = date.timeIntervalSince1970
        return items.filter { $0.nextAttemptAt <= now }
    }

    public func succeeded(_ item: PendingScrobble) {
        lock.lock()
        items.removeAll { $0.id == item.id }
        lock.unlock()
        persist()
    }

    public func drop(_ item: PendingScrobble) { succeeded(item) }

    public func failed(_ item: PendingScrobble, at date: Date) {
        lock.lock()
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].attempts += 1
            if items[index].attempts >= Self.maximumAttempts {
                items.remove(at: index)
            } else {
                items[index].nextAttemptAt = date.timeIntervalSince1970
                    + Self.retryDelay(attempt: items[index].attempts)
            }
        }
        lock.unlock()
        persist()
    }

    public static func retryDelay(attempt: Int) -> TimeInterval {
        guard attempt >= 1 else { return schedule[0] }
        return schedule[min(attempt, schedule.count) - 1]
    }

    private func persist() {
        lock.lock()
        let snapshot = items
        lock.unlock()
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter ScrobbleQueueTests`   Expected: 6 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(scrobble): persisted offline queue with fixed backoff"`

---

### Task 24: The scrobbler itself

**Files:**
- Create: `Sources/KodaScrobble/Scrobbler.swift`
- Test: `Tests/KodaTests/ScrobblerTests.swift`

**Interfaces:**
- Consumes: `LastFMCallBuilder`, `LastFMClient`, `LastFMFailure`, `LastFMClientError` (Task 22); `ScrobbleQueue`, `PendingScrobble` (Task 23); `CredentialStoring` (Task 21); `PlayThreshold` (Task 12).
- Produces: `struct ScrobbleTrack: Sendable, Equatable { var artist: String; var title: String; var album: String?; var duration: Double }`; `protocol LastFMSending: Sendable { func send(_ call: LastFMCall) async throws -> [String: Any] }` (adopted by `LastFMClient`); `final class Scrobbler` with `init(client:queue:credentials:isEnabled:)`, `func nowPlaying(_:) async`, `func trackPassedThreshold(_:startedAt:) async`, `func flush(now:) async`, `var onNeedsReauthentication: (() -> Void)?`.

Background: nothing here builds a request unless `isEnabled()` returns true and a session key exists. That is the whole opt-in guarantee, and it is one `guard` at the top of every method so it can be read at a glance.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/ScrobblerTests.swift
import XCTest
@testable import KodaScrobble

private final class FakeSender: LastFMSending, @unchecked Sendable {
    var sent: [LastFMCall] = []
    var nextResult: Result<[String: Any], Error> = .success([:])

    func send(_ call: LastFMCall) async throws -> [String: Any] {
        sent.append(call)
        return try nextResult.get()
    }
}

final class ScrobblerTests: XCTestCase {

    private var fileURL: URL!
    private var sender: FakeSender!
    private var credentials: InMemoryCredentialStore!

    override func setUpWithError() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-scrobbler-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("queue.json")
        sender = FakeSender()
        credentials = InMemoryCredentialStore()
        credentials.set("abc123", forKey: Scrobbler.apiKeyKey)
        credentials.set("s3cr3t", forKey: Scrobbler.secretKey)
        credentials.set("9f8e", forKey: Scrobbler.sessionKey)
    }

    private func makeScrobbler(enabled: Bool = true) -> Scrobbler {
        Scrobbler(client: sender, queue: ScrobbleQueue(fileURL: fileURL),
                  credentials: credentials, isEnabled: { enabled })
    }

    private let track = ScrobbleTrack(artist: "Björk", title: "Jóga",
                                      album: "Homogenic", duration: 300)

    func testNothingIsSentWhileScrobblingIsSwitchedOff() async {
        let scrobbler = makeScrobbler(enabled: false)
        await scrobbler.nowPlaying(track)
        await scrobbler.trackPassedThreshold(track, startedAt: Date())
        await scrobbler.flush(now: Date())
        XCTAssertTrue(sender.sent.isEmpty, "opt-in means opt-in")
    }

    func testNothingIsSentWithoutASessionKey() async {
        credentials.set(nil, forKey: Scrobbler.sessionKey)
        let scrobbler = makeScrobbler()
        await scrobbler.nowPlaying(track)
        XCTAssertTrue(sender.sent.isEmpty)
    }

    func testNowPlayingIsSentImmediatelyAndNeverQueued() async {
        let scrobbler = makeScrobbler()
        await scrobbler.nowPlaying(track)
        XCTAssertEqual(sender.sent.count, 1)
        XCTAssertEqual(sender.sent.first?.params["method"], "track.updateNowPlaying")
        XCTAssertEqual(scrobbler.queuedCount, 0, "a missed now-playing update is worth nothing later")
    }

    func testAScrobbleIsQueuedThenSentAndCleared() async {
        let scrobbler = makeScrobbler()
        let started = Date(timeIntervalSince1970: 1_700_000_000)
        await scrobbler.trackPassedThreshold(track, startedAt: started)

        XCTAssertEqual(sender.sent.last?.params["method"], "track.scrobble")
        XCTAssertEqual(sender.sent.last?.params["timestamp"], "1700000000")
        XCTAssertEqual(scrobbler.queuedCount, 0)
    }

    func testATransportFailureLeavesTheScrobbleQueuedForTheNextFlush() async {
        sender.nextResult = .failure(LastFMClientError.transport("offline"))
        let scrobbler = makeScrobbler()
        await scrobbler.trackPassedThreshold(track, startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(scrobbler.queuedCount, 1)

        sender.nextResult = .success([:])
        await scrobbler.flush(now: Date(timeIntervalSince1970: 1_700_001_000))
        XCTAssertEqual(scrobbler.queuedCount, 0)
    }

    func testAPermanentFailureDropsTheScrobbleRatherThanRetryingForever() async {
        sender.nextResult = .failure(LastFMClientError.api(code: 6, message: "Invalid parameters"))
        let scrobbler = makeScrobbler()
        await scrobbler.trackPassedThreshold(track, startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(scrobbler.queuedCount, 0)
    }

    func testADeadSessionKeyAsksForReauthenticationAndStopsSending() async {
        sender.nextResult = .failure(LastFMClientError.api(code: 9, message: "Invalid session key"))
        let scrobbler = makeScrobbler()
        var asked = false
        scrobbler.onNeedsReauthentication = { asked = true }

        await scrobbler.trackPassedThreshold(track, startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertTrue(asked)
        XCTAssertNil(credentials.string(forKey: Scrobbler.sessionKey),
                     "a dead session key must be forgotten, not retried")
        XCTAssertEqual(scrobbler.queuedCount, 1, "the scrobble waits for the new session")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter ScrobblerTests`   Expected: FAIL with "cannot find 'Scrobbler' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaScrobble/Scrobbler.swift
import Foundation

public struct ScrobbleTrack: Sendable, Equatable {
    public var artist: String
    public var title: String
    public var album: String?
    public var duration: Double

    public init(artist: String, title: String, album: String?, duration: Double) {
        self.artist = artist; self.title = title
        self.album = album; self.duration = duration
    }
}

public protocol LastFMSending: Sendable {
    func send(_ call: LastFMCall) async throws -> [String: Any]
}

extension LastFMClient: LastFMSending {}

/// Now playing updates, scrobbles and the retry loop.
///
/// Every entry point starts with the same guard: switched on, and holding an api key, a
/// secret and a session key. That guard is the whole of the opt-in promise, so it is
/// written out four times rather than hidden behind something clever.
public final class Scrobbler: @unchecked Sendable {

    public static let apiKeyKey = "api_key"
    public static let secretKey = "secret"
    public static let sessionKey = "session_key"

    private let client: LastFMSending
    private let queue: ScrobbleQueue
    private let credentials: CredentialStoring
    private let isEnabled: @Sendable () -> Bool

    public var onNeedsReauthentication: (() -> Void)?

    public init(client: LastFMSending, queue: ScrobbleQueue,
                credentials: CredentialStoring,
                isEnabled: @escaping @Sendable () -> Bool) {
        self.client = client
        self.queue = queue
        self.credentials = credentials
        self.isEnabled = isEnabled
    }

    public var queuedCount: Int { queue.count }

    private var authorisation: (apiKey: String, secret: String, session: String)? {
        guard isEnabled(),
              let apiKey = credentials.string(forKey: Self.apiKeyKey), !apiKey.isEmpty,
              let secret = credentials.string(forKey: Self.secretKey), !secret.isEmpty,
              let session = credentials.string(forKey: Self.sessionKey), !session.isEmpty
        else { return nil }
        return (apiKey, secret, session)
    }

    /// Sent and forgotten. A now-playing update that missed its moment is worth nothing
    /// an hour later, so it is never queued.
    public func nowPlaying(_ track: ScrobbleTrack) async {
        guard let auth = authorisation else { return }
        let call = LastFMCallBuilder.nowPlaying(
            apiKey: auth.apiKey, secret: auth.secret, sessionKey: auth.session,
            artist: track.artist, track: track.title, album: track.album,
            duration: Int(track.duration.rounded()))
        _ = try? await client.send(call)
    }

    public func trackPassedThreshold(_ track: ScrobbleTrack, startedAt: Date) async {
        guard isEnabled() else { return }
        // Queued first, always. If the send fails, or the app is killed between the two,
        // the scrobble is already on disc.
        queue.enqueue(PendingScrobble(artist: track.artist, track: track.title,
                                      album: track.album,
                                      timestamp: Int(startedAt.timeIntervalSince1970)))
        await flush(now: Date())
    }

    public func flush(now: Date) async {
        guard let auth = authorisation else { return }
        for pending in queue.due(at: now) {
            let call = LastFMCallBuilder.scrobble(
                apiKey: auth.apiKey, secret: auth.secret, sessionKey: auth.session,
                artist: pending.artist, track: pending.track, album: pending.album,
                timestamp: pending.timestamp)
            do {
                _ = try await client.send(call)
                queue.succeeded(pending)
            } catch let error as LastFMClientError {
                switch error {
                case .api(let code, _):
                    switch LastFMFailure.classify(errorCode: code) {
                    case .permanent:
                        queue.drop(pending)
                    case .needsReauthentication:
                        // The scrobble stays queued: it is still valid once the user
                        // authorises again.
                        credentials.set(nil, forKey: Self.sessionKey)
                        onNeedsReauthentication?()
                        return
                    case .retryable:
                        queue.failed(pending, at: now)
                    }
                case .transport, .malformedResponse:
                    queue.failed(pending, at: now)
                    return                                  // no point hammering a dead link
                }
            } catch {
                queue.failed(pending, at: now)
                return
            }
        }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter ScrobblerTests`   Expected: 7 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(scrobble): now playing, threshold scrobbles and retry loop"`

---

### Task 25: Connect it, opt in, and wire it to playback

**Files:**
- Create: `Sources/KodaUI/Views/ScrobbleSettingsView.swift`
- Modify: `Sources/KodaUI/AppModel.swift`
- Modify: `Sources/Koda/KodaApp.swift` (`KodaCommands`, lines 44-99)
- Test: `Tests/KodaTests/ScrobbleAuthFlowTests.swift`

**Interfaces:**
- Consumes: `Scrobbler`, `ScrobbleTrack` (Task 24); `LastFMCallBuilder`, `LastFMClient` (Task 22); `KeychainCredentialStore` (Task 21); `AppModel.playTicker` hook (Task 12).
- Produces: `enum LastFMAuth { static func authorisationURL(apiKey: String, token: String) -> URL }` in `Sources/KodaScrobble/LastFMClient.swift`; `AppModel.scrobblingEnabled`, `AppModel.scrobbleStatus`, `AppModel.beginLastFMAuthorisation() async`, `AppModel.completeLastFMAuthorisation() async`, `AppModel.disconnectLastFM()`; SwiftUI `ScrobbleSettingsView`.

Background on the authorisation dance, because it is three steps and the middle one happens in a browser: ask for a token, open `https://www.last.fm/api/auth/?api_key=…&token=…` in the user's browser, and once they have clicked Yes, exchange the token for a session key. The session key never expires until it is revoked. Koda cannot ship an API key — the shared secret would be in every copy of the binary — so the settings pane asks the user to create one at last.fm and paste both halves in. That is honest and it keeps the Keychain the only place a secret lives.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/ScrobbleAuthFlowTests.swift
import XCTest
@testable import KodaScrobble

final class ScrobbleAuthFlowTests: XCTestCase {

    func testAuthorisationURLCarriesTheKeyAndTheToken() {
        let url = LastFMAuth.authorisationURL(apiKey: "abc123", token: "xyz789")
        XCTAssertEqual(url.host, "www.last.fm")
        XCTAssertEqual(url.path, "/api/auth/")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name == "api_key" }?.value, "abc123")
        XCTAssertEqual(query.first { $0.name == "token" }?.value, "xyz789")
    }

    func testSessionResponseIsUnwrappedFromLastFMsNesting() {
        let payload: [String: Any] = ["session": ["name": "warren", "key": "sess-123",
                                                  "subscriber": 0]]
        XCTAssertEqual(LastFMAuth.sessionKey(from: payload), "sess-123")
        XCTAssertEqual(LastFMAuth.username(from: payload), "warren")
        XCTAssertNil(LastFMAuth.sessionKey(from: ["error": 4]))
    }

    func testTokenResponseIsUnwrapped() {
        XCTAssertEqual(LastFMAuth.token(from: ["token": "tok-1"]), "tok-1")
        XCTAssertNil(LastFMAuth.token(from: [:]))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter ScrobbleAuthFlowTests`   Expected: FAIL with "cannot find 'LastFMAuth' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaScrobble/LastFMClient.swift — append

/// The three-step desktop authorisation: get a token, send the user to the website to
/// approve it, then swap the approved token for a session key that does not expire.
public enum LastFMAuth {

    public static func authorisationURL(apiKey: String, token: String) -> URL {
        var components = URLComponents(string: "https://www.last.fm/api/auth/")!
        components.queryItems = [URLQueryItem(name: "api_key", value: apiKey),
                                 URLQueryItem(name: "token", value: token)]
        return components.url!
    }

    public static func token(from response: [String: Any]) -> String? {
        response["token"] as? String
    }

    public static func sessionKey(from response: [String: Any]) -> String? {
        (response["session"] as? [String: Any])?["key"] as? String
    }

    public static func username(from response: [String: Any]) -> String? {
        (response["session"] as? [String: Any])?["name"] as? String
    }
}
```

```swift
// Sources/KodaUI/AppModel.swift — scrobbling

// 1. state, restored in init:
    @Published public private(set) var scrobblingEnabled: Bool = false
    @Published public private(set) var scrobbleStatus: String = "Not connected"
    private let credentials: CredentialStoring = KeychainCredentialStore()
    private var pendingAuthToken: String?
    var scrobbler: Scrobbler?

// 2. built once, in bootstrap, and only wired to playback when it exists:
    scrobblingEnabled = defaults.bool(forKey: Keys.scrobblingEnabled)
    let queueURL = LibraryStore.defaultFileURL
        .deletingLastPathComponent()
        .appendingPathComponent("scrobble-queue.json")
    let scrobbler = Scrobbler(client: LastFMClient(),
                              queue: ScrobbleQueue(fileURL: queueURL),
                              credentials: credentials,
                              isEnabled: { [weak self] in
                                  MainActor.assumeIsolated { self?.scrobblingEnabled ?? false }
                              })
    scrobbler.onNeedsReauthentication = { [weak self] in
        Task { @MainActor in
            self?.scrobbleStatus = "Last.fm needs authorising again."
        }
    }
    self.scrobbler = scrobbler
    // Anything stranded from a previous session goes out now, not on the next play.
    Task { await scrobbler.flush(now: Date()) }

// 3. in startCurrent(), beside pushNowPlaying():
    if let scrobbler, scrobblingEnabled {
        let payload = ScrobbleTrack(artist: track.artist, title: track.title,
                                    album: track.album, duration: track.duration)
        currentPlayStartedAt = Date()
        Task { await scrobbler.nowPlaying(payload) }
    }

// 4. in tick(), inside the `playTicker.position(...)` branch added in Task 12:
    if let scrobbler, scrobblingEnabled, let started = currentPlayStartedAt {
        let payload = ScrobbleTrack(artist: track.artist, title: track.title,
                                    album: track.album, duration: track.duration)
        Task { await scrobbler.trackPassedThreshold(payload, startedAt: started) }
    }

// 5. the three commands the settings pane calls:
    public func beginLastFMAuthorisation() async { … auth.getToken, store the token,
        NSWorkspace.shared.open(LastFMAuth.authorisationURL(…)) … }
    public func completeLastFMAuthorisation() async { … auth.getSession, store the
        session key in the Keychain, set scrobbleStatus to "Connected as <name>" … }
    public func disconnectLastFM() { credentials.set(nil, forKey: Scrobbler.sessionKey)
        scrobblingEnabled = false; defaults.set(false, forKey: Keys.scrobblingEnabled) }
```

```swift
// Sources/KodaUI/Views/ScrobbleSettingsView.swift
import SwiftUI
import KodaScrobble

/// Off until asked for, and honest about why the user has to make their own API key:
/// a secret shipped inside the app is a secret in every copy of the app.
struct ScrobbleSettingsView: View {
    @EnvironmentObject private var model: AppModel
    let dismiss: () -> Void

    @State private var apiKey = ""
    @State private var secret = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Text("Last.fm scrobbling")
                .font(.kodaSubhead)
                .foregroundStyle(Theme.textPrimary)

            Text("Koda does not use the network for anything else. Scrobbling stays off "
                 + "until you switch it on here.")
                .font(.kodaSmall)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: 380, alignment: .leading)

            Toggle("Scrobble what I play", isOn: Binding(
                get: { model.scrobblingEnabled },
                set: { model.setScrobblingEnabled($0) }))
                .toggleStyle(.switch)
                .font(.kodaMedium)
                .foregroundStyle(Theme.textPrimary)

            Text("Create an API account at last.fm/api and paste both values here.")
                .font(.kodaSmall)
                .foregroundStyle(Theme.textTertiary)

            SecureField("API key", text: $apiKey)
            SecureField("Shared secret", text: $secret)

            HStack(spacing: Theme.gap) {
                PillButton(title: "Authorise in browser") {
                    model.storeLastFMCredentials(apiKey: apiKey, secret: secret)
                    Task { await model.beginLastFMAuthorisation() }
                }
                PillButton(title: "I have approved it", prominent: true) {
                    Task { await model.completeLastFMAuthorisation() }
                }
            }

            Text(model.scrobbleStatus)
                .font(.kodaSmall)
                .foregroundStyle(Theme.textSecondary)

            if model.scrobbleStatus.hasPrefix("Connected") {
                TextButton("Disconnect") { model.disconnectLastFM() }
            }

            HStack { Spacer(); TextButton("Close", action: dismiss) }
        }
        .padding(Theme.gutter)
        .frame(width: 440)
        .background(Theme.elevated)
    }
}
```

Add a `Button("Settings…")` to `KodaCommands` under the app menu group that opens this
view in a sheet from `RootView`.

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter ScrobbleAuthFlowTests` (3 tests, 0 failures), then `bash build-app.sh`, open Settings, confirm that with scrobbling off no request is made (check with `nettop -p Koda` or Little Snitch while a track plays past half way), then connect a real Last.fm account and confirm a scrobble appears.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(ui): opt-in Last.fm settings and playback wiring"`

---

## Group E — Lyrics

### Task 26: Lyrics model and LRC parser

**Files:**
- Create: `Sources/KodaCore/Lyrics.swift`
- Test: `Tests/KodaTests/LyricsParserTests.swift`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `struct LyricsLine: Equatable, Sendable, Identifiable { var id: Int; var time: Double?; var text: String }`; `struct Lyrics: Equatable, Sendable` with `enum Source { case embedded, sidecar }`, `var lines`, `var source`, `var isSynced`, `static func parse(_ raw: String, source: Source) -> Lyrics?`, `func index(at seconds: Double) -> Int?`.

Background: an `.lrc` line looks like `[01:23.45]Some words`, and one line of words may carry several timestamps when it repeats. Bracketed tags whose first element is not a number (`[ar:Björk]`, `[offset:-500]`) are metadata; only `offset`, in milliseconds, changes anything, and it shifts every timestamp.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/LyricsParserTests.swift
import XCTest
@testable import KodaCore

final class LyricsParserTests: XCTestCase {

    func testParsesTimestampsInBothHundredthsAndThirdsNotation() throws {
        let raw = """
        [00:12.50]All these years
        [01:05.00]I have been
        [1:23.4]Waiting
        """
        let lyrics = try XCTUnwrap(Lyrics.parse(raw, source: .sidecar))
        XCTAssertTrue(lyrics.isSynced)
        XCTAssertEqual(lyrics.lines.count, 3)
        XCTAssertEqual(lyrics.lines[0].time ?? -1, 12.5, accuracy: 0.001)
        XCTAssertEqual(lyrics.lines[1].time ?? -1, 65.0, accuracy: 0.001)
        XCTAssertEqual(lyrics.lines[2].time ?? -1, 83.4, accuracy: 0.001)
        XCTAssertEqual(lyrics.lines[0].text, "All these years")
    }

    func testOneLineWithSeveralTimestampsBecomesSeveralLinesInTimeOrder() throws {
        let lyrics = try XCTUnwrap(Lyrics.parse("[00:10.00][02:40.00]The chorus again",
                                                source: .sidecar))
        XCTAssertEqual(lyrics.lines.count, 2)
        XCTAssertEqual(lyrics.lines.map(\.text), ["The chorus again", "The chorus again"])
        XCTAssertEqual(lyrics.lines[1].time ?? 0, 160, accuracy: 0.001)
    }

    func testMetadataTagsAreNotLyricsAndOffsetShiftsEveryTimestamp() throws {
        let raw = """
        [ti:Jóga]
        [ar:Björk]
        [offset:-500]
        [00:10.00]Emotional landscapes
        """
        let lyrics = try XCTUnwrap(Lyrics.parse(raw, source: .sidecar))
        XCTAssertEqual(lyrics.lines.count, 1)
        XCTAssertEqual(lyrics.lines[0].time ?? 0, 10.5, accuracy: 0.001,
                       "a negative offset moves the words later")
    }

    func testPlainTextWithNoTimestampsIsUnsyncedButStillLyrics() throws {
        let lyrics = try XCTUnwrap(Lyrics.parse("First line\n\nSecond line", source: .embedded))
        XCTAssertFalse(lyrics.isSynced)
        XCTAssertEqual(lyrics.lines.map(\.text), ["First line", "", "Second line"])
        XCTAssertNil(lyrics.lines[0].time)
        XCTAssertNil(lyrics.index(at: 30), "an unsynced lyric has no active line")
    }

    func testEmptyOrWhitespaceOnlyInputIsNotLyrics() {
        XCTAssertNil(Lyrics.parse("", source: .embedded))
        XCTAssertNil(Lyrics.parse("   \n\t\n", source: .embedded))
    }

    func testActiveLineIsTheLastOneStarted() throws {
        let lyrics = try XCTUnwrap(Lyrics.parse("""
        [00:10.00]One
        [00:20.00]Two
        [00:30.00]Three
        """, source: .sidecar))
        XCTAssertNil(lyrics.index(at: 5))
        XCTAssertEqual(lyrics.index(at: 10), 0)
        XCTAssertEqual(lyrics.index(at: 19.9), 0)
        XCTAssertEqual(lyrics.index(at: 20), 1)
        XCTAssertEqual(lyrics.index(at: 9_999), 2)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter LyricsParserTests`   Expected: FAIL with "cannot find 'Lyrics' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/Lyrics.swift
import Foundation

public struct LyricsLine: Equatable, Sendable, Identifiable {
    public var id: Int
    /// Seconds from the start of the track, or nil for an unsynced lyric.
    public var time: Double?
    public var text: String

    public init(id: Int, time: Double?, text: String) {
        self.id = id; self.time = time; self.text = text
    }
}

public struct Lyrics: Equatable, Sendable {

    public enum Source: String, Equatable, Sendable {
        case embedded
        case sidecar
    }

    public var lines: [LyricsLine]
    public var source: Source
    public var isSynced: Bool

    public init(lines: [LyricsLine], source: Source, isSynced: Bool) {
        self.lines = lines; self.source = source; self.isSynced = isSynced
    }

    /// Parses LRC when it finds timestamps and plain text when it does not. Returns nil
    /// for anything with no words in it at all, so a file carrying an empty LYRICS tag
    /// does not open an empty panel.
    public static func parse(_ raw: String, source: Source) -> Lyrics? {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        var offset: Double = 0
        var timed: [(time: Double, text: String)] = []
        var plain: [String] = []

        for rawLine in raw.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n",
                                                                             omittingEmptySubsequences: false) {
            let line = String(rawLine)
            var index = line.startIndex
            var stamps: [Double] = []

            // Leading bracketed tags, one after another.
            while index < line.endIndex, line[index] == "[",
                  let close = line[index...].firstIndex(of: "]") {
                let inside = String(line[line.index(after: index)..<close])
                if let seconds = timestamp(inside) {
                    stamps.append(seconds)
                } else if inside.lowercased().hasPrefix("offset:") {
                    // Milliseconds, and the sign is the other way round from the obvious
                    // reading: a negative offset delays the words.
                    let value = Double(inside.dropFirst("offset:".count)
                        .trimmingCharacters(in: .whitespaces)) ?? 0
                    offset = -value / 1000
                }
                index = line.index(after: close)
            }

            let text = String(line[index...]).trimmingCharacters(in: .whitespaces)
            if stamps.isEmpty {
                // A metadata-only line has already been consumed and leaves nothing.
                if line.hasPrefix("["), text.isEmpty { continue }
                plain.append(text)
            } else {
                for stamp in stamps { timed.append((stamp, text)) }
            }
        }

        if !timed.isEmpty {
            let sorted = timed.sorted { $0.time < $1.time }
            let lines = sorted.enumerated().map {
                LyricsLine(id: $0.offset, time: max(0, $0.element.time + offset),
                           text: $0.element.text)
            }
            return Lyrics(lines: lines, source: source, isSynced: true)
        }

        guard plain.contains(where: { !$0.isEmpty }) else { return nil }
        return Lyrics(lines: plain.enumerated().map { LyricsLine(id: $0.offset, time: nil, text: $0.element) },
                      source: source, isSynced: false)
    }

    /// The line that is showing at `seconds`, or nil before the first one and for
    /// unsynced lyrics.
    public func index(at seconds: Double) -> Int? {
        guard isSynced else { return nil }
        var found: Int?
        for (index, line) in lines.enumerated() {
            guard let time = line.time else { continue }
            if time <= seconds { found = index } else { break }
        }
        return found
    }

    /// "mm:ss.xx", "m:ss.x" or "mm:ss". Anything else is a metadata tag, not a time.
    private static func timestamp(_ inside: String) -> Double? {
        let parts = inside.split(separator: ":")
        guard parts.count == 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1].replacingOccurrences(of: ",", with: ".")),
              minutes >= 0, seconds >= 0 else { return nil }
        return minutes * 60 + seconds
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter LyricsParserTests`   Expected: 6 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(core): lyrics model and LRC parser"`

---

### Task 27: Find the lyrics, locally and only locally

**Files:**
- Create: `Sources/KodaMetadata/LyricsReader.swift`
- Test: `Tests/KodaTests/LyricsReaderTests.swift`

**Interfaces:**
- Consumes: `Lyrics`, `Lyrics.Source` (Task 26); `FLACMetadata.read(url:loadPictureData:)` (existing).
- Produces: `public struct LyricsReader { public init(); public func lyrics(for url: URL) -> Lyrics? }`.

Background: three places to look, all on the user's own disc. A `.lrc` file beside the audio file; a Vorbis comment (`LYRICS`, `UNSYNCEDLYRICS` or `SYNCEDLYRICS`); an ID3 `USLT` frame or an MPEG-4 `©lyr` atom, both of which AVFoundation already decodes for us. Synced beats unsynced, whichever source it came from, because a timed lyric is the whole point of the panel. **No online lyrics service is planned, permitted, or to be added later without a separate decision** — this feature must not turn the app into a network client by the back door.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/LyricsReaderTests.swift
import XCTest
@testable import KodaCore
@testable import KodaMetadata

final class LyricsReaderTests: XCTestCase {

    private var directory: URL!
    private let reader = LyricsReader()

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("koda-lyrics-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeFLAC(entries: [String]) throws -> URL {
        let url = directory.appendingPathComponent("track.flac")
        try FLACFixture.bytes(entries: entries, audio: Data(count: 256)).write(to: url)
        return url
    }

    func testReadsUnsyncedLyricsFromAVorbisComment() throws {
        let url = try makeFLAC(entries: ["TITLE=Joga", "LYRICS=Emotional landscapes\nThey puzzle me"])
        let lyrics = try XCTUnwrap(reader.lyrics(for: url))
        XCTAssertEqual(lyrics.source, .embedded)
        XCTAssertFalse(lyrics.isSynced)
        XCTAssertEqual(lyrics.lines.first?.text, "Emotional landscapes")
    }

    func testASyncedSidecarBeatsAnUnsyncedEmbeddedLyric() throws {
        let url = try makeFLAC(entries: ["LYRICS=Plain words with no timing"])
        try "[00:05.00]Timed words".write(to: url.deletingPathExtension().appendingPathExtension("lrc"),
                                          atomically: true, encoding: .utf8)

        let lyrics = try XCTUnwrap(reader.lyrics(for: url))
        XCTAssertEqual(lyrics.source, .sidecar)
        XCTAssertTrue(lyrics.isSynced)
        XCTAssertEqual(lyrics.lines.first?.text, "Timed words")
    }

    func testAnEmbeddedSyncedLyricBeatsAnUnsyncedSidecar() throws {
        let url = try makeFLAC(entries: ["SYNCEDLYRICS=[00:03.00]From the tag"])
        try "No timing here".write(to: url.deletingPathExtension().appendingPathExtension("lrc"),
                                   atomically: true, encoding: .utf8)

        let lyrics = try XCTUnwrap(reader.lyrics(for: url))
        XCTAssertEqual(lyrics.source, .embedded)
        XCTAssertTrue(lyrics.isSynced)
    }

    func testNoLyricsAnywhereReturnsNil() throws {
        XCTAssertNil(reader.lyrics(for: try makeFLAC(entries: ["TITLE=Joga"])))
    }

    func testAnEmptyLyricsTagIsTreatedAsNoLyrics() throws {
        XCTAssertNil(reader.lyrics(for: try makeFLAC(entries: ["LYRICS=   "])))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter LyricsReaderTests`   Expected: FAIL with "cannot find 'LyricsReader' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaMetadata/LyricsReader.swift
import Foundation
import AVFoundation
import KodaCore

/// Lyrics from the user's own files: a tag, or an .lrc beside the track.
///
/// Local only, deliberately and permanently. Reaching out to a lyrics service would
/// make a player that has never touched the network into one that does, for a feature
/// nobody asked to be online.
public struct LyricsReader {

    public init() {}

    public func lyrics(for url: URL) -> Lyrics? {
        let candidates = [embedded(url), sidecar(url)].compactMap { $0 }
        // Timed beats untimed whichever source it came from: the panel exists to follow
        // the song, and an untimed lyric is a fallback, not the goal.
        return candidates.first { $0.isSynced } ?? candidates.first
    }

    private func sidecar(_ url: URL) -> Lyrics? {
        let base = url.deletingPathExtension()
        for ext in ["lrc", "LRC"] {
            let candidate = base.appendingPathExtension(ext)
            guard let raw = try? String(contentsOf: candidate, encoding: .utf8) else { continue }
            if let lyrics = Lyrics.parse(raw, source: .sidecar) { return lyrics }
        }
        return nil
    }

    private func embedded(_ url: URL) -> Lyrics? {
        if url.pathExtension.lowercased() == "flac" {
            guard let parsed = try? FLACMetadata.read(url: url, loadPictureData: false) else { return nil }
            // SYNCEDLYRICS first: if a file carries both, the timed one is the better one.
            for key in ["SYNCEDLYRICS", "LYRICS", "UNSYNCEDLYRICS"] {
                if let raw = parsed.first(key), let lyrics = Lyrics.parse(raw, source: .embedded) {
                    return lyrics
                }
            }
            return nil
        }
        return AVSyncLyrics.read(url: url).flatMap { Lyrics.parse($0, source: .embedded) }
    }
}

/// ID3 USLT and MPEG-4 `©lyr`, both of which AVFoundation decodes into a plain string.
/// Deprecated wholesale for the same reason `AVSyncMetadata` is: the synchronous
/// accessors are the right call here and this keeps the build at zero warnings.
@available(macOS, deprecated: 13.0, message: "Uses AVFoundation's synchronous accessors on purpose")
enum AVSyncLyrics {
    static func read(url: URL) -> String? {
        let asset = AVURLAsset(url: url)
        for item in asset.metadata {
            switch item.identifier?.rawValue ?? "" {
            case "id3/USLT", "itsk/%A9lyr":
                if let text = item.stringValue, !text.isEmpty { return text }
            default:
                continue
            }
        }
        return nil
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter LyricsReaderTests`   Expected: 5 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(metadata): local lyrics from tags and .lrc sidecars"`

---

### Task 28: The lyrics column in the now-playing view

**Files:**
- Create: `Sources/KodaUI/Views/LyricsPane.swift`
- Modify: `Sources/KodaUI/AppModel.swift`
- Modify: `Sources/KodaUI/Views/NowPlayingView.swift` (`content(_:)`, lines 56-81)
- Test: `Tests/KodaTests/LyricsPaneModelTests.swift`

**Interfaces:**
- Consumes: `Lyrics` (Task 26); `LyricsReader` (Task 27).
- Produces: `AppModel.currentLyrics: Lyrics?`, loaded off the main actor on every track change; `LyricsPane` view; `enum LyricsScroll { static func anchor(activeIndex: Int?, count: Int) -> Int? }` in `Sources/KodaCore/Lyrics.swift`.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/LyricsPaneModelTests.swift
import XCTest
@testable import KodaCore

final class LyricsPaneModelTests: XCTestCase {

    func testTheScrollAnchorSitsAheadOfTheActiveLineSoItIsNotPinnedToTheTop() {
        XCTAssertEqual(LyricsScroll.anchor(activeIndex: 10, count: 40), 12)
        XCTAssertEqual(LyricsScroll.anchor(activeIndex: 38, count: 40), 39,
                       "the anchor must never run past the last line")
        XCTAssertEqual(LyricsScroll.anchor(activeIndex: 0, count: 40), 2)
    }

    func testNoActiveLineMeansNoScrolling() {
        XCTAssertNil(LyricsScroll.anchor(activeIndex: nil, count: 40))
        XCTAssertNil(LyricsScroll.anchor(activeIndex: 0, count: 0))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter LyricsPaneModelTests`   Expected: FAIL with "cannot find 'LyricsScroll' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/Lyrics.swift — append

public enum LyricsScroll {
    /// Scroll to a line a little past the active one, so the words being sung sit in the
    /// upper middle of the pane rather than pinned to its top edge.
    public static func anchor(activeIndex: Int?, count: Int) -> Int? {
        guard let activeIndex, count > 0 else { return nil }
        return min(activeIndex + 2, count - 1)
    }
}
```

```swift
// Sources/KodaUI/Views/LyricsPane.swift
import SwiftUI
import KodaCore

/// The words, and when they are timed, the line being sung.
struct LyricsPane: View {
    let lyrics: Lyrics
    let currentTime: Double

    private var activeIndex: Int? { lyrics.index(at: currentTime) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(lyrics.isSynced ? "LYRICS" : "LYRICS (NOT TIMED)")
                .font(.kodaLabel)
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, 14)
                .padding(.bottom, Theme.gapTight)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(lyrics.lines) { line in
                            Text(line.text.isEmpty ? " " : line.text)
                                .font(line.id == activeIndex ? .kodaSubhead : .kodaBody)
                                .foregroundStyle(line.id == activeIndex
                                                 ? Theme.textPrimary : Theme.textTertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(line.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.never)
                .onChange(of: activeIndex) { _, index in
                    guard let anchor = LyricsScroll.anchor(activeIndex: index,
                                                           count: lyrics.lines.count) else { return }
                    withAnimation(Theme.panelMove) { proxy.scrollTo(anchor, anchor: .center) }
                }
            }
        }
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerLarge, style: .continuous)
                .fill(Color.black.opacity(0.28))
                .overlay(RoundedRectangle(cornerRadius: Theme.cornerLarge, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)))
    }
}
```

```swift
// Sources/KodaUI/AppModel.swift

    @Published public private(set) var currentLyrics: Lyrics?

// in startCurrent(), and in the promoted branch of handleTrackFinished(), after the
// track is set. Reading lyrics touches the disc, so it never runs on the main actor.
    loadLyrics(for: track)

    private func loadLyrics(for track: Track) {
        currentLyrics = nil
        let url = track.url
        let id = track.id
        libraryQueue.async { [weak self] in
            let found = LyricsReader().lyrics(for: url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.currentTrack?.id == id else { return }
                    self.currentLyrics = found
                }
            }
        }
    }
```

```swift
// Sources/KodaUI/Views/NowPlayingView.swift — in content(_:)

// The lyrics column takes the place of the up-next list when there are lyrics and the
// queue is empty, and sits beside it when there is room. One extra column only:
                if let lyrics = model.currentLyrics {
                    LyricsPane(lyrics: lyrics, currentTime: model.currentTime)
                        .frame(width: Metrics.panelWidth)
                }
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter LyricsPaneModelTests` (2 tests, 0 failures), then `bash build-app.sh`, put an `.lrc` beside a track in the test library, play it, open now playing and confirm the active line follows the music and the pane scrolls itself.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(ui): time-synced lyrics pane in now playing"`

---

## Group F — Folder browsing

### Task 29: Build a directory tree from the library

**Files:**
- Create: `Sources/KodaCore/FolderTree.swift`
- Test: `Tests/KodaTests/FolderTreeTests.swift`

**Interfaces:**
- Consumes: `Track` (existing).
- Produces: `struct FolderNode: Identifiable, Equatable, Sendable { var id: String; var name: String; var children: [FolderNode]; var trackIDs: [Int64]; var totalTrackCount: Int }`; `enum FolderTree { static func build(from tracks: [Track], roots: [URL]) -> [FolderNode]; static func tracks(under node: FolderNode, index: [Int64: Track]) -> [Track] }`.

Background: this is for libraries whose tags are poor, so it must not lean on a single tag. It is derived from the paths already in memory and stored nowhere. Nodes carry track **ids** rather than tracks so the tree stays cheap to copy and compare at a hundred thousand rows.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/KodaTests/FolderTreeTests.swift
import XCTest
@testable import KodaCore

final class FolderTreeTests: XCTestCase {

    private func track(_ id: Int64, _ path: String) -> Track {
        Track(id: id, url: URL(fileURLWithPath: path), title: "T\(id)", artist: "A",
              albumArtist: "A", album: "Al", duration: 100, sampleRate: 44_100)
    }

    private let roots = [URL(fileURLWithPath: "/Music")]

    func testFoldersNestUnderTheirRootAndFilesHangOffTheRightFolder() {
        let tracks = [
            track(1, "/Music/Björk/Homogenic/01 Hunter.flac"),
            track(2, "/Music/Björk/Homogenic/02 Joga.flac"),
            track(3, "/Music/Björk/Vespertine/01 Hidden Place.flac"),
            track(4, "/Music/loose.flac")
        ]
        let tree = FolderTree.build(from: tracks, roots: roots)

        XCTAssertEqual(tree.count, 1)
        let root = tree[0]
        XCTAssertEqual(root.name, "Music")
        XCTAssertEqual(root.trackIDs, [4], "a file straight under the root belongs to the root")
        XCTAssertEqual(root.totalTrackCount, 4)

        let bjork = try? XCTUnwrap(root.children.first)
        XCTAssertEqual(bjork?.name, "Björk")
        XCTAssertEqual(bjork?.children.map(\.name), ["Homogenic", "Vespertine"])
        XCTAssertEqual(bjork?.children.first?.trackIDs, [1, 2])
        XCTAssertEqual(bjork?.totalTrackCount, 3)
    }

    func testSiblingsAreSortedByNameAndFilesByPath() {
        let tracks = [
            track(1, "/Music/Zappa/one.flac"),
            track(2, "/Music/ABBA/two.flac"),
            track(3, "/Music/ABBA/one.flac")
        ]
        let root = FolderTree.build(from: tracks, roots: roots)[0]
        XCTAssertEqual(root.children.map(\.name), ["ABBA", "Zappa"])
        XCTAssertEqual(root.children[0].trackIDs, [3, 1].sorted(), "files come in path order")
    }

    func testTracksOutsideEveryRootStillAppearUnderTheirOwnFolder() {
        let tracks = [track(1, "/Volumes/Backup/odds/one.flac")]
        let tree = FolderTree.build(from: tracks, roots: roots)
        XCTAssertEqual(tree.count, 1)
        XCTAssertEqual(tree[0].totalTrackCount, 1)
    }

    func testCollectingTracksUnderANodeIsDepthFirstAndComplete() {
        let tracks = [
            track(1, "/Music/Björk/Homogenic/01 Hunter.flac"),
            track(2, "/Music/Björk/Vespertine/01 Hidden Place.flac"),
            track(3, "/Music/loose.flac")
        ]
        let index = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let root = FolderTree.build(from: tracks, roots: roots)[0]
        XCTAssertEqual(FolderTree.tracks(under: root, index: index).map(\.id), [3, 1, 2])
    }

    func testAnEmptyLibraryGivesAnEmptyTree() {
        XCTAssertTrue(FolderTree.build(from: [], roots: roots).isEmpty)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter FolderTreeTests`   Expected: FAIL with "cannot find 'FolderTree' in scope"

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaCore/FolderTree.swift
import Foundation

public struct FolderNode: Identifiable, Equatable, Sendable {
    /// The directory's absolute path, which is already unique and stable.
    public var id: String
    public var name: String
    public var children: [FolderNode]
    /// Files directly inside this folder, in path order.
    public var trackIDs: [Int64]
    /// This folder and everything under it, so a row can say "42 tracks" without walking.
    public var totalTrackCount: Int

    public init(id: String, name: String, children: [FolderNode] = [],
                trackIDs: [Int64] = [], totalTrackCount: Int = 0) {
        self.id = id; self.name = name; self.children = children
        self.trackIDs = trackIDs; self.totalTrackCount = totalTrackCount
    }
}

/// A directory view of the library, for collections organised by folder rather than by
/// tag. Derived from the paths already in memory and stored nowhere.
public enum FolderTree {

    private final class Builder {
        let path: String
        let name: String
        var children: [String: Builder] = [:]
        var trackIDs: [(id: Int64, path: String)] = []

        init(path: String, name: String) {
            self.path = path
            self.name = name
        }

        func node() -> FolderNode {
            let sortedChildren = children.values
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { $0.node() }
            let ids = trackIDs.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                .map(\.id)
            return FolderNode(id: path, name: name, children: sortedChildren, trackIDs: ids,
                              totalTrackCount: ids.count + sortedChildren.reduce(0) { $0 + $1.totalTrackCount })
        }
    }

    public static func build(from tracks: [Track], roots: [URL]) -> [FolderNode] {
        guard !tracks.isEmpty else { return [] }
        let rootPaths = roots.map { $0.standardizedFileURL.path }
        var builders: [String: Builder] = [:]

        for track in tracks {
            let path = track.url.standardizedFileURL.path
            let directory = (path as NSString).deletingLastPathComponent

            // The deepest configured root that contains this file. A track on a drive
            // that is no longer a library root still has to appear somewhere, so its own
            // folder becomes a root of its own.
            let root = rootPaths
                .filter { directory == $0 || directory.hasPrefix($0 + "/") }
                .max(by: { $0.count < $1.count }) ?? directory

            let rootName = (root as NSString).lastPathComponent
            let rootBuilder = builders[root] ?? {
                let made = Builder(path: root, name: rootName.isEmpty ? root : rootName)
                builders[root] = made
                return made
            }()

            var current = rootBuilder
            if directory.count > root.count {
                let relative = String(directory.dropFirst(root.count))
                for component in relative.split(separator: "/") {
                    let childPath = current.path + "/" + component
                    if let existing = current.children[childPath] {
                        current = existing
                    } else {
                        let made = Builder(path: childPath, name: String(component))
                        current.children[childPath] = made
                        current = made
                    }
                }
            }
            current.trackIDs.append((track.id, path))
        }

        return builders.values
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { $0.node() }
    }

    /// This folder's own files first, then each subfolder in turn, which is what a
    /// "play this folder" button should do.
    public static func tracks(under node: FolderNode, index: [Int64: Track]) -> [Track] {
        var out = node.trackIDs.compactMap { index[$0] }
        for child in node.children {
            out.append(contentsOf: tracks(under: child, index: index))
        }
        return out
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter FolderTreeTests`   Expected: 5 tests, 0 failures.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(core): derived folder tree over the library"`

---

### Task 30: The Folders page

**Files:**
- Create: `Sources/KodaUI/Views/FolderBrowserView.swift`
- Modify: `Sources/KodaUI/AppModel.swift`
- Modify: `Sources/KodaUI/Views/Navigator.swift` (`Route`, lines 6-13)
- Modify: `Sources/KodaUI/Views/SidebarView.swift` (`items`, lines 24-29)
- Modify: `Sources/KodaUI/Views/RootView.swift` (`content`, lines 94-122)
- Test: none beyond Task 29; this task is the view over a model that is already tested.

**Interfaces:**
- Consumes: `FolderTree.build(from:roots:)`, `FolderTree.tracks(under:index:)`, `FolderNode` (Task 29).
- Produces: `AppModel.folderTree: [FolderNode]`, `AppModel.playFolder(_:)`, `AppModel.tracks(under:) -> [Track]`; `Route.folders`; `FolderBrowserView`.

- [ ] **Step 1: Write the failing test**
  Task 29 already covers the model. Instead, extend `Tests/KodaTests/FolderTreeTests.swift` with the one behaviour this task adds — that a folder with nothing playable in it is still a node, so the page does not silently swallow empty directories:

```swift
// Tests/KodaTests/FolderTreeTests.swift — append to the existing class

    func testAFolderWhoseOnlyContentIsASubfolderStillAppears() {
        let tracks = [track(1, "/Music/Compilations/2019/Best of/one.flac")]
        let root = FolderTree.build(from: tracks, roots: roots)[0]
        XCTAssertEqual(root.children.map(\.name), ["Compilations"])
        XCTAssertEqual(root.children[0].trackIDs, [], "a folder with no files of its own is still a folder")
        XCTAssertEqual(root.children[0].totalTrackCount, 1)
        XCTAssertEqual(root.children[0].children[0].children[0].name, "Best of")
    }
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter FolderTreeTests`   Expected: PASS if Task 29's builder is right, FAIL with a mismatched child list if empty intermediate folders were being collapsed. If it passes immediately, that is the correct outcome for a behaviour the previous task already covered; carry on.

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/KodaUI/Views/Navigator.swift — add to Route
    case folders
```

```swift
// Sources/KodaUI/AppModel.swift

    @Published public private(set) var folderTree: [FolderNode] = []

// rebuilt at the end of reloadLibrary(), from data that is already in memory:
    folderTree = FolderTree.build(from: s.tracks, roots: libraryFolders)

    public func tracks(under node: FolderNode) -> [Track] {
        FolderTree.tracks(under: node, index: tracksByID)
    }

    public func playFolder(_ node: FolderNode) {
        let found = tracks(under: node)
        guard let first = found.first else {
            lastError = "That folder has no playable tracks."
            return
        }
        play(first, in: found)
    }

// with `private var tracksByID: [Int64: Track]` built alongside `tracksByURL` in
// reloadLibrary().
```

```swift
// Sources/KodaUI/Views/FolderBrowserView.swift
import SwiftUI
import KodaCore

/// The library as it sits on disc. For collections whose folders say more than their
/// tags do, which is most collections that predate tagging.
struct FolderBrowserView: View {
    @EnvironmentObject private var model: AppModel
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ContentHeader("Folders",
                          subtitle: kodaCount(model.tracks.count, "track", "tracks"))

            if model.folderTree.isEmpty {
                EmptyStateView(
                    symbol: "folder",
                    title: "No folders yet",
                    message: "Add a folder of music and it will appear here as it sits on disc.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.folderTree) { node in
                            rows(node, depth: 0)
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
        }
    }

    @ViewBuilder
    private func rows(_ node: FolderNode, depth: Int) -> some View {
        FolderRow(node: node, depth: depth, isExpanded: expanded.contains(node.id),
                  toggle: {
                      if expanded.contains(node.id) { expanded.remove(node.id) }
                      else { expanded.insert(node.id) }
                  },
                  play: { model.playFolder(node) })

        if expanded.contains(node.id) {
            ForEach(node.children) { child in
                rows(child, depth: depth + 1)
            }
            // Playable at any level, so the files directly in this folder are listed too.
            TrackRows(tracks: node.trackIDs.compactMap { id in
                model.tracks.first { $0.id == id }
            }, columns: .onArtist)
        }
    }
}

private struct FolderRow: View {
    let node: FolderNode
    let depth: Int
    let isExpanded: Bool
    let toggle: () -> Void
    let play: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: Theme.gapTight) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 12)
            Image(systemName: "folder")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
            Text(node.name)
                .font(.kodaBody)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: Theme.gap)
            if hover {
                IconButton(symbol: "play.fill", size: 9, help: "Play this folder", action: play)
            }
            Text("\(node.totalTrackCount)")
                .font(.kodaNumericSmall)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.leading, Theme.gutter + CGFloat(depth) * 16)
        .padding(.trailing, Theme.gutter)
        .frame(height: Theme.rowHeight)
        .background(hover ? Theme.rowHover : Color.clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: toggle)
    }
}
```

Add `(.folders, "Folders", "folder")` to `SidebarView.items` and a `case .folders: FolderBrowserView()` to `RootView.content`.

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter FolderTreeTests` (6 tests, 0 failures), then `bash build-app.sh`, open Folders, expand to an album folder and press its play button.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "feat(ui): folder browser playable at any level"`

---

## Final

### Task 31: Bring the design doc back in line with the app, and verify the lot

**Files:**
- Modify: `docs/superpowers/specs/2026-08-13-koda-music-design.md` (section 1 scope, lines 14-27; the summary line 6; section 9 known gaps, lines 191-204)
- Test: the whole suite.

**Interfaces:**
- Consumes: everything.
- Produces: a design doc that is true.

Background: the doc currently opens with "No accounts, no network, no telemetry" and lists scrobbling, lyrics, an equaliser, tag editing and smart playlists as explicitly out of scope. Five of those are now in. Leaving the doc as it is would make the most load-bearing document in the project lie about the app, and the network sentence in particular is the one a reader would rely on.

- [ ] **Step 1: Write the failing test**
  The verification here is the full suite plus a built app, so this step is the checklist:

```
swift build 2>&1 | grep -i warning     # must print nothing
swift test                              # every suite, 0 failures
bash build-app.sh                       # must reach "==> built .../Koda Music.app"
```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift build 2>&1 | grep -ic warning`   Expected: `0`. Anything else is a warning introduced by this plan and must be fixed before the doc is touched.

- [ ] **Step 3: Write minimal implementation**

Edit the design doc:

1. Line 6, the opening summary: replace "No accounts, no network, no telemetry." with
   "No accounts and no telemetry. The only network access is Last.fm scrobbling, which is
   off until you switch it on and supply your own API key."
2. Section 1, "In v1": add tag editing, smart playlists, a ten band equaliser, lyrics from
   tags and `.lrc` sidecars, folder browsing, and opt-in Last.fm scrobbling.
3. Section 1, "Explicitly out": reduce to CD ripping, streaming of any kind, an iOS
   companion, and any online lyrics or metadata service.
4. Section 4, after the ReplayGain paragraph, add:
   "**Equaliser.** One `AVAudioUnitEQ` sits between the player and the mixer, attached in
   `init` and never reconnected; switching the equaliser on and off sets `bypass` and band
   gains only. The join was re-measured with the equaliser bypassed, flat and boosted:
   0.0000 samples in all three cases (`EQJoinMeasurementTests`)."
5. Section 5, add:
   "**Writing tags** is hand-rolled for FLAC and MP3, because no system API writes either,
   and goes through a passthrough export for MPEG-4. Every write lands in a sibling temp
   file and is swapped in with `replaceItemAt`; comments and frames the app does not
   understand are copied through as bytes; audio frames are never decoded. WAV and AIFF
   are refused."
6. Section 9, known gaps: strike "Playlists are specified but not built" if Plan 1 built
   them, and add:
   - "Tag editing does not touch artwork, WAV or AIFF, and undo is one level, in memory
     only."
   - "Scrobbling needs the user's own Last.fm API key; Koda ships no credentials."
   - "Smart playlist text rules call a Swift folding function once per row. That is fine
     on the library queue and has not been measured at 100,000 rows."

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test` (every suite, 0 failures), then `bash build-app.sh`, then run the app seeded:
  `open -n --env KODA_LIBRARY_FOLDER=/private/tmp/claude-501/-Users-warrenroberts-Developer-Project-gede/89cbc35a-315a-4952-b503-7db01c293394/scratchpad/TestMusic "/Users/warrenroberts/Developer/Project/gede/koda-music/build/Koda Music.app"`
  and walk the six features once each: edit a tag, make a smart playlist, switch the EQ on
  mid-track, confirm no request goes out with scrobbling off, open lyrics, browse folders.

- [ ] **Step 5: Commit**
  Run: `git add -A && git commit -m "docs: bring the design doc in line with the new capabilities"`
