# Koda Music Hardening Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn a working vertical slice into a defensible product: a real per-module regression suite built on reproducible ffmpeg fixtures, an error contract that distinguishes fatal from non-fatal, Swift 6 strict concurrency on every target, and performance budgets measured against a genuine library rather than synthetic rows.

**Architecture:** Nothing about the module graph changes. Test targets are added one per library module, all fed by a new non-shipping `KodaTestSupport` target that generates its fixtures with ffmpeg into `.build/koda-fixtures`. Two production seams are added: `AudioEngine` gains an offline manual-rendering mode so audio behaviour can be asserted deterministically, and `AudioPlaying.onError` gains a severity so a failure to prepare the *next* track no longer pauses the *current* one.

**Tech Stack:** Swift 6.1.2, SwiftPM, swift-testing (NOT XCTest, see constraints), AVFoundation manual rendering, GRDB 7.11.1, ffmpeg 8.1.2 for fixtures.

## Global Constraints

- macOS 26.4 arm64, Swift 6.1.2, SwiftPM. NO Xcode, `xcodebuild` does not exist.
- **XCTest is not available on this machine.** Command Line Tools ship no `XCTest.framework`, so `import XCTest` fails with `error: no such module 'XCTest'`. Measured on 2026-08-14: `Tests/KodaTests/CoreModelTests.swift` does not compile, and the `swift test` run that appeared to pass was a stale binary in `.build` left from an earlier swift-testing file. **Every test in this plan uses swift-testing** (`import Testing`, `@Test`, `@Suite`, `#expect`, `#require`). Do not add `import XCTest` anywhere.
- Only SDK is MacOSX15.5.sdk, deployment target macOS 14. No macOS 26-only API.
- SwiftData cannot be used (`libSwiftDataMacros.dylib` is absent). Persistence stays GRDB/SQLite.
- Build the app: `cd /Users/warrenroberts/Developer/Project/gede/koda-music && bash build-app.sh`
- Run tests: `cd /Users/warrenroberts/Developer/Project/gede/koda-music && swift test`
- Run one suite: `swift test --filter <SuiteTypeName>`
- ffmpeg lives at `/opt/homebrew/bin/ffmpeg` (version 8.1.2). Fixtures are generated, never committed.
- Australian English in user-facing strings. Comments explain WHY. No em dashes or exclamation marks in UI copy. Sentence case.
- Git already exists (Plan 1 initialised it). Every task ends in a Conventional Commits commit.
- **Line numbers in this plan are as of 2026-08-14, before Plan 1's edits landed.** Every "Modify" step also quotes the exact anchor text to search for. Trust the anchor, not the number.
- Order note: the brief lists tests (A), strict concurrency (B), error severity (C), performance (D). This plan is written A, then C, then B, then D. C changes `AudioPlaying.onError`'s signature and B has to make that same signature `@Sendable`; doing C first means those files are touched once rather than twice.
- **Execution order across plans:** run Parts 1, 2 and 4 (Tasks 1-11 and 18-21) here, straight after Plan 1. **Hold Part 3 (Tasks 12-17) back until Plans 3 and 4 are finished** — it is the last work in the programme. Part 3 flips the package to `.swiftLanguageMode(.v6)` and deletes the `mode` constant, which Plans 3 and 4 still edit and depend on. Part 4 does not depend on Part 3, so running Part 4 first costs nothing. The full reasoning is in the banner at the head of Part 3.

---

## File Structure

| File | Responsibility |
|---|---|
| `Package.swift` | Adds `KodaTestSupport` plus seven test targets; later flips every target to `.v6` |
| `Tests/Fixtures/make-fixtures.sh` | Generates all audio fixtures with ffmpeg, idempotent, stamped |
| `Sources/KodaTestSupport/Fixtures.swift` | Locates ffmpeg, runs the script once per process, hands out fixture URLs |
| `Sources/KodaTestSupport/TempDirectory.swift` | Disposable directory helper used by store, scanner and artwork tests |
| `Tests/KodaScannerTests/CountingMetadataReader.swift` | `ArtworkOptionalMetadataReading` decorator that counts reads, proves the rescan skip |
| `Sources/KodaTestSupport/FakeAudioPlayer.swift` | In-memory `AudioPlaying` used by the AppModel severity tests |
| `Tests/KodaTests/CoreModelTests.swift` | Existing core model tests, converted from XCTest to swift-testing |
| `Tests/KodaMetadataTests/MetadataFixtureTests.swift` | FLAC, MP3, ALAC and untagged assertions against the fixtures |
| `Tests/KodaLibraryTests/LibraryStoreTests.swift` | Upsert idempotency, album and artist grouping, diacritic-folded search |
| `Tests/KodaAudioTests/AudioEngineOfflineTests.swift` | Pitch trap, ReplayGain ratio, gapless join, position after seek |
| `Tests/KodaScannerTests/ScannerRescanTests.swift` | Incremental skip, real deletion, unreachable volume must not delete |
| `Tests/KodaArtworkTests/ArtworkCacheTests.swift` | Content-addressed key stability, single-flight decode coalescing |
| `Tests/KodaUITests/EngineErrorSeverityTests.swift` | A non-fatal engine error must not stop playback |
| `Tests/KodaPerformanceTests/PerformanceTests.swift` | Scan throughput, 100k load, search latency, resident memory |
| `Sources/KodaAudio/AudioEngine.swift` | Gains `enableOfflineRendering` / `renderOffline`; error call sites get severities |
| `Sources/KodaCore/Contracts.swift` | Gains `PlaybackError` and `PlaybackErrorSeverity`; `onError` carries them |
| `Sources/KodaUI/AppModel.swift` | Gains an injectable initialiser; splits fatal from non-fatal handling |
| `Sources/Koda/LaunchBench.swift` | Prints one launch-timing line when `KODA_BENCH_LAUNCH=1` |
| `Scripts/make-perf-corpus.sh` | Builds a real 1,000-file audio corpus with varied tags |
| `Scripts/bench-launch.sh` | Times cold launch of the built `.app` five times, reports the median |

---

## Part 1 — A real regression suite (brief A)

### Task 1: Make the test suite compile again

Today `swift test` cannot build. `Tests/KodaTests/CoreModelTests.swift` starts with `import XCTest`, and this machine has no XCTest. The suite must be swift-testing throughout before anything else is added to it.

**Files:**
- Modify: `Tests/KodaTests/CoreModelTests.swift:1-51` (whole file, anchor: `import XCTest`)
- Test: `Tests/KodaTests/CoreModelTests.swift`

**Interfaces:**
- Consumes: `kodaSortKey(_:)`, `Album.key(albumArtist:album:)`, `Codec.from(fileExtension:)`, `Track.formatBadge`, `Double.asTimecode` from `KodaCore`.
- Produces: a `swift test` invocation that builds. Nothing else in this plan works until it does.

**If Plan 1 has already run, this task is mostly done.** Plan 1's Task 2 converts `CoreModelTests.swift` to swift-testing and adds `KodaUI` to the test target. Check first: `grep -rl "import XCTest" Tests/ || echo "clean"`. If it prints `clean` and `swift test` builds, tick every step below and move to Task 2 without changing anything. The steps stand as written only for the case where this plan is being run against a repository where Plan 1's Task 2 did not happen.

- [ ] **Step 1: Confirm the failure you are fixing**
  Run: `swift test 2>&1 | grep "no such module"`
  Expected output: `error: no such module 'XCTest'` — *unless* Plan 1's Task 2 already ran, in which case it prints nothing and `swift test` builds, and that is the correct state. Only if it prints nothing **and** `swift test` still fails to build should you run `rm -rf .build/arm64-apple-macosx/debug/KodaMusicPackageTests.xctest` and try again, because a stale binary hides the problem.

- [ ] **Step 2: Rewrite the file in swift-testing**
  Replace the entire contents of `Tests/KodaTests/CoreModelTests.swift` with:
  ```swift
  import Testing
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
          #expect(a == b, "album keys should be case-insensitive")
          #expect(a != c, "same title by a different album artist is a different album")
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

          // bitDepth is nil for MP3 and ALAC. The badge must degrade, not print "0".
          let lossy = Track(id: 2, url: URL(fileURLWithPath: "/a.mp3"), title: "t", artist: "a",
                            albumArtist: "a", album: "al", duration: 100,
                            sampleRate: 44100, bitDepth: nil, codec: .mp3)
          #expect(lossy.formatBadge == "MP3 44.1")
      }
  }
  ```
  If Plan 1 left any other file under `Tests/` that imports XCTest, convert it the same way in this step: `XCTAssertEqual(a, b)` becomes `#expect(a == b)`, `XCTAssertTrue(x)` becomes `#expect(x)`, `func testFoo()` becomes `@Test func foo()`, and the `XCTestCase` class becomes a `struct` in a `@Suite`.

- [ ] **Step 3: Run the suite**
  Run: `swift test --filter CoreModelTests`
  Expected: builds, and 5 tests pass. The runner banner reads `Testing Library Version: 124.4`.

- [ ] **Step 4: Commit**
  ```bash
  git add -A && git commit -m "test: convert the core suite from XCTest to swift-testing

  Command Line Tools ship no XCTest.framework, so every XCTest file failed to
  compile and swift test was passing off a stale binary."
  ```

---

### Task 2: Reproducible fixtures and the test-support target

Every fixture this suite asserts against is generated by ffmpeg at test time into `.build/koda-fixtures`. Nothing is read from a scratch directory and no binary is committed. The exact values asserted later in the plan were measured against files produced by this exact script on 2026-08-14.

**Files:**
- Create: `Tests/Fixtures/make-fixtures.sh`
- Create: `Sources/KodaTestSupport/Fixtures.swift`
- Create: `Sources/KodaTestSupport/TempDirectory.swift`
- Modify: `Package.swift:20-56` (anchor: `.target(name: "KodaCore", swiftSettings: mode),`)
- Test: `Tests/KodaTests/FixtureGenerationTests.swift`

**Interfaces:**
- Produces:
  - `public enum Fixtures` with `static var isAvailable: Bool`, `static func url(_ name: String) throws -> URL`, `static func directory() throws -> URL`, `static let ffmpegPath: String?`
  - `public struct TempDirectory` with `init() throws`, `let url: URL`, `func remove()`
  - Fixture names: `cover.png`, `plain.flac`, `cover.flac`, `tagged.mp3`, `tagged.m4a`, `untagged.flac`, `tone660-48k.wav`, `toneA-440-44k.wav`, `toneB-880-48k.wav`, `tone10s.wav`
  - SPM target `KodaTestSupport` (a plain library target; it is never a dependency of `Koda`)

- [ ] **Step 1: Write the failing test**
  Create `Tests/KodaTests/FixtureGenerationTests.swift`:
  ```swift
  import Testing
  import Foundation
  import KodaTestSupport

  @Suite("Fixture generation", .serialized)
  struct FixtureGenerationTests {

      @Test(.enabled(if: Fixtures.isAvailable))
      func everyFixtureIsGenerated() throws {
          let names = ["cover.png", "plain.flac", "cover.flac", "tagged.mp3", "tagged.m4a",
                       "untagged.flac", "tone660-48k.wav", "toneA-440-44k.wav",
                       "toneB-880-48k.wav", "tone10s.wav"]
          for name in names {
              let url = try Fixtures.url(name)
              let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
              #expect(size ?? 0 > 0, "\(name) was not generated")
          }
      }

      @Test(.enabled(if: Fixtures.isAvailable))
      func generationIsIdempotent() throws {
          let first = try Fixtures.url("cover.flac")
          let stamp = try FileManager.default
              .attributesOfItem(atPath: first.path)[.modificationDate] as? Date
          let second = try Fixtures.url("cover.flac")
          let stamp2 = try FileManager.default
              .attributesOfItem(atPath: second.path)[.modificationDate] as? Date
          // A second call must not rebuild: the stamp file short-circuits the script.
          #expect(stamp == stamp2)
      }

      @Test func temporaryDirectoryIsRemovable() throws {
          let temp = try TempDirectory()
          let path = temp.url.path
          #expect(FileManager.default.fileExists(atPath: path))
          temp.remove()
          #expect(!FileManager.default.fileExists(atPath: path))
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter FixtureGenerationTests`
  Expected: FAIL at build time with `error: no such module 'KodaTestSupport'`.

- [ ] **Step 3: Write the fixture script**
  Create `Tests/Fixtures/make-fixtures.sh` and `chmod +x` it:
  ```bash
  #!/bin/bash
  # Generates every audio fixture the suite asserts against. Idempotent: a stamp file
  # short-circuits the whole script, so the 10 ffmpeg runs happen once per checkout.
  #
  # Bump STAMP when you change any command in here, or stale fixtures survive.
  set -euo pipefail

  OUT="${1:?usage: make-fixtures.sh <output-dir> [ffmpeg-path]}"
  FF="${2:-ffmpeg}"
  STAMP="$OUT/.stamp-v1"

  if [ -f "$STAMP" ]; then exit 0; fi
  mkdir -p "$OUT"
  cd "$OUT"

  # lavfi's `sine` source is only about -18 dBFS in ffmpeg 8, so every tone here comes
  # from `aevalsrc` at a stated amplitude of 0.5 instead. The audio tests assert on RMS
  # ratios, so the amplitude has to be a known number rather than a surprise.
  tone() { # tone <freq> <rate> <seconds> <outfile>
    "$FF" -v error -y -f lavfi \
      -i "aevalsrc=0.5*sin(2*PI*$1*t):s=$2:d=$3:c=stereo" -c:a pcm_s16le "$4"
  }

  FLAC_TAGS=(-metadata TITLE="Jóga" -metadata ARTIST="Björk" -metadata ALBUM="Homogenic"
             -metadata ALBUMARTIST="Björk" -metadata TRACKNUMBER=5 -metadata DATE=1997
             -metadata REPLAYGAIN_TRACK_GAIN="-6.42 dB"
             -metadata REPLAYGAIN_TRACK_PEAK="0.988000")

  # 240x240 solid PNG, 744 bytes. Used as the embedded cover in three containers, so the
  # same bytes must come back out of all three.
  "$FF" -v error -y -f lavfi -i "color=c=#1E6F5C:s=240x240:d=1" -frames:v 1 cover.png

  # FLAC, 48 kHz 16-bit stereo, exactly 144000 samples = 3.000s.
  "$FF" -v error -y -f lavfi -i "aevalsrc=0.5*sin(2*PI*440*t):s=48000:d=3:c=stereo" \
    -af aformat=sample_fmts=s16 "${FLAC_TAGS[@]}" plain.flac

  # The same FLAC with a native type-6 PICTURE block. Verified with xxd: block type 0x06
  # sits immediately after STREAMINFO. No system API can read it, which is why KodaMetadata
  # has its own parser.
  "$FF" -v error -y -i plain.flac -i cover.png -map 0:a -map 1:v -c:a copy -c:v copy \
    -disposition:v attached_pic "${FLAC_TAGS[@]}" cover.flac

  # MP3 with ID3v2.3 and an APIC frame. Two passes: lame first, then attach the cover,
  # because ffmpeg will not encode audio and copy an attached picture in one go.
  MP3_TAGS=(-metadata title="Jóga" -metadata artist="Björk" -metadata album="Homogenic"
            -metadata track=5 -metadata date=1997)
  "$FF" -v error -y -f lavfi -i "aevalsrc=0.5*sin(2*PI*440*t):s=44100:d=3:c=stereo" \
    -c:a libmp3lame -b:a 192k -id3v2_version 3 "${MP3_TAGS[@]}" mp3-audio.tmp.mp3
  "$FF" -v error -y -i mp3-audio.tmp.mp3 -i cover.png -map 0:a -map 1:v -c:a copy -c:v copy \
    -disposition:v attached_pic -id3v2_version 3 "${MP3_TAGS[@]}" tagged.mp3
  rm -f mp3-audio.tmp.mp3

  # ALAC in MP4 with iTunes-style atoms, including a track pair (5 of 12).
  "$FF" -v error -y -f lavfi -i "aevalsrc=0.5*sin(2*PI*440*t):s=44100:d=3:c=stereo" \
    -i cover.png -map 0:a -map 1:v -ac 2 -c:a alac -c:v copy -disposition:v attached_pic \
    -metadata title="Jóga" -metadata artist="Björk" -metadata album="Homogenic" \
    -metadata album_artist="Björk" -metadata track=5/12 -metadata date=1997 tagged.m4a

  # A file with no tags at all. Real libraries are full of them.
  "$FF" -v error -y -f lavfi -i "aevalsrc=0.5*sin(2*PI*1000*t):s=44100:d=1:c=stereo" \
    -map_metadata -1 -fflags +bitexact -c:a flac untagged.flac

  # Tones for the audio engine. 660 at 48k is the pitch trap: rendered through a 44.1k
  # graph by memcpy instead of a converter it comes out at 606.375 Hz.
  tone 660 48000 2  tone660-48k.wav
  tone 440 44100 1  toneA-440-44k.wav
  tone 880 48000 1  toneB-880-48k.wav
  tone 440 48000 10 tone10s.wav

  touch "$STAMP"
  ```

- [ ] **Step 4: Write the support target**
  Create `Sources/KodaTestSupport/Fixtures.swift`:
  ```swift
  import Foundation

  /// Audio fixtures, generated on demand by `Tests/Fixtures/make-fixtures.sh`.
  ///
  /// Generated rather than committed so the suite has no binary blobs, and cached in
  /// `.build/koda-fixtures` so the ten ffmpeg runs happen once per checkout rather than
  /// once per test run.
  public enum Fixtures {

      public enum FixtureError: Error, CustomStringConvertible {
          case ffmpegMissing
          case generationFailed(String)

          public var description: String {
              switch self {
              case .ffmpegMissing:
                  return "ffmpeg was not found. Install it with: brew install ffmpeg"
              case .generationFailed(let log):
                  return "make-fixtures.sh failed:\n\(log)"
              }
          }
      }

      /// Homebrew first: that is where it is on this machine.
      public static let ffmpegPath: String? = {
          for candidate in ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
          where FileManager.default.isExecutableFile(atPath: candidate) {
              return candidate
          }
          return nil
      }()

      public static var isAvailable: Bool { ffmpegPath != nil }

      /// Sources/KodaTestSupport/Fixtures.swift -> Sources/KodaTestSupport -> Sources -> root.
      public static let packageRoot: URL = URL(fileURLWithPath: #filePath)
          .deletingLastPathComponent()
          .deletingLastPathComponent()
          .deletingLastPathComponent()

      private static let outputDirectory = packageRoot
          .appendingPathComponent(".build", isDirectory: true)
          .appendingPathComponent("koda-fixtures", isDirectory: true)

      private static let lock = NSLock()
      private static var generated = false

      /// Runs the generator at most once per test process. The script itself is also
      /// idempotent, so two processes racing here cost one wasted run, never a corrupt file.
      @discardableResult
      public static func directory() throws -> URL {
          lock.lock()
          defer { lock.unlock() }
          if generated { return outputDirectory }
          guard let ffmpeg = ffmpegPath else { throw FixtureError.ffmpegMissing }

          let script = packageRoot
              .appendingPathComponent("Tests/Fixtures/make-fixtures.sh", isDirectory: false)
          let process = Process()
          process.executableURL = URL(fileURLWithPath: "/bin/bash")
          process.arguments = [script.path, outputDirectory.path, ffmpeg]
          let pipe = Pipe()
          process.standardOutput = pipe
          process.standardError = pipe
          try process.run()
          // Drain before waiting: a full pipe buffer would deadlock the child.
          let log = pipe.fileHandleForReading.readDataToEndOfFile()
          process.waitUntilExit()
          guard process.terminationStatus == 0 else {
              throw FixtureError.generationFailed(String(decoding: log, as: UTF8.self))
          }
          generated = true
          return outputDirectory
      }

      public static func url(_ name: String) throws -> URL {
          try directory().appendingPathComponent(name, isDirectory: false)
      }
  }
  ```
  Create `Sources/KodaTestSupport/TempDirectory.swift`:
  ```swift
  import Foundation

  /// A disposable directory. Tests that write files use one of these rather than the
  /// package directory, so a failed run never leaves rubbish in the checkout.
  public struct TempDirectory {
      public let url: URL

      public init(prefix: String = "koda-test") throws {
          url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
              .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
          try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      }

      public func file(_ name: String) -> URL {
          url.appendingPathComponent(name, isDirectory: false)
      }

      public func subdirectory(_ name: String) throws -> URL {
          let sub = url.appendingPathComponent(name, isDirectory: true)
          try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
          return sub
      }

      public func remove() {
          try? FileManager.default.removeItem(at: url)
      }
  }
  ```

- [ ] **Step 5: Declare the target**
  In `Package.swift`, immediately after the `.target(name: "KodaCore", swiftSettings: mode),` line, add:
  ```swift
        // Test helpers only. Deliberately not a dependency of Koda, so nothing in here
        // can end up in the shipping app.
        .target(name: "KodaTestSupport", dependencies: ["KodaCore"], swiftSettings: mode),
  ```
  and **append** `"KodaTestSupport"` to the `KodaTests` target's existing `dependencies` array. Do not retype the array: Plan 1's Task 2 added `"KodaUI"` to it, and dropping that breaks `NavigatorTests`, `UITokenTests` and `TrackDragTests`. After the append it reads:
  ```swift
            dependencies: ["KodaCore", "KodaMetadata", "KodaLibrary", "KodaAudio", "KodaUI", "KodaTestSupport"],
  ```

- [ ] **Step 6: Run test to verify it passes**
  Run: `swift test --filter FixtureGenerationTests`
  Expected: 3 tests pass. First run takes a few seconds while ffmpeg works; the second is instant.
  Then confirm the fixtures are real: `ls -la .build/koda-fixtures` should list ten files, `cover.png` at 744 bytes.

- [ ] **Step 7: Commit**
  ```bash
  git add -A && git commit -m "test: add KodaTestSupport and reproducible ffmpeg fixtures"
  ```

---

### Task 3: KodaMetadata regression tests

Every number in this task was measured on 2026-08-14 by running `MetadataReader` against fixtures produced by the Task 2 script. They are not estimates. In particular the FLAC duration is **exactly 3.000**, not 3.030: FLAC durations come from STREAMINFO, and `AVURLAsset.duration` reports the block-padded length. If someone later "simplifies" the reader onto `AVURLAsset`, this test is what catches it.

**Files:**
- Create: `Tests/KodaMetadataTests/MetadataFixtureTests.swift`
- Modify: `Package.swift` (anchor: `.testTarget(`) to add the `KodaMetadataTests` target
- Test: `Tests/KodaMetadataTests/MetadataFixtureTests.swift`

**Interfaces:**
- Consumes: `Fixtures.url(_:)`, `Fixtures.isAvailable` from Task 2; `MetadataReader().read(url:)` and `read(url:includeArtwork:)` from `KodaMetadata`; `RawMetadata`, `Codec` from `KodaCore`.
- Produces: SPM target `KodaMetadataTests`.

- [ ] **Step 1: Write the failing test**
  Create `Tests/KodaMetadataTests/MetadataFixtureTests.swift`:
  ```swift
  import Testing
  import Foundation
  import KodaCore
  import KodaTestSupport
  @testable import KodaMetadata

  @Suite("Metadata fixtures", .enabled(if: Fixtures.isAvailable))
  struct MetadataFixtureTests {

      private let reader = MetadataReader()

      /// FLAC is the format nothing else can read: macOS exposes Vorbis comments only
      /// under an undocumented keyspace, commonMetadata comes back empty, and the
      /// embedded PICTURE block is unreachable through every system API. All of this
      /// comes out of KodaMetadata's own parser.
      @Test func flacCarriesTagsArtworkAndAnExactDuration() throws {
          let meta = try reader.read(url: try Fixtures.url("cover.flac"))

          #expect(meta.codec == .flac)
          #expect(meta.title == "Jóga")
          #expect(meta.artist == "Björk")
          #expect(meta.albumArtist == "Björk")
          #expect(meta.album == "Homogenic")
          #expect(meta.trackNumber == 5)
          #expect(meta.year == 1997)

          // EXACT. STREAMINFO says 144000 samples at 48000 Hz. AVURLAsset would say
          // 3.030 here because it rounds up to a whole block, which is why it is never
          // allowed to answer for FLAC or MP3.
          #expect(meta.duration == 3.0)
          #expect(meta.sampleRate == 48000)
          #expect(meta.bitDepth == 16)
          #expect(meta.channels == 2)

          #expect(meta.replayGainTrackGain == -6.42)
          let peak = try #require(meta.replayGainTrackPeak)
          #expect(abs(peak - 0.988) < 1e-9)

          // The native type-6 PICTURE block, which no system API can see.
          let art = try #require(meta.artworkData, "the embedded cover was not returned")
          #expect(art.count == 744)
          #expect(Array(art.prefix(4)) == [0x89, 0x50, 0x4E, 0x47], "not a PNG")
      }

      @Test func flacWithoutAPictureBlockReturnsNoArtwork() throws {
          let meta = try reader.read(url: try Fixtures.url("plain.flac"))
          #expect(meta.codec == .flac)
          #expect(meta.duration == 3.0)
          #expect(meta.replayGainTrackGain == -6.42)
          #expect(meta.artworkData == nil)
      }

      /// includeArtwork: false is what a library scan uses. It must still return the tags
      /// and must not pay for the cover.
      @Test func bulkReadSkipsArtwork() throws {
          let meta = try reader.read(url: try Fixtures.url("cover.flac"), includeArtwork: false)
          #expect(meta.title == "Jóga")
          #expect(meta.artworkData == nil)
      }

      /// MP3 artwork comes from the ID3 APIC frame: kAudioFilePropertyAlbumArtwork is
      /// unsupported for MP3 entirely.
      @Test func mp3CarriesID3TagsAndAPICArtwork() throws {
          let meta = try reader.read(url: try Fixtures.url("tagged.mp3"))

          #expect(meta.codec == .mp3)
          #expect(meta.title == "Jóga")
          #expect(meta.artist == "Björk")
          #expect(meta.album == "Homogenic")
          #expect(meta.trackNumber == 5)
          #expect(meta.year == 1997)
          #expect(meta.sampleRate == 44100)
          // AVAudioFile reports bitsPerChannel = 0 for MP3, so this stays nil rather
          // than printing "MP3 0/44.1" in the format badge.
          #expect(meta.bitDepth == nil)
          #expect(meta.channels == 2)
          // From the packet table, not AVURLAsset, which pads to 3.030 here.
          #expect(abs(meta.duration - 3.0) < 0.005)

          let art = try #require(meta.artworkData)
          #expect(art.count == 744)
          #expect(Array(art.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
      }

      @Test func alacCarriesITunesAtoms() throws {
          let meta = try reader.read(url: try Fixtures.url("tagged.m4a"))

          #expect(meta.codec == .alac)
          #expect(meta.title == "Jóga")
          #expect(meta.artist == "Björk")
          #expect(meta.albumArtist == "Björk")
          #expect(meta.album == "Homogenic")
          #expect(meta.trackNumber == 5)
          // The "5/12" track pair has to split, not land as 512 or nil.
          #expect(meta.trackTotal == 12)
          #expect(meta.year == 1997)
          #expect(meta.sampleRate == 44100)
          #expect(meta.bitDepth == 16)
          #expect(abs(meta.duration - 3.0) < 0.005)
          #expect(try #require(meta.artworkData).count == 744)
      }

      /// A file with no tags at all is normal. The reader must return the physical
      /// format and leave every text field nil; the library decides the fallbacks.
      @Test func untaggedFileReadsAsFormatOnly() throws {
          let meta = try reader.read(url: try Fixtures.url("untagged.flac"))

          #expect(meta.title == nil)
          #expect(meta.artist == nil)
          #expect(meta.albumArtist == nil)
          #expect(meta.album == nil)
          #expect(meta.trackNumber == nil)
          #expect(meta.year == nil)
          #expect(meta.genre == nil)
          #expect(meta.artworkData == nil)
          #expect(meta.replayGainTrackGain == nil)

          #expect(meta.codec == .flac)
          #expect(meta.duration == 1.0)
          #expect(meta.sampleRate == 44100)
          #expect(meta.bitDepth == 16)
          #expect(meta.channels == 2)
      }

      @Test func wavReadsWithoutTags() throws {
          let meta = try reader.read(url: try Fixtures.url("tone660-48k.wav"))
          #expect(meta.codec == .wav)
          #expect(meta.duration == 2.0)
          #expect(meta.sampleRate == 48000)
          #expect(meta.bitDepth == 16)
          #expect(meta.channels == 2)
      }

      @Test func unreadableFileThrows() throws {
          let temp = try TempDirectory()
          defer { temp.remove() }
          let bogus = temp.file("not-audio.flac")
          try Data("this is not a FLAC file".utf8).write(to: bogus)
          #expect(throws: (any Error).self) { try reader.read(url: bogus) }
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter MetadataFixtureTests`
  Expected: FAIL with `warning: No matching test cases were run` because no such target exists yet. (SwiftPM will not have built the file at all.)

- [ ] **Step 3: Declare the target**
  In `Package.swift`, after the existing `.testTarget(name: "KodaTests", ...)` entry, add:
  ```swift
        .testTarget(
            name: "KodaMetadataTests",
            dependencies: ["KodaCore", "KodaMetadata", "KodaTestSupport"],
            swiftSettings: mode
        ),
  ```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter MetadataFixtureTests`
  Expected: 8 tests pass.

- [ ] **Step 5: Commit**
  ```bash
  git add -A && git commit -m "test: assert KodaMetadata against generated FLAC, MP3, ALAC and untagged fixtures"
  ```

---

### Task 4: KodaLibrary regression tests

`LibraryStore` is keyed on `path`, so importing the same file twice must update one row rather than making two. Albums and artists are derived by `GROUP BY`, never stored. Search matches a pre-folded `search_text` column one term at a time, which is what makes "bjork joga" find "Björk — Jóga".

**Files:**
- Create: `Tests/KodaLibraryTests/LibraryStoreTests.swift`
- Modify: `Package.swift` (anchor: `.testTarget(`) to add the `KodaLibraryTests` target
- Test: `Tests/KodaLibraryTests/LibraryStoreTests.swift`

**Interfaces:**
- Consumes: `LibraryStore(fileURL:)`, `open()`, `close()`, `upsert(url:metadata:artworkKey:fileSize:modifiedAt:fileID:)`, `allTracks()`, `albums()`, `artists()`, `tracks(inAlbum:)`, `search(_:limit:)`, `fileStamps()`, `trackCount()`, `deleteTracks(urls:)`; `TempDirectory` from Task 2.
- Produces: SPM target `KodaLibraryTests`.

- [ ] **Step 1: Write the failing test**
  Create `Tests/KodaLibraryTests/LibraryStoreTests.swift`:
  ```swift
  import Testing
  import Foundation
  import KodaCore
  import KodaTestSupport
  @testable import KodaLibrary

  @Suite("Library store")
  struct LibraryStoreTests {

      /// A store on its own disposable file. Every test gets a fresh one.
      private func makeStore() throws -> (LibraryStore, TempDirectory) {
          let temp = try TempDirectory(prefix: "koda-library")
          let store = LibraryStore(fileURL: temp.file("library.sqlite"))
          try store.open()
          return (store, temp)
      }

      private func metadata(title: String, artist: String, albumArtist: String? = nil,
                            album: String, track: Int? = nil, disc: Int? = nil,
                            year: Int? = nil, duration: Double = 240) -> RawMetadata {
          RawMetadata(title: title, artist: artist, albumArtist: albumArtist ?? artist,
                      album: album, trackNumber: track, discNumber: disc, year: year,
                      duration: duration, sampleRate: 44100, bitDepth: 16, channels: 2,
                      codec: .flac)
      }

      @Test func upsertIsIdempotentOnPath() throws {
          let (store, temp) = try makeStore()
          defer { store.close(); temp.remove() }

          let url = URL(fileURLWithPath: "/music/bjork/homogenic/05-joga.flac")
          let first = try store.upsert(url: url, metadata: metadata(title: "Jóga", artist: "Björk",
                                                                    album: "Homogenic", track: 5),
                                       artworkKey: "aabbccddee00",
                                       fileSize: 10_000,
                                       modifiedAt: Date(timeIntervalSince1970: 1_000),
                                       fileID: "v:abc#1")

          // Same path, edited tags and a new stamp: an update, not an insert.
          let second = try store.upsert(url: url, metadata: metadata(title: "Jóga (remaster)",
                                                                     artist: "Björk",
                                                                     album: "Homogenic", track: 5),
                                        artworkKey: "aabbccddee00",
                                        fileSize: 10_500,
                                        modifiedAt: Date(timeIntervalSince1970: 2_000),
                                        fileID: "v:abc#1")

          #expect(first.id == second.id, "the same path must keep its row id")
          #expect(try store.trackCount() == 1)

          let rows = try store.allTracks()
          #expect(rows.count == 1)
          #expect(rows[0].title == "Jóga (remaster)")
          #expect(rows[0].fileSize == 10_500)

          let stamps = try store.fileStamps()
          let stamp = try #require(stamps[url.path])
          #expect(stamp.trackID == first.id)
          #expect(stamp.size == 10_500)
          #expect(stamp.fileID == "v:abc#1")
          #expect(abs(stamp.modifiedAt.timeIntervalSince1970 - 2_000) < 0.001)
      }

      @Test func albumsGroupOnAlbumArtistAndTitle() throws {
          let (store, temp) = try makeStore()
          defer { store.close(); temp.remove() }

          // One compilation with three different track artists, keyed on its album artist.
          for (index, artist) in ["Marion Vale", "The Ellery", "Kite Season"].enumerated() {
              try store.upsert(url: URL(fileURLWithPath: "/music/comp/\(index).flac"),
                               metadata: metadata(title: "Track \(index)", artist: artist,
                                                  albumArtist: "Various Artists",
                                                  album: "Late Night", track: index + 1,
                                                  year: 2019, duration: 200),
                               artworkKey: "cover1", fileSize: 1, modifiedAt: .distantPast,
                               fileID: nil)
          }
          // A different album that happens to share the title.
          try store.upsert(url: URL(fileURLWithPath: "/music/vale/late.flac"),
                           metadata: metadata(title: "Late Night", artist: "Marion Vale",
                                              album: "Late Night", track: 1, year: 2021,
                                              duration: 300),
                           artworkKey: "cover2", fileSize: 1, modifiedAt: .distantPast,
                           fileID: nil)

          let albums = try store.albums()
          #expect(albums.count == 2, "a compilation is one album, and a shared title is not")

          let compilation = try #require(
              albums.first { $0.id == Album.key(albumArtist: "Various Artists", album: "Late Night") })
          #expect(compilation.title == "Late Night")
          #expect(compilation.artist == "Various Artists")
          #expect(compilation.trackCount == 3)
          #expect(compilation.duration == 600)
          #expect(compilation.artworkKey == "cover1")
          #expect(compilation.year == 2019)

          // Tracks inside an album come back in disc then track order.
          let tracks = try store.tracks(inAlbum: compilation.id)
          #expect(tracks.map(\.trackNumber) == [1, 2, 3])

          let artists = try store.artists()
          #expect(artists.count == 2, "artists are grouped by album artist")
          let vale = try #require(artists.first { $0.name == "Marion Vale" })
          #expect(vale.albumCount == 1)
          #expect(vale.trackCount == 1)
      }

      /// The case the design doc calls out by name.
      @Test func searchFoldsDiacriticsAndMatchesTermByTerm() throws {
          let (store, temp) = try makeStore()
          defer { store.close(); temp.remove() }

          try store.upsert(url: URL(fileURLWithPath: "/music/bjork/joga.flac"),
                           metadata: metadata(title: "Jóga", artist: "Björk",
                                              album: "Homogenic", track: 5),
                           artworkKey: nil, fileSize: 1, modifiedAt: .distantPast, fileID: nil)
          try store.upsert(url: URL(fileURLWithPath: "/music/vale/zephyr.flac"),
                           metadata: metadata(title: "Zephyr", artist: "Marion Vale",
                                              album: "Cold Coast", track: 1),
                           artworkKey: nil, fileSize: 1, modifiedAt: .distantPast, fileID: nil)

          // Unaccented, lowercase, two words, and the punctuation between them in the
          // real metadata never has to line up.
          #expect(try store.search("bjork joga", limit: 10).map(\.title) == ["Jóga"])
          #expect(try store.search("BJÖRK", limit: 10).count == 1)
          #expect(try store.search("homogenic", limit: 10).count == 1)
          #expect(try store.search("joga bjork", limit: 10).count == 1, "term order must not matter")
          #expect(try store.search("bjork zephyr", limit: 10).isEmpty, "terms are ANDed")
          #expect(try store.search("zzz", limit: 10).isEmpty)
          #expect(try store.search("   ", limit: 10).isEmpty)
          #expect(try store.search("bjork", limit: 0).isEmpty)
      }

      @Test func deleteRemovesOnlyTheNamedRows() throws {
          let (store, temp) = try makeStore()
          defer { store.close(); temp.remove() }

          let keep = URL(fileURLWithPath: "/music/a.flac")
          let drop = URL(fileURLWithPath: "/music/b.flac")
          for url in [keep, drop] {
              try store.upsert(url: url,
                               metadata: metadata(title: url.lastPathComponent, artist: "A",
                                                  album: "B"),
                               artworkKey: nil, fileSize: 1, modifiedAt: .distantPast, fileID: nil)
          }
          try store.deleteTracks(urls: [drop])
          #expect(try store.trackCount() == 1)
          #expect(try store.allTracks().map(\.url) == [keep])
          // Deleting nothing is a no-op, not an error.
          try store.deleteTracks(urls: [])
          #expect(try store.trackCount() == 1)
      }

      /// A reader is allowed to return nothing but a duration. The store, not the view,
      /// decides what an untagged file is called.
      @Test func untaggedTrackGetsDisplayFallbacks() throws {
          let (store, temp) = try makeStore()
          defer { store.close(); temp.remove() }

          let url = URL(fileURLWithPath: "/music/loose/mystery-take.flac")
          let bare = RawMetadata(duration: 61, sampleRate: 44100, channels: 2, codec: .flac)
          let track = try store.upsert(url: url, metadata: bare, artworkKey: nil,
                                       fileSize: 1, modifiedAt: .distantPast, fileID: nil)
          #expect(track.title == "mystery-take")
          #expect(track.artist == "Unknown Artist")
          #expect(track.albumArtist == "Unknown Artist")
          #expect(track.album == "Unknown Album")
      }

      @Test func closedStoreThrowsRatherThanCrashing() throws {
          let temp = try TempDirectory(prefix: "koda-library")
          defer { temp.remove() }
          let store = LibraryStore(fileURL: temp.file("library.sqlite"))
          #expect(throws: (any Error).self) { try store.allTracks() }
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter LibraryStoreTests`
  Expected: FAIL with `warning: No matching test cases were run` because the target does not exist yet.

- [ ] **Step 3: Declare the target**
  In `Package.swift`, after the `KodaMetadataTests` entry, add:
  ```swift
        .testTarget(
            name: "KodaLibraryTests",
            dependencies: ["KodaCore", "KodaLibrary", "KodaTestSupport"],
            swiftSettings: mode
        ),
  ```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter LibraryStoreTests`
  Expected: 6 tests pass.

- [ ] **Step 5: Commit**
  ```bash
  git add -A && git commit -m "test: cover upsert idempotency, album grouping and folded search in KodaLibrary"
  ```

---

### Task 5: An offline rendering seam in AudioEngine

Audio assertions have to be deterministic, which means the graph must render on demand into a buffer rather than in real time to a speaker. `AVAudioEngine` offers exactly that with `enableManualRenderingMode(.offline:format:maximumFrameCount:)`.

**There is one trap and it will stop you dead.** `AudioEngine.init()` ends with `engine.prepare()`, which *initialises* the graph, and `enableManualRenderingMode` on an initialised engine throws `AVAudioEngineManualRenderingErrorInitialized`, **error code -80801**. Measured on this machine:

```
enable after prepare: FAILED -80801
enable after stop:    OK
```

So the seam calls `engine.stop()` first. Do not remove `prepare()` from `init` to work around it: it is there so the first `play()` in the real app does not pay for graph initialisation.

The second reason this belongs in the engine rather than the test is `pump()`. Buffers reach the player node only when `pump()` runs, and `pump()` is private and runs on the engine's serial feed queue. A test driving `engine.renderOffline` from outside would render silence the moment the 2 s prebuffer ran dry. `renderOffline(seconds:)` therefore pumps between chunks, and the 25 ms ticker is suppressed in offline mode so nothing races the caller.

**Files:**
- Modify: `Sources/KodaAudio/AudioEngine.swift:338` (anchor: the `// MARK: - Output devices` line; the new section goes immediately above it)
- Modify: `Sources/KodaAudio/AudioEngine.swift:683-688` (anchor: `private func setTicker(active: Bool) {`)
- Test: covered by Task 6

**Interfaces:**
- Produces:
  - `public func enableOfflineRendering(maximumFrameCount: AVAudioFrameCount = 4096) throws`
  - `public func renderOffline(seconds: Double) throws -> AVAudioPCMBuffer`
  - `public var isOfflineRendering: Bool { get }`

- [ ] **Step 1: Add the seam**
  Insert immediately above the `// MARK: - Output devices` mark in `Sources/KodaAudio/AudioEngine.swift`:
  ```swift
      // MARK: - Offline rendering
      //
      // A test seam, and the only way to assert on this engine's output deterministically:
      // real-time rendering to a device cannot be sampled reproducibly.

      /// True once `enableOfflineRendering()` has succeeded.
      public private(set) var isOfflineRendering = false

      /// Switch the graph to manual (offline) rendering. Call before `load`.
      ///
      /// `engine.stop()` first is not optional. `init` ends with `engine.prepare()`, which
      /// initialises the graph, and `enableManualRenderingMode` on an initialised engine
      /// throws AVAudioEngineManualRenderingErrorInitialized (-80801). Measured: fails
      /// after prepare, succeeds after stop.
      public func enableOfflineRendering(maximumFrameCount: AVAudioFrameCount = 4096) throws {
          try queue.sync {
              engine.stop()
              try engine.enableManualRenderingMode(.offline,
                                                   format: renderFormat,
                                                   maximumFrameCount: maximumFrameCount)
              isOfflineRendering = true
          }
      }

      /// Render `seconds` of audio and hand back every frame of it.
      ///
      /// Pumps the feed queue between chunks, because buffers only reach the player node
      /// through `pump()` and in offline mode there is no ticker running to call it.
      public func renderOffline(seconds: Double) throws -> AVAudioPCMBuffer {
          guard isOfflineRendering else { throw AudioEngineError.notRenderingOffline }
          let total = AVAudioFrameCount(max(0, seconds) * renderFormat.sampleRate)
          let format = engine.manualRenderingFormat
          guard total > 0,
                let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total),
                let scratch = AVAudioPCMBuffer(
                    pcmFormat: format, frameCapacity: engine.manualRenderingMaximumFrameCount)
          else { throw AudioEngineError.notRenderingOffline }

          var produced: AVAudioFrameCount = 0
          while produced < total {
              // tick() updates the clock, promotes a finished track and pumps.
              queue.sync { tick() }
              let want = min(engine.manualRenderingMaximumFrameCount, total - produced)
              let status = try engine.renderOffline(want, to: scratch)
              guard status == .success, scratch.frameLength > 0 else { break }
              let frames = Int(scratch.frameLength)
              for channel in 0..<Int(format.channelCount) {
                  guard let source = scratch.floatChannelData?[channel],
                        let destination = out.floatChannelData?[channel] else { break }
                  (destination + Int(produced)).update(from: source, count: frames)
              }
              produced += scratch.frameLength
          }
          out.frameLength = produced
          return out
      }

  ```

- [ ] **Step 2: Suppress the ticker offline**
  In the same file, change:
  ```swift
      private func setTicker(active: Bool) {
          startTickerIfNeeded()
  ```
  to:
  ```swift
      private func setTicker(active: Bool) {
          // Offline, `renderOffline` drives tick() itself. A 25 ms timer as well would
          // race the caller and make every measurement non-reproducible.
          if isOfflineRendering { return }
          startTickerIfNeeded()
  ```

- [ ] **Step 3: Add the error case**
  In the same file, add to `AudioEngineError`:
  ```swift
      case notRenderingOffline
  ```
  and to its `errorDescription` switch:
  ```swift
          case .notRenderingOffline:
              return "The audio engine is not in offline rendering mode."
  ```

- [ ] **Step 4: Verify it builds**
  Run: `swift build`
  Expected: `Build complete!` with no new warnings.

- [ ] **Step 5: Commit**
  ```bash
  git add -A && git commit -m "feat(audio): add an offline manual-rendering seam for deterministic tests

  enableManualRenderingMode throws -80801 on an engine that prepare() has already
  initialised, so the seam stops the engine first."
  ```

---

### Task 6: KodaAudio regression tests

The four properties this suite locks down are the four the design doc paid for in measurement. Every expected number below was produced by running this exact approach on 2026-08-14.

**Files:**
- Create: `Tests/KodaAudioTests/AudioEngineOfflineTests.swift`
- Modify: `Package.swift` (anchor: `.testTarget(`) to add the `KodaAudioTests` target
- Test: `Tests/KodaAudioTests/AudioEngineOfflineTests.swift`

**Interfaces:**
- Consumes: `AudioEngine(renderSampleRate:)`, `enableOfflineRendering()`, `renderOffline(seconds:)`, `load(url:gainDB:)`, `setNext(url:gainDB:)`, `seek(to:)`, `currentTime`, `duration`, `state`, `AudioEngine.linearGain(forDB:)` (internal, reached with `@testable`); `Fixtures.url(_:)`.
- Produces: SPM target `KodaAudioTests`.

- [ ] **Step 1: Write the failing test**
  Create `Tests/KodaAudioTests/AudioEngineOfflineTests.swift`:
  ```swift
  import Testing
  import Foundation
  import AVFoundation
  import KodaCore
  import KodaTestSupport
  @testable import KodaAudio

  /// Serialised: each test builds a real AVAudioEngine, and two of those rendering at
  /// once on one machine is a good way to get flaky numbers.
  @Suite("Audio engine offline", .serialized, .enabled(if: Fixtures.isAvailable))
  struct AudioEngineOfflineTests {

      // MARK: Signal helpers

      private func channel0(_ buffer: AVAudioPCMBuffer) -> [Float] {
          guard let data = buffer.floatChannelData?[0] else { return [] }
          return (0..<Int(buffer.frameLength)).map { data[$0] }
      }

      /// Zero-crossing frequency estimate. Exact enough for a pure tone and it needs no
      /// FFT: a 660 Hz tone measures 660.34 Hz over 0.8 s.
      private func frequency(_ samples: ArraySlice<Float>, rate: Double) -> Double {
          let values = Array(samples)
          guard values.count > 1 else { return 0 }
          var crossings = 0
          for i in 1..<values.count where (values[i - 1] < 0) != (values[i] < 0) { crossings += 1 }
          return Double(crossings) / 2.0 / (Double(values.count) / rate)
      }

      private func rms(_ samples: ArraySlice<Float>) -> Double {
          let values = Array(samples)
          guard !values.isEmpty else { return 0 }
          let sum = values.reduce(0.0) { $0 + Double($1) * Double($1) }
          return (sum / Double(values.count)).squareRoot()
      }

      /// Longest run of consecutive near-silent samples. A gapless join must not have one.
      private func longestSilentRun(_ samples: [Float], threshold: Float = 1e-5) -> Int {
          var run = 0, worst = 0
          for value in samples {
              if abs(value) < threshold { run += 1; worst = max(worst, run) } else { run = 0 }
          }
          return worst
      }

      // MARK: The pitch trap

      /// THE trap from the design doc: a 660 Hz tone recorded at 48 kHz, played through a
      /// graph pinned at 44.1 kHz. Copying file frames into an engine-format buffer
      /// produces no error, no gap, and 606.375 Hz (660 * 44100 / 48000). Only building
      /// buffers with file.processingFormat and running them through a stateful
      /// AVAudioConverter gives back 660 Hz. Measured through this seam: 660.34 Hz.
      @Test func toneKeepsItsPitchAcrossASampleRateChange() throws {
          let engine = AudioEngine(renderSampleRate: 44100)
          try engine.enableOfflineRendering()
          try engine.load(url: try Fixtures.url("tone660-48k.wav"), gainDB: nil)

          let buffer = try engine.renderOffline(seconds: 1.0)
          #expect(buffer.frameLength == 44100)

          let samples = channel0(buffer)
          let measured = frequency(samples[2000..<40000], rate: 44100)
          #expect(abs(measured - 660.0) < 2.0, "measured \(measured) Hz, expected 660")
          #expect(abs(measured - 606.375) > 10.0, "this is the memcpy failure mode")

          // The source is a 0.5-amplitude sine, so RMS is 0.5/sqrt(2) = 0.3536.
          #expect(abs(rms(samples[2000..<40000]) - 0.3536) < 0.01)
      }

      // MARK: ReplayGain

      /// -6.42 dB is 10^(-6.42/20) = 0.4775293 linear. The doc records a measured RMS
      /// ratio of 0.4775293 against 0.4775293 expected; through this seam the ratio comes
      /// out at 0.4775292863919006.
      @Test func replayGainAppliesAnExactLinearRatio() throws {
          #expect(abs(Double(AudioEngine.linearGain(forDB: -6.42)) - 0.4775293) < 1e-6)

          let plain = AudioEngine(renderSampleRate: 48000)
          try plain.enableOfflineRendering()
          try plain.load(url: try Fixtures.url("tone660-48k.wav"), gainDB: nil)
          let unity = channel0(try plain.renderOffline(seconds: 1.0))

          let gained = AudioEngine(renderSampleRate: 48000)
          try gained.enableOfflineRendering()
          try gained.load(url: try Fixtures.url("tone660-48k.wav"), gainDB: -6.42)
          let attenuated = channel0(try gained.renderOffline(seconds: 1.0))

          let ratio = rms(attenuated[2000..<40000]) / rms(unity[2000..<40000])
          #expect(abs(ratio - 0.4775293) < 0.001, "measured ratio \(ratio)")
      }

      @Test func corruptGainTagsAreClamped() {
          #expect(AudioEngine.linearGain(forDB: nil) == 1)
          #expect(AudioEngine.linearGain(forDB: .nan) == 1)
          // +12 dB ceiling and -60 dB floor: a bad tag must not blow up the output.
          #expect(AudioEngine.linearGain(forDB: 999) == AudioEngine.linearGain(forDB: 12))
          #expect(AudioEngine.linearGain(forDB: -999) == AudioEngine.linearGain(forDB: -60))
      }

      // MARK: The gapless join

      /// Track A is 1 s of 440 Hz at 44.1 kHz, track B is 1 s of 880 Hz at 48 kHz, and the
      /// graph runs at 48 kHz, so this crosses a rate change as well as a track change.
      /// Measured: 96000 frames, 440.2 Hz then 879.2 Hz, longest silent run 1 sample
      /// (which is just the sine crossing zero).
      @Test func nextTrackJoinsWithoutAGap() throws {
          let engine = AudioEngine(renderSampleRate: 48000)
          try engine.enableOfflineRendering()
          try engine.load(url: try Fixtures.url("toneA-440-44k.wav"), gainDB: nil)
          engine.setNext(url: try Fixtures.url("toneB-880-48k.wav"), gainDB: nil)

          let buffer = try engine.renderOffline(seconds: 2.0)
          #expect(buffer.frameLength == 96000, "two seconds at 48 kHz, with nothing dropped")

          let samples = channel0(buffer)
          let first = frequency(samples[2000..<40000], rate: 48000)
          let second = frequency(samples[60000..<90000], rate: 48000)
          #expect(abs(first - 440.0) < 3.0, "first track measured \(first) Hz")
          #expect(abs(second - 880.0) < 3.0, "second track measured \(second) Hz")

          // 8 samples is 0.17 ms. A real dropout is 2048 frames (42.67 ms).
          #expect(longestSilentRun(samples) <= 8, "there is a hole at the join")
          // The join itself sits at frame 48000. Full level either side of it.
          #expect(rms(samples[47000..<49000]) > 0.3)
      }

      // MARK: Position

      /// playerTime.sampleTime is one monotonic counter that never resets at a track
      /// change, so position comes from SegmentTimeline's explicit table. After a seek to
      /// 5 s plus 1 s of rendering the answer must be 6 s. Measured: 5.999999999999996.
      @Test func positionIsCorrectAfterASeek() throws {
          let engine = AudioEngine(renderSampleRate: 48000)
          try engine.enableOfflineRendering()
          try engine.load(url: try Fixtures.url("tone10s.wav"), gainDB: nil)
          #expect(engine.duration == 10.0)

          _ = try engine.renderOffline(seconds: 0.5)
          #expect(abs(engine.currentTime - 0.5) < 0.02, "before the seek: \(engine.currentTime)")

          engine.seek(to: 5.0)
          _ = try engine.renderOffline(seconds: 1.0)
          #expect(abs(engine.currentTime - 6.0) < 0.05, "after the seek: \(engine.currentTime)")
          #expect(engine.state == .playing)
      }

      @Test func seekPastTheEndClampsRatherThanThrows() throws {
          let engine = AudioEngine(renderSampleRate: 48000)
          try engine.enableOfflineRendering()
          try engine.load(url: try Fixtures.url("toneA-440-44k.wav"), gainDB: nil)
          engine.seek(to: 99)
          _ = try engine.renderOffline(seconds: 0.1)
          #expect(engine.currentTime <= engine.duration + 0.05)
      }

      @Test func pauseAndStopMoveTheState() throws {
          let engine = AudioEngine(renderSampleRate: 48000)
          try engine.enableOfflineRendering()
          try engine.load(url: try Fixtures.url("tone10s.wav"), gainDB: nil)
          _ = try engine.renderOffline(seconds: 0.25)
          #expect(engine.state == .playing)

          engine.pause()
          #expect(engine.state == .paused)
          let held = engine.currentTime
          #expect(held > 0)
          // Paused, the clock must hold rather than go to zero.
          #expect(engine.currentTime == held)

          engine.stop()
          #expect(engine.state == .stopped)
          #expect(engine.currentTime == 0)
      }

      @Test func loadingAnUnreadableFileThrows() throws {
          let temp = try TempDirectory()
          defer { temp.remove() }
          let bogus = temp.file("broken.wav")
          try Data("not audio".utf8).write(to: bogus)

          let engine = AudioEngine(renderSampleRate: 48000)
          try engine.enableOfflineRendering()
          #expect(throws: (any Error).self) { try engine.load(url: bogus, gainDB: nil) }
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter AudioEngineOfflineTests`
  Expected: FAIL with `warning: No matching test cases were run` because the target does not exist yet.

- [ ] **Step 3: Declare the target**
  In `Package.swift`, after the `KodaLibraryTests` entry, add:
  ```swift
        .testTarget(
            name: "KodaAudioTests",
            dependencies: ["KodaCore", "KodaAudio", "KodaTestSupport"],
            swiftSettings: mode
        ),
  ```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter AudioEngineOfflineTests`
  Expected: 8 tests pass. If `renderOffline` returns fewer frames than asked for, the ticker is still running: check Task 5 step 2 landed.

- [ ] **Step 5: Commit**
  ```bash
  git add -A && git commit -m "test: lock down the pitch trap, ReplayGain ratio, gapless join and seek position"
  ```

---

### Task 7: KodaScanner regression tests, including the safety case

The critical one is the last test. An ejected volume and a deleted file **both** raise `NSCocoaErrorDomain` 260. Treating 260 as "deleted" empties the user's library the moment they unplug a drive. `LibraryScanner` guards against that in three places: `runScan` filters roots through `kodaVolumeIsMounted` before anything else and bails if none survive, the walker sets an abort flag if the volume vanished mid-walk, and `removeDeletedTracks` re-checks every root before and after deciding. This test drives the first of those by taking the root away between scans, which is what an eject looks like to `statfs`.

**Files:**
- Create: `Tests/KodaScannerTests/CountingMetadataReader.swift`
- Create: `Tests/KodaScannerTests/ScannerRescanTests.swift`
- Modify: `Package.swift` (anchor: `.testTarget(`) to add the `KodaScannerTests` target
- Test: `Tests/KodaScannerTests/ScannerRescanTests.swift`

**Interfaces:**
- Consumes: `LibraryScanner(store:metadata:artwork:)`, `scan(folders:onProgress:)`, `ArtworkOptionalMetadataReading`; `LibraryStore`; `ArtworkCache(directory:)`; `MetadataReader`; `Fixtures`, `TempDirectory`.
- Produces: SPM target `KodaScannerTests`; `CountingMetadataReader` (test-local).

- [ ] **Step 1: Write the counting reader**
  Create `Tests/KodaScannerTests/CountingMetadataReader.swift`:
  ```swift
  import Foundation
  import KodaCore
  import KodaMetadata
  import KodaScanner

  /// Wraps the real reader and counts how many files it was asked to open.
  ///
  /// This is how the incremental rescan is proved: a scan that skips an unchanged file
  /// must not read it at all, and a counter is a fact where a progress callback is a race.
  /// Conforms to ArtworkOptionalMetadataReading so the scanner takes the same bulk path
  /// it takes in the app.
  final class CountingMetadataReader: ArtworkOptionalMetadataReading, @unchecked Sendable {
      private let inner = MetadataReader()
      private let lock = NSLock()
      private var count = 0

      var reads: Int {
          lock.lock(); defer { lock.unlock() }
          return count
      }

      func resetCount() {
          lock.lock(); count = 0; lock.unlock()
      }

      func read(url: URL) throws -> RawMetadata {
          lock.lock(); count += 1; lock.unlock()
          return try inner.read(url: url)
      }

      func read(url: URL, includeArtwork: Bool) throws -> RawMetadata {
          lock.lock(); count += 1; lock.unlock()
          return try inner.read(url: url, includeArtwork: includeArtwork)
      }
  }
  ```

- [ ] **Step 2: Write the failing test**
  Create `Tests/KodaScannerTests/ScannerRescanTests.swift`:
  ```swift
  import Testing
  import Foundation
  import KodaArtwork
  import KodaCore
  import KodaLibrary
  import KodaMetadata
  import KodaTestSupport
  @testable import KodaScanner

  @Suite("Scanner rescan", .serialized, .enabled(if: Fixtures.isAvailable))
  struct ScannerRescanTests {

      /// One temp tree: a music root with two real audio files, a store and an artwork
      /// cache, all disposable.
      private struct Rig {
          let temp: TempDirectory
          let root: URL
          let store: LibraryStore
          let reader: CountingMetadataReader
          let scanner: LibraryScanner
          let first: URL
          let second: URL

          func remove() {
              store.close()
              temp.remove()
          }
      }

      private func makeRig() throws -> Rig {
          let temp = try TempDirectory(prefix: "koda-scan")
          let root = try temp.subdirectory("Music")
          let album = root.appendingPathComponent("Homogenic", isDirectory: true)
          try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)

          let first = album.appendingPathComponent("01-joga.flac", isDirectory: false)
          let second = album.appendingPathComponent("02-joga.mp3", isDirectory: false)
          try FileManager.default.copyItem(at: try Fixtures.url("cover.flac"), to: first)
          try FileManager.default.copyItem(at: try Fixtures.url("tagged.mp3"), to: second)

          let store = LibraryStore(fileURL: temp.file("library.sqlite"))
          try store.open()
          let reader = CountingMetadataReader()
          let artwork = ArtworkCache(directory: try temp.subdirectory("artwork"))
          let scanner = LibraryScanner(store: store, metadata: reader, artwork: artwork)

          return Rig(temp: temp, root: root, store: store, reader: reader,
                     scanner: scanner, first: first, second: second)
      }

      private func scan(_ rig: Rig) async {
          await rig.scanner.scan(folders: [rig.root]) { _ in }
      }

      @Test func firstScanImportsEveryFile() async throws {
          let rig = try makeRig()
          defer { rig.remove() }

          await scan(rig)
          #expect(try rig.store.trackCount() == 2)
          #expect(rig.reader.reads >= 2)

          let titles = try rig.store.allTracks().map(\.title)
          #expect(titles.allSatisfy { $0 == "Jóga" }, "real tags were read: \(titles)")
          // The two files share one cover, so they share one artwork key.
          let keys = Set(try rig.store.allTracks().compactMap(\.artworkKey))
          #expect(keys.count == 1, "an album's tracks must share one cache entry")
      }

      /// Unchanged files are skipped on size, modification date and file identifier, so a
      /// rescan of an untouched library must not open a single file.
      @Test func rescanSkipsUnchangedFiles() async throws {
          let rig = try makeRig()
          defer { rig.remove() }

          await scan(rig)
          let stampsBefore = try rig.store.fileStamps()
          rig.reader.resetCount()

          await scan(rig)
          #expect(rig.reader.reads == 0, "an unchanged rescan read \(rig.reader.reads) files")
          #expect(try rig.store.trackCount() == 2)
          #expect(try rig.store.fileStamps() == stampsBefore, "rows were rewritten for nothing")
      }

      @Test func rescanRereadsAFileThatChanged() async throws {
          let rig = try makeRig()
          defer { rig.remove() }

          await scan(rig)
          rig.reader.resetCount()

          // Replace one file with a different one: new size, new modification date.
          try FileManager.default.removeItem(at: rig.second)
          try FileManager.default.copyItem(at: try Fixtures.url("untagged.flac"), to: rig.second)

          await scan(rig)
          #expect(rig.reader.reads >= 1, "the changed file was not re-read")
          #expect(try rig.store.trackCount() == 2, "it is still one row, updated in place")
      }

      @Test func aGenuinelyDeletedFileLosesItsRow() async throws {
          let rig = try makeRig()
          defer { rig.remove() }

          await scan(rig)
          #expect(try rig.store.trackCount() == 2)

          try FileManager.default.removeItem(at: rig.second)
          await scan(rig)

          #expect(try rig.store.trackCount() == 1)
          #expect(try rig.store.allTracks().map(\.url.lastPathComponent) == ["01-joga.flac"])
      }

      /// THE safety case. An unreachable root and a deleted file both surface as
      /// NSCocoaErrorDomain 260. Here the whole root is gone, which is what ejecting a
      /// drive looks like: statfs fails, so kodaVolumeIsMounted is false, so the scan
      /// must abort before the deletion pass rather than empty the library.
      @Test func anUnreachableVolumeMustNotDeleteAnything() async throws {
          let rig = try makeRig()
          defer { rig.remove() }

          await scan(rig)
          #expect(try rig.store.trackCount() == 2)

          // Take the root away without deleting anything the user owns.
          let parked = rig.temp.url.appendingPathComponent("Music-unmounted", isDirectory: true)
          try FileManager.default.moveItem(at: rig.root, to: parked)
          #expect(!kodaVolumeIsMounted(rig.root), "the test premise failed: the root is still reachable")

          await scan(rig)
          #expect(try rig.store.trackCount() == 2, "an ejected volume erased the library")

          // Plug it back in: the rows are still there and nothing is re-imported.
          try FileManager.default.moveItem(at: parked, to: rig.root)
          rig.reader.resetCount()
          await scan(rig)
          #expect(try rig.store.trackCount() == 2)
          #expect(rig.reader.reads == 0, "remounting must not force a full re-read")
      }

      @Test func nestedAndDuplicateRootsAreScannedOnce() throws {
          let outer = URL(fileURLWithPath: "/tmp/koda-roots/Music", isDirectory: true)
          let inner = URL(fileURLWithPath: "/tmp/koda-roots/Music/Live", isDirectory: true)
          let roots = LibraryScanner.canonicalRoots([outer, inner, outer])
          #expect(roots.count == 1, "a folder nested inside another must not be scanned twice")
      }
  }
  ```

- [ ] **Step 3: Run test to verify it fails**
  Run: `swift test --filter ScannerRescanTests`
  Expected: FAIL with `warning: No matching test cases were run` because the target does not exist yet.

- [ ] **Step 4: Declare the target**
  In `Package.swift`, after the `KodaAudioTests` entry, add:
  ```swift
        .testTarget(
            name: "KodaScannerTests",
            dependencies: ["KodaCore", "KodaScanner", "KodaLibrary", "KodaMetadata",
                           "KodaArtwork", "KodaTestSupport"],
            swiftSettings: mode
        ),
  ```

- [ ] **Step 5: Run test to verify it passes**
  Run: `swift test --filter ScannerRescanTests`
  Expected: 6 tests pass. If `anUnreachableVolumeMustNotDeleteAnything` fails, stop and treat it as a shipping bug, not a test bug: it means an eject can empty a real library.

- [ ] **Step 6: Commit**
  ```bash
  git add -A && git commit -m "test: prove the rescan skip and that an unreachable volume never deletes tracks"
  ```

---

### Task 8: KodaArtwork regression tests

Two promises the cache makes to the rest of the app. Identical bytes must give an identical key, or an album's twelve tracks cost twelve cache entries instead of one. And concurrent requests for one key must collapse into a single decode, or scrolling a grid decodes the same cover once per visible cell.

**Files:**
- Create: `Tests/KodaArtworkTests/ArtworkCacheTests.swift`
- Modify: `Package.swift` (anchor: `.testTarget(`) to add the `KodaArtworkTests` target
- Test: `Tests/KodaArtworkTests/ArtworkCacheTests.swift`

**Interfaces:**
- Consumes: `ArtworkCache(directory:thumbnailCapacity:fullCapacity:)`, `store(_:)`, `thumbnail(for:maxPixel:)`, `full(for:)`, `data(for:)`, `statistics()`, `ArtworkCache.key(for:)`, `ArtworkCache.bucket(_:)`, `ArtworkCache.sanitised(_:)`; `Fixtures`, `TempDirectory`.
- Produces: SPM target `KodaArtworkTests`.

- [ ] **Step 1: Write the failing test**
  Create `Tests/KodaArtworkTests/ArtworkCacheTests.swift`:
  ```swift
  import Testing
  import Foundation
  import KodaCore
  import KodaTestSupport
  @testable import KodaArtwork

  @Suite("Artwork cache", .serialized, .enabled(if: Fixtures.isAvailable))
  struct ArtworkCacheTests {

      private func makeCache() throws -> (ArtworkCache, TempDirectory) {
          let temp = try TempDirectory(prefix: "koda-artwork")
          return (ArtworkCache(directory: temp.url), temp)
      }

      /// Content addressing is the whole point: twelve tracks with the same cover must
      /// resolve to one key, one file and one decoded image.
      @Test func identicalBytesProduceAnIdenticalKey() async throws {
          let (cache, temp) = try makeCache()
          defer { temp.remove() }

          let bytes = try Data(contentsOf: try Fixtures.url("cover.png"))
          #expect(bytes.count == 744)

          var keys: Set<String> = []
          for _ in 0..<12 {
              // A fresh Data value each time, so this cannot pass by identity.
              keys.insert(await cache.store(Data(bytes)))
          }
          #expect(keys.count == 1, "twelve copies of one cover produced \(keys.count) keys")

          let key = try #require(keys.first)
          #expect(key == ArtworkCache.key(for: bytes))
          #expect(key.count == 20, "20 hex characters, ten bytes of SHA-256")
          #expect(FileManager.default.fileExists(atPath: cache.fileURL(for: key).path))

          let roundTripped = await cache.data(for: key)
          #expect(roundTripped == bytes)
      }

      @Test func differentBytesProduceDifferentKeys() async throws {
          let (cache, temp) = try makeCache()
          defer { temp.remove() }

          let a = try Data(contentsOf: try Fixtures.url("cover.png"))
          var b = a
          b.append(0x00)
          #expect(await cache.store(a) != await cache.store(b))
      }

      /// Eight simultaneous requests for one thumbnail must cost one decode. Whichever
      /// way the scheduler orders them the answer is the same: the first request decodes,
      /// the ones that arrive while it is running coalesce onto its task, and any that
      /// arrive after it finishes hit the memory cache.
      @Test func concurrentRequestsCoalesceIntoOneDecode() async throws {
          let (cache, temp) = try makeCache()
          defer { temp.remove() }

          let key = await cache.store(try Data(contentsOf: try Fixtures.url("cover.png")))

          let images = await withTaskGroup(of: Bool.self) { group -> Int in
              for _ in 0..<8 {
                  group.addTask { await cache.thumbnail(for: key, maxPixel: 128) != nil }
              }
              var decoded = 0
              for await ok in group where ok { decoded += 1 }
              return decoded
          }
          #expect(images == 8, "every caller must get an image back")

          let stats = await cache.statistics()
          #expect(stats.decodes == 1, "eight requests caused \(stats.decodes) decodes")
          #expect(stats.coalescedRequests + stats.memoryHits == 7)
          #expect(stats.thumbnailsResident == 1)
      }

      @Test func thumbnailsBucketSoNearbySizesShareAnEntry() async throws {
          let (cache, temp) = try makeCache()
          defer { temp.remove() }

          #expect(ArtworkCache.bucket(1) == 64, "never below 64: a retina 32pt cell needs it")
          #expect(ArtworkCache.bucket(64) == 64)
          #expect(ArtworkCache.bucket(65) == 96)
          #expect(ArtworkCache.bucket(128) == 128)

          let key = await cache.store(try Data(contentsOf: try Fixtures.url("cover.png")))
          _ = await cache.thumbnail(for: key, maxPixel: 100)
          _ = await cache.thumbnail(for: key, maxPixel: 110)   // same 128 bucket
          let stats = await cache.statistics()
          #expect(stats.decodes == 1)
          #expect(stats.memoryHits >= 1)
      }

      @Test func fullSizeAndColourAreServedFromTheStoredOriginal() async throws {
          let (cache, temp) = try makeCache()
          defer { temp.remove() }

          let key = await cache.store(try Data(contentsOf: try Fixtures.url("cover.png")))
          let image = try #require(await cache.full(for: key))
          #expect(image.width == 240)
          #expect(image.height == 240)

          let colour = try #require(await cache.averageColour(for: key))
          // The fixture is solid #1E6F5C, so green dominates.
          #expect(colour.g > colour.r)
          #expect(colour.g > colour.b)
      }

      /// Keys come back out of the database, so they are untrusted input.
      @Test func keysThatCouldEscapeTheCacheDirectoryAreRejected() async throws {
          let (cache, temp) = try makeCache()
          defer { temp.remove() }

          #expect(ArtworkCache.sanitised("../../etc/passwd") == nil)
          #expect(ArtworkCache.sanitised("") == nil)
          #expect(ArtworkCache.sanitised("ABCDEF") == nil, "uppercase is not our hex")
          #expect(ArtworkCache.sanitised("abcdef0123") == "abcdef0123")

          #expect(await cache.thumbnail(for: "../secret", maxPixel: 64) == nil)
          #expect(await cache.full(for: "../secret") == nil)
      }

      @Test func missingKeysReturnNilRatherThanThrowing() async throws {
          let (cache, temp) = try makeCache()
          defer { temp.remove() }
          #expect(await cache.thumbnail(for: "0123456789abcdef0123", maxPixel: 64) == nil)
          #expect(await cache.data(for: "0123456789abcdef0123") == nil)
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter ArtworkCacheTests`
  Expected: FAIL with `warning: No matching test cases were run` because the target does not exist yet.

- [ ] **Step 3: Declare the target**
  In `Package.swift`, after the `KodaScannerTests` entry, add:
  ```swift
        .testTarget(
            name: "KodaArtworkTests",
            dependencies: ["KodaCore", "KodaArtwork", "KodaTestSupport"],
            swiftSettings: mode
        ),
  ```

- [ ] **Step 4: Run test to verify it passes**
  Run: `swift test --filter ArtworkCacheTests`
  Expected: 7 tests pass.

- [ ] **Step 5: Run the whole suite**
  Run: `swift test`
  Expected: every target builds and every test passes. This is the first point at which "the suite" exists.

- [ ] **Step 6: Commit**
  ```bash
  git add -A && git commit -m "test: cover artwork key stability and single-flight decode coalescing"
  ```

---

## Part 2 — Error severity (brief C)

The design doc lists this as a known gap: "`onError` has no severity. The engine reports fatal and non-fatal conditions through one channel, and `AppModel` pauses playback on all of them."

There are seven `report(...)` call sites in `AudioEngine` today (lines 256, 305, 326, 405, 530, 575, 613). One of them, in `setNext`, fires when the **next** track cannot be prepared, which has no bearing at all on the track currently playing. Today that pauses playback.

### Task 9: Put a severity on the error, and audit every call site

**Files:**
- Modify: `Sources/KodaCore/Contracts.swift:99-101` (anchor: `var onError: ((Error) -> Void)? { get set }`)
- Modify: `Sources/KodaAudio/AudioEngine.swift:136` (anchor: `public var onError: ((Error) -> Void)?`)
- Modify: `Sources/KodaAudio/AudioEngine.swift:667-669` (anchor: `private func report(_ error: Error) {`)
- Modify: `Sources/KodaAudio/AudioEngine.swift` at lines 256, 305, 326, 405, 530, 575, 613 (each anchor is a bare `report(error)` call)
- Modify: `Sources/KodaUI/AppModel.swift:620-625` (anchor: `private func handleEngineError(_ error: Error) {`)
- Test: exercised by Task 11

**Interfaces:**
- Produces, in `KodaCore`:
  - `public enum PlaybackErrorSeverity: String, Sendable, Equatable { case fatal, nonFatal }`
  - `public struct PlaybackError: Error, @unchecked Sendable` with `underlying: any Error`, `severity: PlaybackErrorSeverity`, `init(_:severity:)`, `errorDescription`
  - `AudioPlaying.onError` becomes `((PlaybackError) -> Void)?`

- [ ] **Step 1: Add the contract**
  In `Sources/KodaCore/Contracts.swift`, immediately above the `// MARK: - Audio` section, add:
  ```swift
  // MARK: - Playback errors

  /// How much a playback error costs the listener.
  ///
  /// The engine reports several conditions that have nothing to do with what is coming
  /// out of the speakers right now, the loudest being "the NEXT track could not be
  /// prepared". Pausing on those is wrong, so the severity travels with the error rather
  /// than being guessed at by the controller.
  public enum PlaybackErrorSeverity: String, Sendable, Equatable {
      /// Nothing is playing any more, or nothing can play. Pause, and tell the user.
      case fatal
      /// The current track is unaffected. At worst a gapless join is lost. Playback continues.
      case nonFatal
  }

  /// An error from the audio engine, carrying how bad it is.
  ///
  /// Unchecked Sendable because `any Error` is not Sendable in general, while every error
  /// this actually carries is an immutable value: an `AudioEngineError`, or an `NSError`
  /// from AVFoundation or CoreAudio.
  public struct PlaybackError: Error, @unchecked Sendable {
      public let underlying: any Error
      public let severity: PlaybackErrorSeverity

      public init(_ underlying: any Error, severity: PlaybackErrorSeverity) {
          self.underlying = underlying
          self.severity = severity
      }

      public var isFatal: Bool { severity == .fatal }
      public var localizedDescription: String { underlying.localizedDescription }
  }
  ```
  Then change the `AudioPlaying` declaration:
  ```swift
      /// Fired when the engine hits an error mid-playback. `severity` says whether
      /// playback has actually stopped: see `PlaybackErrorSeverity`.
      var onError: ((PlaybackError) -> Void)? { get set }
  ```

- [ ] **Step 2: Run the build to verify it fails**
  Run: `swift build`
  Expected: FAIL with `error: type 'AudioEngine' does not conform to protocol 'AudioPlaying'` and a candidate-mismatch note on `onError`.

- [ ] **Step 3: Update the engine and audit the seven call sites**
  In `Sources/KodaAudio/AudioEngine.swift`, change the stored callback:
  ```swift
      public var onError: ((PlaybackError) -> Void)?
  ```
  Change `report`:
  ```swift
      /// Every reported error names its own severity. There is no default: a call site
      /// that cannot say whether playback survived has not been thought about.
      private func report(_ error: Error, severity: PlaybackErrorSeverity) {
          let issue = PlaybackError(error, severity: severity)
          DispatchQueue.main.async { [weak self] in self?.onError?(issue) }
      }
  ```
  Then apply exactly these severities, one per call site:

  | Site | Context | Severity | Why |
  |---|---|---|---|
  | `play()` (line ~256) | `startEngine` or `rebuildQueue` threw | `.fatal` | Nothing is playing and nothing will |
  | `seek(to:)` (line ~305) | `rebuildQueue` threw | `.fatal` | The node was stopped and could not be refilled |
  | `setNext(url:gainDB:)` (line ~326) | `makeSlot` threw for the NEXT track | **`.nonFatal`** | The current track is untouched; only the join is lost |
  | `pump()` (line ~405) | a reader reported a read error | `feedingNext ? .nonFatal : .fatal` | Depends on which slot's reader failed |
  | `handleConfigurationChange()` (line ~530) | restart after a device change threw | `.fatal` | The graph is down |
  | default device listener (line ~575) | `applyOutputDevice` threw | `.fatal` | The output is gone |
  | `recut(replacingNextWith:)` (line ~613) | `rebuildQueue` threw after a stop | `.fatal` | The current track was re-cut and failed |

  The two non-obvious edits in full. In `setNext`:
  ```swift
              if let url {
                  do {
                      replacement = try makeSlot(url: url, gainDB: gainDB, startSeconds: 0)
                  } catch {
                      next = committed ? next : nil
                      // The NEXT track could not be prepared. What is playing now is
                      // unaffected: the only cost is the gapless join into a track we
                      // were never going to reach anyway.
                      report(error, severity: .nonFatal)
                      return
                  }
              }
  ```
  In `pump`:
  ```swift
                  slot.fullyFed = true
                  if let error = reader.lastError {
                      reader.clearError()
                      // `slot` is the next track's reader when feedingNext is set, and the
                      // current one otherwise. Only the second kind stops the music.
                      report(error, severity: feedingNext ? .nonFatal : .fatal)
                  }
  ```
  Every other site becomes `report(error, severity: .fatal)`.

- [ ] **Step 4: Keep AppModel compiling, without changing its behaviour yet**
  In `Sources/KodaUI/AppModel.swift`, change:
  ```swift
      private func handleEngineError(_ issue: PlaybackError) {
          report(issue.underlying, doing: "keep playing")
          playbackState = .paused
          stopTicker()
          pushNowPlaying()
      }
  ```
  Behaviour is deliberately identical for now: Task 11 splits it, with a test.

- [ ] **Step 5: Verify the build**
  Run: `swift build && swift test`
  Expected: `Build complete!` and every existing test still passes.

- [ ] **Step 6: Commit**
  ```bash
  git add -A && git commit -m "feat(core): give playback errors a severity and audit the engine's call sites

  setNext failing to prepare the NEXT track is non-fatal: the current track is
  unaffected. Six other sites are genuinely fatal."
  ```

---

### Task 10: Make AppModel constructible with test doubles

`AppModel.init()` calls `KodaServices.live()`, which builds a real `AudioEngine`, a real `LibraryStore` under Application Support and a real `SystemIntegration`. None of that is testable and one of them writes to the developer's own library. The fix is one internal initialiser.

**Files:**
- Create: `Sources/KodaTestSupport/FakeAudioPlayer.swift`
- Modify: `Sources/KodaUI/AppModel.swift:75` (anchor: `private let defaults = UserDefaults.standard`)
- Modify: `Sources/KodaUI/AppModel.swift:92-113` (anchor: `public init() {`)
- Test: exercised by Task 11

**Interfaces:**
- Produces:
  - `public final class FakeAudioPlayer: AudioPlaying` in `KodaTestSupport` with `var loadedURLs: [URL]`, `var nextURL: URL?`, `var loadError: Error?`, and `func emit(_ error: PlaybackError)`
  - `AppModel.init(services:defaults:)`, internal, reachable with `@testable import KodaUI`

- [ ] **Step 1: Write the fake**
  Create `Sources/KodaTestSupport/FakeAudioPlayer.swift`:
  ```swift
  import Foundation
  import KodaCore

  /// An `AudioPlaying` that plays nothing and remembers everything.
  ///
  /// Position advances only when a test moves it, so a test never waits on a clock.
  public final class FakeAudioPlayer: AudioPlaying, @unchecked Sendable {

      public private(set) var loadedURLs: [URL] = []
      public private(set) var nextURL: URL?
      public private(set) var stopCount = 0
      public private(set) var pauseCount = 0
      public private(set) var playCount = 0
      public private(set) var seekedTo: [Double] = []

      /// Set to make the next `load` throw, the way an unplayable file does.
      public var loadError: Error?

      public var state: PlaybackState = .stopped
      public var currentTime: Double = 0
      public var duration: Double = 0
      public var volume: Float = 1

      public var onTrackFinished: (() -> Void)?
      public var onError: ((PlaybackError) -> Void)?

      public init() {}

      public func load(url: URL, gainDB: Double?) throws {
          if let loadError { self.loadError = nil; throw loadError }
          loadedURLs.append(url)
          duration = 300
          currentTime = 0
          state = .playing
      }

      public func play() { playCount += 1; state = .playing }
      public func pause() { pauseCount += 1; state = .paused }
      public func stop() { stopCount += 1; state = .stopped; currentTime = 0 }
      public func seek(to seconds: Double) { seekedTo.append(seconds); currentTime = seconds }
      public func setNext(url: URL?, gainDB: Double?) { nextURL = url }

      /// Deliver an engine error exactly as `AudioEngine.report` would.
      public func emit(_ issue: PlaybackError) { onError?(issue) }

      /// Deliver a track-finished callback.
      public func finishTrack() { onTrackFinished?() }
  }
  ```

- [ ] **Step 2: Add the injectable initialiser**
  In `Sources/KodaUI/AppModel.swift`, change the stored default:
  ```swift
      private let defaults: UserDefaults
  ```
  and replace `public init()` with:
  ```swift
      public convenience init() {
          self.init(services: KodaServices.live(), defaults: .standard)
      }

      /// Everything the app depends on, injected. Tests build one of these with fakes so
      /// they never touch the real library, the real audio device or the user's defaults.
      init(services: KodaServices, defaults: UserDefaults) {
          self.store = services.store
          self.artwork = services.artwork
          self.audio = services.audio
          self.system = services.system
          self.scanner = services.scanner
          self.defaults = defaults

          // Restore the cheap preferences before anything can observe them, so wiring
          // the observers below does not immediately write them straight back out.
          if defaults.object(forKey: Keys.volume) != nil {
              self.volume = max(0, min(1, defaults.float(forKey: Keys.volume)))
          }
          if let raw = defaults.string(forKey: Keys.repeatMode), let m = RepeatMode(rawValue: raw) {
              self.repeatMode = m
          }
          self.shuffleEnabled = defaults.bool(forKey: Keys.shuffle)

          wireObservers()
      }
  ```
  `KodaServices` and its `live()` stay exactly as they are; the test builds one by hand.

- [ ] **Step 3: Verify the build and the app**
  Run: `swift build && bash build-app.sh`
  Expected: both succeed. The app still launches with
  `open -n --env KODA_LIBRARY_FOLDER=<a folder of music> "build/Koda Music.app"`.

- [ ] **Step 4: Commit**
  ```bash
  git add -A && git commit -m "refactor(ui): let AppModel be constructed with injected services and defaults"
  ```

---

### Task 11: A non-fatal error must not stop playback

**Files:**
- Modify: `Sources/KodaUI/AppModel.swift` (anchor: `private func handleEngineError(_ issue: PlaybackError) {`)
- Create: `Tests/KodaUITests/EngineErrorSeverityTests.swift`
- Modify: `Package.swift` (anchor: `.testTarget(`) to add the `KodaUITests` target
- Test: `Tests/KodaUITests/EngineErrorSeverityTests.swift`

**Interfaces:**
- Consumes: `AppModel.init(services:defaults:)`, `AppModel.play(_:in:)`, `AppModel.playbackState`, `AppModel.lastError`; `FakeAudioPlayer`; `PlaybackError`.
- Produces: SPM target `KodaUITests`.

- [ ] **Step 1: Write the failing test**
  Create `Tests/KodaUITests/EngineErrorSeverityTests.swift`:
  ```swift
  import Testing
  import Foundation
  import KodaArtwork
  import KodaAudio
  import KodaCore
  import KodaLibrary
  import KodaMetadata
  import KodaScanner
  import KodaSystem
  import KodaTestSupport
  @testable import KodaUI

  @MainActor
  @Suite("Engine error severity", .serialized)
  struct EngineErrorSeverityTests {

      private struct Rig {
          let model: AppModel
          let audio: FakeAudioPlayer
          let temp: TempDirectory
          let defaultsSuite: String

          func remove() {
              UserDefaults.standard.removePersistentDomain(forName: defaultsSuite)
              temp.remove()
          }
      }

      private func makeRig() throws -> Rig {
          let temp = try TempDirectory(prefix: "koda-appmodel")
          let store = LibraryStore(fileURL: temp.file("library.sqlite"))
          try store.open()
          let artwork = ArtworkCache(directory: try temp.subdirectory("artwork"))
          let audio = FakeAudioPlayer()
          let scanner = LibraryScanner(store: store, metadata: MetadataReader(), artwork: artwork)
          let services = KodaServices(store: store, artwork: artwork, audio: audio,
                                      system: SystemIntegration(), scanner: scanner)

          // A private defaults domain: a test must never write into the developer's own
          // saved session, volume or shuffle state.
          let suite = "co.sistercreatives.koda.tests.\(UUID().uuidString)"
          let defaults = try #require(UserDefaults(suiteName: suite))

          return Rig(model: AppModel(services: services, defaults: defaults),
                     audio: audio, temp: temp, defaultsSuite: suite)
      }

      private func sampleTrack(_ id: Int64 = 1) -> Track {
          Track(id: id, url: URL(fileURLWithPath: "/music/track\(id).flac"),
                title: "Jóga", artist: "Björk", albumArtist: "Björk", album: "Homogenic",
                trackNumber: Int(id), duration: 300, sampleRate: 48000, bitDepth: 16,
                codec: .flac)
      }

      /// The case the design doc names: the engine could not prepare the NEXT track. The
      /// current one is playing perfectly well and must keep playing.
      @Test func nonFatalErrorLeavesPlaybackRunning() async throws {
          let rig = try makeRig()
          defer { rig.remove() }

          rig.model.play(sampleTrack(), in: [sampleTrack(), sampleTrack(2)])
          #expect(rig.model.playbackState == .playing)

          rig.audio.emit(PlaybackError(AudioEngineError.unsupportedFormat(
              URL(fileURLWithPath: "/music/track2.flac")), severity: .nonFatal))
          // The callback hops to the main actor, so let it land.
          try await Task.sleep(for: .milliseconds(50))

          #expect(rig.model.playbackState == .playing, "a non-fatal error paused playback")
          #expect(rig.audio.pauseCount == 0, "the engine was told to pause")
          #expect(rig.audio.stopCount == 0)
          let message = try #require(rig.model.lastError)
          #expect(message.contains("Could not"), "the user is still told: \(message)")
      }

      @Test func fatalErrorPausesAndReports() async throws {
          let rig = try makeRig()
          defer { rig.remove() }

          rig.model.play(sampleTrack(), in: [sampleTrack()])
          #expect(rig.model.playbackState == .playing)

          rig.audio.emit(PlaybackError(AudioEngineError.outputDeviceUnavailable("Speakers"),
                                       severity: .fatal))
          try await Task.sleep(for: .milliseconds(50))

          #expect(rig.model.playbackState == .paused, "a fatal error left playback running")
          #expect(try #require(rig.model.lastError).contains("keep playing"))
      }

      /// A file that will not open must not take the album down with it.
      @Test func anUnplayableTrackSkipsToTheNextOne() async throws {
          let rig = try makeRig()
          defer { rig.remove() }

          let broken = sampleTrack(1)
          let good = sampleTrack(2)
          rig.audio.loadError = AudioEngineError.unsupportedFormat(broken.url)
          rig.model.play(broken, in: [broken, good])
          try await Task.sleep(for: .milliseconds(50))

          #expect(rig.audio.loadedURLs == [good.url], "the broken file did not fall through")
          #expect(rig.model.playbackState == .playing)
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**
  Run: `swift test --filter EngineErrorSeverityTests`
  Expected: FAIL with `warning: No matching test cases were run` (no target yet). After step 3 declares the target, it fails again on the real defect:
  `Expectation failed: rig.model.playbackState == .playing` with the comment "a non-fatal error paused playback", because `handleEngineError` still pauses on everything.

- [ ] **Step 3: Declare the target**
  In `Package.swift`, after the `KodaArtworkTests` entry, add:
  ```swift
        .testTarget(
            name: "KodaUITests",
            dependencies: ["KodaCore", "KodaUI", "KodaLibrary", "KodaArtwork", "KodaAudio",
                           "KodaMetadata", "KodaScanner", "KodaSystem", "KodaTestSupport"],
            swiftSettings: mode
        ),
  ```
  Run `swift test --filter EngineErrorSeverityTests` and confirm the failure is now the assertion, not the missing target.

- [ ] **Step 4: Split the handling**
  In `Sources/KodaUI/AppModel.swift`:
  ```swift
      /// Only a fatal error stops the music.
      ///
      /// The engine reports several conditions that say nothing about the track currently
      /// playing, the common one being a failure to prepare the NEXT track. Pausing on
      /// those was wrong: the listener hears a working track stop for a file they have not
      /// reached yet.
      private func handleEngineError(_ issue: PlaybackError) {
          switch issue.severity {
          case .nonFatal:
              report(issue.underlying, doing: "queue the next track")
          case .fatal:
              report(issue.underlying, doing: "keep playing")
              playbackState = .paused
              stopTicker()
              pushNowPlaying()
          }
      }
  ```

- [ ] **Step 5: Run test to verify it passes**
  Run: `swift test --filter EngineErrorSeverityTests`
  Expected: 3 tests pass.

- [ ] **Step 6: Commit**
  ```bash
  git add -A && git commit -m "fix(ui): only pause playback on a fatal engine error

  Closes the known gap in the design doc: a failure to prepare the next track no
  longer stops the track that is playing."
  ```

---

## Part 3 — Swift 6 strict concurrency (brief B)

> ### ⛔ STOP. Part 3 runs LAST, after Plan 3 and Plan 4 are complete.
>
> Parts 1, 2 and 4 of this plan run in their normal place, immediately after Plan 1. **Part 3 does not.** It is the final piece of work in the whole programme, and it is held back deliberately.
>
> **Why.** Part 3 deletes the `mode` constant from `Package.swift` and moves every target to `.swiftLanguageMode(.v6)`. Plan 3 (New Capabilities) and Plan 4 (Design and Polish) are both written against `.v5` — they say so in their own constraints, and every `.target(...)` they declare or edit passes `swiftSettings: mode`. Running Part 3 before them would (a) break their `Package.swift` edits outright, because `mode` no longer exists, and (b) hand them a migrated package that they then invalidate: Plan 3 alone adds a whole `KodaScrobble` target built on `URLSession`, a Keychain wrapper, a persisted background queue with its own retry timer, an `AVAudioUnitEQ` on the audio graph, hand-rolled tag writers doing file I/O off the main actor, and a lyrics loader; Plan 4 adds `MotionPreference` and `WindowChrome`, both of which observe AppKit notifications. Every one of those is new non-`Sendable` surface. Migrating first means migrating twice.
>
> **What changes when you get here.** Nothing about the technique below, only the surface area. In addition to what each task names:
>
> - Task 12 also flips `KodaScrobble` (Plan 3 created it; it depends only on `KodaCore` and is a leaf, so it belongs with the leaves). Expect its `URLSession` completion closures and its `CredentialStoring` protocol to need `Sendable`.
> - Task 14 (`KodaAudio`) also covers `AVAudioUnitEQ` and `applyEqualiser(_:)`, which mutate node parameters from a `queue.async` closure capturing `self`.
> - Task 17 also covers every view file Plans 1, 3 and 4 added under `Sources/KodaUI/Views/`, and `KodaScrobble`'s `Scrobbler` if it is held by `AppModel`.
> - The measured error sets quoted below were taken on 2026-08-14, before Plans 1, 3 and 4 landed. Treat "no errors, measured" as "no errors *in the code that existed then*", and expect new ones in the code those plans added. The remedies in Task 17's Step 3 are still the only remedies to use.
> - Every line number below is stale by three plans. Use the quoted anchor text, never the number.

Every target sets `.swiftLanguageMode(.v5)` today. That was deliberate while eight modules were built in parallel; the boundaries have settled, so it is time.

**This migration was rehearsed end to end on 2026-08-14 and the full error set below is measured, not predicted.** It is much smaller than the Package.swift comment fears: `KodaCore`, `KodaMetadata`, `KodaArtwork` and `KodaLibrary` compile under `.v6` with no source change at all. Work through the modules in dependency order so each step builds on its own.

Three things to know before you start:

- **AVFoundation's `AVMetadataItem` and `AVAssetTrack` are not Sendable**, so `await asset.load(.metadata)` from a nonisolated context is a hard error and putting `@MainActor` on the reader makes it worse. `KodaMetadata` sidesteps all of it by using the synchronous accessors, and that is not a style choice: a semaphore bridge to `load(.metadata)` parks a cooperative-pool thread per file and starves the pool under a parallel scan. **Do not "modernise" `AVSyncMetadata` as part of this work.**
- **AppKit from an `NSApplicationDelegate` needs `@MainActor`.** `KodaLaunchDelegate` already carries it on the class.
- `@unchecked Sendable` appears several times below. In each case the type already serialises its own state behind an `NSLock`, an `NSCondition` or a serial `DispatchQueue`, and the annotation records a promise the design already relies on. Do not add it anywhere the promise is not already kept.

### Task 12: KodaCore, KodaMetadata and KodaArtwork

**Files:**
- Modify: `Package.swift:9` (anchor: `let mode: [SwiftSetting] = [.swiftLanguageMode(.v5)]`)
- Modify: `Package.swift:22,24,32` (anchors: the `KodaCore`, `KodaMetadata` and `KodaArtwork` target lines)
- Test: the whole existing suite

**Interfaces:**
- Produces: `let strict: [SwiftSetting] = [.swiftLanguageMode(.v6)]` in `Package.swift`, used by three targets.

- [ ] **Step 1: Add the strict setting**
  In `Package.swift`, under the existing `mode` line, add:
  ```swift
  // Swift 6 language mode, one module at a time. Anything still on `mode` has not been
  // migrated yet; when nothing is, delete `mode`.
  let strict: [SwiftSetting] = [.swiftLanguageMode(.v6)]
  ```

- [ ] **Step 2: Flip the three leaf modules**
  Change `swiftSettings: mode` to `swiftSettings: strict` on the `KodaCore`, `KodaMetadata` and `KodaArtwork` targets only.

- [ ] **Step 3: Build and confirm**
  Run: `swift build 2>&1 | grep -E "error:"`
  Expected: no output. Measured on 2026-08-14: all three compile clean under `.v6` with no source change. The only diagnostic anywhere near them is a pre-existing deprecation notice on `AVSyncMetadata`, which is self-inflicted by its own `@available` annotation and is not a concurrency problem.
  `CGImage` is Sendable in MacOSX15.5.sdk, which is why `KodaArtwork`'s actor can hand images across its boundary unchanged.

- [ ] **Step 4: Run the suite**
  Run: `swift test`
  Expected: everything still passes.

- [ ] **Step 5: Commit**
  ```bash
  git add -A && git commit -m "build: move KodaCore, KodaMetadata and KodaArtwork to the Swift 6 language mode"
  ```

---

### Task 13: KodaLibrary

**Files:**
- Modify: `Package.swift` (anchor: the `KodaLibrary` target's `swiftSettings: mode`)
- Modify: `Sources/KodaCore/Contracts.swift:36` (anchor: `public protocol LibraryStoring: AnyObject {`)
- Modify: `Sources/KodaLibrary/LibraryStore.swift:12` (anchor: `public final class LibraryStore: LibraryStoring {`)
- Test: `Tests/KodaLibraryTests/LibraryStoreTests.swift`

**Interfaces:**
- Produces: `LibraryStoring` refined to `Sendable`; `LibraryStore` declared `@unchecked Sendable`.

- [ ] **Step 1: Flip the target and see what breaks**
  Set the `KodaLibrary` target to `swiftSettings: strict`, then run `swift build 2>&1 | grep -E "error:"`.
  Expected: no output. Measured: `KodaLibrary` needs no source change of its own.

- [ ] **Step 2: Make the store Sendable, for the modules above it**
  `KodaUI` and `KodaScanner` both hand the store to another queue, which is an error under `.v6`:
  `capture of 'store' with non-sendable type 'any LibraryStoring' in a '@Sendable' closure`.
  In `Sources/KodaCore/Contracts.swift`:
  ```swift
  /// Sendable because every implementation serialises its own access. `LibraryStore` holds
  /// one GRDB `DatabaseQueue`, and its statement cache is only ever touched from inside a
  /// `read`/`write` block, which GRDB runs on one serial connection queue.
  public protocol LibraryStoring: AnyObject, Sendable {
  ```
  In `Sources/KodaLibrary/LibraryStore.swift`:
  ```swift
  public final class LibraryStore: LibraryStoring, @unchecked Sendable {
  ```

- [ ] **Step 3: Build and test**
  Run: `swift build && swift test --filter LibraryStoreTests`
  Expected: builds clean, 6 tests pass.

- [ ] **Step 4: Commit**
  ```bash
  git add -A && git commit -m "build: move KodaLibrary to the Swift 6 language mode"
  ```

---

### Task 14: KodaAudio

**Files:**
- Modify: `Package.swift` (anchor: the `KodaAudio` target's `swiftSettings: mode`)
- Modify: `Sources/KodaAudio/AudioEngine.swift:69` (anchor: `public final class AudioEngine: AudioPlaying {`)
- Modify: `Sources/KodaAudio/AudioEngine.swift:135-136` (anchor: `public var onTrackFinished: (() -> Void)?`)
- Modify: `Sources/KodaCore/Contracts.swift` (anchors: `var onTrackFinished:` and `var onError:` in `AudioPlaying`)
- Test: `Tests/KodaAudioTests/AudioEngineOfflineTests.swift`

**Interfaces:**
- Produces: `AudioPlaying.onTrackFinished: (@Sendable () -> Void)?`, `AudioPlaying.onError: (@Sendable (PlaybackError) -> Void)?`, `AudioEngine` declared `@unchecked Sendable`.

- [ ] **Step 1: Flip the target and see what breaks**
  Set the `KodaAudio` target to `swiftSettings: strict`, then run `swift build 2>&1 | grep -E "error:"`.
  Expected, measured: two errors, both `sending 'self' risks causing data races`, at
  `AudioEngine.swift:668` (`report`) and `AudioEngine.swift:672` (`fireTrackFinished`). Both are
  `DispatchQueue.main.async { [weak self] in ... }`, whose closure is `@Sendable`, and `AudioEngine` is not.

- [ ] **Step 2: Make the engine and its callbacks Sendable**
  In `Sources/KodaCore/Contracts.swift`, inside `AudioPlaying`:
  ```swift
      /// Fired on the main queue when the current track ends of its own accord and
      /// playback has moved on. The controller advances its queue in response.
      var onTrackFinished: (@Sendable () -> Void)? { get set }

      /// Fired when the engine hits an error mid-playback. `severity` says whether
      /// playback has actually stopped: see `PlaybackErrorSeverity`.
      var onError: (@Sendable (PlaybackError) -> Void)? { get set }
  ```
  In `Sources/KodaAudio/AudioEngine.swift`:
  ```swift
  /// ... existing doc comment ends with the thread model paragraph, which is exactly the
  /// promise `@unchecked Sendable` records here: every transport operation and every
  /// buffer read happens on one serial queue, and the state a caller can read lives
  /// behind `lock`.
  public final class AudioEngine: AudioPlaying, @unchecked Sendable {
  ```
  and:
  ```swift
      public var onTrackFinished: (@Sendable () -> Void)?
      public var onError: (@Sendable (PlaybackError) -> Void)?
  ```
  In `Sources/KodaTestSupport/FakeAudioPlayer.swift`, match the protocol:
  ```swift
      public var onTrackFinished: (@Sendable () -> Void)?
      public var onError: (@Sendable (PlaybackError) -> Void)?
  ```

- [ ] **Step 3: Build and test**
  Run: `swift build 2>&1 | grep -E "error:" ; swift test --filter AudioEngineOfflineTests`
  Expected: no errors, 8 tests pass.

- [ ] **Step 4: Commit**
  ```bash
  git add -A && git commit -m "build: move KodaAudio to the Swift 6 language mode"
  ```

---

### Task 15: KodaSystem

**Files:**
- Modify: `Package.swift` (anchor: the `KodaSystem` target's `swiftSettings: mode`)
- Modify: `Sources/KodaSystem/SystemIntegration.swift:20` (anchor: `public final class SystemIntegration: NSObject, SystemIntegrating {`)
- Test: `swift build`, then the app itself

**Interfaces:**
- Produces: `SystemIntegration` declared `@unchecked Sendable`.

- [ ] **Step 1: Flip the target and see what breaks**
  Set the `KodaSystem` target to `swiftSettings: strict`, then run `swift build 2>&1 | grep -E "error:"`.
  Expected, measured: five errors, all `sending 'self' risks causing data races`, at
  `SystemIntegration.swift:57`, `:76`, `:92` and `SystemMenus.swift:27`, `:54`. Every one is inside
  the class's own `onMain { ... }` hop.

- [ ] **Step 2: One annotation fixes all five**
  ```swift
  /// Unchecked Sendable: the handler is behind `lock`, and everything that touches AppKit
  /// or MediaPlayer goes through `onMain`, which is the promise the class already makes in
  /// its doc comment.
  public final class SystemIntegration: NSObject, SystemIntegrating, @unchecked Sendable {
  ```

- [ ] **Step 3: Build**
  Run: `swift build 2>&1 | grep -E "error:"`
  Expected: no output. Measured: the single annotation clears all five.

- [ ] **Step 4: Check the real integration still works**
  Run: `bash build-app.sh` then launch the app and press F8. Playback must toggle, and the
  menu-bar item must still show the current track. Media keys are the one part of this
  module no test can cover.

- [ ] **Step 5: Commit**
  ```bash
  git add -A && git commit -m "build: move KodaSystem to the Swift 6 language mode"
  ```

---

### Task 16: KodaScanner

**Files:**
- Modify: `Package.swift` (anchor: the `KodaScanner` target's `swiftSettings: mode`)
- Modify: `Sources/KodaScanner/LibraryScanner.swift:54,84,374-439` (anchors: `public func scan(folders:`, `private func runScan(folders:`, `public func startWatching(folders:`, and the four `private final class` declarations at the bottom of the file)
- Modify: `Sources/KodaScanner/AlbumArtworkResolver.swift:22,95` (anchors: `final class AlbumArtworkResolver {` and `private final class ResultBox {`)
- Test: `Tests/KodaScannerTests/ScannerRescanTests.swift`

**Interfaces:**
- Produces: `scan(folders:onProgress:)` and `startWatching(folders:onChange:)` take `@escaping @Sendable` closures.

- [ ] **Step 1: Flip the target and see what breaks**
  Set the `KodaScanner` target to `swiftSettings: strict`, then run `swift build 2>&1 | grep -E "error:"`.
  Expected, measured: eight errors of the form `capture of '<x>' with non-sendable type '<T>' in an isolated closure` at `LibraryScanner.swift:118, 120, 123, 124, 127, 136, 137`, plus `AlbumArtworkResolver.swift:88: sending value of non-Sendable type '() async -> ()' risks causing data races`. Fixing those exposes two more: `LibraryScanner.swift:57` and `:272`, `sending 'onProgress'` and `sending 'onChange'`.

- [ ] **Step 2: Annotate the lock-guarded helpers**
  In `Sources/KodaScanner/LibraryScanner.swift`, the four private helpers at the bottom of the file are each already a lock around a single value. Declare that:
  ```swift
  private final class ProgressReporter: @unchecked Sendable {
  private final class ScanCounters: @unchecked Sendable {
  private final class PathSet: @unchecked Sendable {
  private final class AtomicFlag: @unchecked Sendable {
  ```
  In `Sources/KodaScanner/AlbumArtworkResolver.swift`:
  ```swift
  /// Unchecked Sendable: every field is read and written under `condition`.
  final class AlbumArtworkResolver: @unchecked Sendable {
  ```
  and the one-value box it uses to bridge the async cache:
  ```swift
      /// Written by the detached task, read after `done.wait()`, so the semaphore is the
      /// ordering. Unchecked rather than a lock because there is exactly one handoff.
      private final class ResultBox: @unchecked Sendable {
          var value: String?
      }
  ```

- [ ] **Step 3: Mark the callbacks Sendable**
  Still in `LibraryScanner.swift`:
  ```swift
      public func scan(folders: [URL], onProgress: @escaping @Sendable (ScanProgress) -> Void) async {
      private func runScan(folders: [URL], onProgress: @escaping @Sendable (ScanProgress) -> Void) {
      public func startWatching(folders: [URL], onChange: @escaping @Sendable () -> Void) {
  ```
  and inside `ProgressReporter`:
  ```swift
      private let onProgress: @Sendable (ScanProgress) -> Void
      init(onProgress: @escaping @Sendable (ScanProgress) -> Void) {
  ```

- [ ] **Step 4: Build and test**
  Run: `swift build 2>&1 | grep -E "error:" ; swift test --filter ScannerRescanTests`
  Expected: no errors, 6 tests pass. Measured: those are all the changes `KodaScanner` needs.

- [ ] **Step 5: Commit**
  ```bash
  git add -A && git commit -m "build: move KodaScanner to the Swift 6 language mode"
  ```

---

### Task 17: KodaUI, Koda and the test targets

This is the only step whose complete error set has **not** been measured, because the rehearsal stopped at `KodaScanner`. Three errors are known; expect a handful more in `Views/`, and treat this task as iterative.

**Files:**
- Modify: `Package.swift` (anchors: the `KodaUI`, `Koda` and every `.testTarget` entry's `swiftSettings: mode`, then the `mode` declaration itself)
- Modify: `Sources/KodaUI/AppModel.swift:843` (anchor: `private func onLibraryQueue<T>(_ body: @escaping () throws -> T) async -> Result<T, Error> {`)
- Test: the whole suite plus a real launch

**Interfaces:**
- Produces: a package with no `.v5` target left and no `mode` constant.

- [ ] **Step 1: Flip the remaining targets**
  Set `KodaUI`, `Koda`, `KodaTestSupport`, `KodaScrobble` (created by Plan 3) and every `.testTarget` to `swiftSettings: strict`, then run
  `swift build 2>&1 | grep -E "error:" | sort -u`.
  Known, measured errors:
  - `AppModel.swift:843: capture of 'body' with non-sendable type '() throws -> T' in an isolated closure`
  - `AppModel.swift:161` and `:299`, `capture of 'store' with non-sendable type 'any LibraryStoring' in a '@Sendable' closure` — these disappear once Task 13's `LibraryStoring: Sendable` is in place, so if you see them, Task 13 was skipped.

- [ ] **Step 2: Fix the off-main helper**
  ```swift
      /// Run a throwing body on the library queue and come back on the main actor.
      private func onLibraryQueue<T: Sendable>(
          _ body: @escaping @Sendable () throws -> T
      ) async -> Result<T, Error> {
          await withCheckedContinuation { continuation in
              libraryQueue.async {
                  continuation.resume(returning: Result { try body() })
              }
          }
      }
  ```

- [ ] **Step 3: Work through whatever else appears, using these remedies only**
  - A closure handed to `DispatchQueue.async` or `Timer` that captures `self` on a `@MainActor`
    type: keep `MainActor.assumeIsolated { ... }`, which the file already uses, rather than
    adding a `Task`, because a `Task` reorders the work.
  - A view or `@MainActor` type capturing a service: the service is `Sendable` after Tasks 13
    and 14, so the fix is almost always upstream, not a new `@unchecked`.
  - A stored closure crossing a queue: mark the property and the parameter `@Sendable`.
  - **Do not** add `@preconcurrency import` to silence anything. It hides the next real error.

- [ ] **Step 4: Delete the old setting**
  Once every target reads `swiftSettings: strict`, delete the `mode` constant and the stale
  eight-line comment above it, and rename `strict` to `mode` so `Package.swift` reads plainly:
  ```swift
  // Swift 6 language mode across the package. Every module carries its own concurrency
  // annotations; nothing is deferred.
  let mode: [SwiftSetting] = [.swiftLanguageMode(.v6)]
  ```

- [ ] **Step 5: Verify everything**
  Run: `swift build 2>&1 | grep -cE "error:|warning:"` (expect `0`), then `swift test`, then
  `bash build-app.sh`, then launch the app with a seeded folder and confirm it scans, plays,
  and answers the media keys.

- [ ] **Step 6: Update the design doc**
  In `docs/superpowers/specs/2026-08-13-koda-music-design.md`, delete the "Swift 5 language mode"
  bullet from section 9, and delete the "Tests cover KodaCore only" bullet, and change the
  "`onError` has no severity" bullet to a line in section 4 recording that severity now travels
  with the error.

- [ ] **Step 7: Commit**
  ```bash
  git add -A && git commit -m "build: move the whole package to the Swift 6 language mode

  Strict concurrency is no longer deferred: every module carries its own annotations
  and the language mode constant is gone from Package.swift."
  ```

---

## Part 4 — Performance against a real library (brief D)

> **Run Part 4 before Part 3.** Part 3 is held back until after Plans 3 and 4 (see the banner at the head of Part 3). Part 4 depends on nothing in Part 3, so run Tasks 18-21 straight after Task 11 and treat them as the end of this plan's first sitting.

The design doc's numbers were measured on this machine and are the targets:

| What | Measured | Budget asserted here | Why the budget is looser |
|---|---|---|---|
| Enumeration | 85,674 files/s | ≥ 20,000 files/s | A cold page cache and a busy machine both cost a lot |
| Full library load, 100k tracks | 46 ms | ≤ 250 ms | Debug build, no optimisation |
| Resident memory, 100k tracks | 63 MB | ≤ 150 MB delta | The test process carries the suite as well |
| Search | ~1 ms (85 ms with the wrong plan) | p95 ≤ 25 ms | Guards the query plan, not the constant |
| Cold launch | not previously measured | ≤ 1500 ms median | New budget |

Every test prints its actual figure whether it passes or fails, so a regression is visible as a number rather than as a pass or fail.

### Task 18: A real corpus and scan throughput

Synthetic rows would not exercise the metadata reader, the artwork resolver or the enumerator. This corpus is 1,000 genuinely encoded FLAC files with varied tags, ~35 MB, generated once.

**Files:**
- Create: `Scripts/make-perf-corpus.sh`
- Create: `Tests/KodaPerformanceTests/PerformanceSupport.swift`
- Create: `Tests/KodaPerformanceTests/ScanPerformanceTests.swift`
- Modify: `Package.swift` (anchor: `.testTarget(`) to add `KodaPerformanceTests`
- Test: `Tests/KodaPerformanceTests/ScanPerformanceTests.swift`

**Interfaces:**
- Produces: `PerformanceCorpus.directory() throws -> URL`, `PerformanceCorpus.fileCount`, `residentBytes()`, `PerformanceCorpus.isEnabled`.

- [ ] **Step 1: Write the corpus generator**
  Create `Scripts/make-perf-corpus.sh` and `chmod +x` it:
  ```bash
  #!/bin/bash
  # A real audio corpus for the performance suite: 1,000 encoded FLAC files across 100
  # albums by 25 artists, with diacritics in the tags so the folded search column is
  # exercised by the same strings a real library would carry.
  #
  # About 35 MB and about a minute to build. Idempotent, so it is built once.
  set -euo pipefail

  OUT="${1:?usage: make-perf-corpus.sh <output-dir> [ffmpeg-path] [file-count]}"
  FF="${2:-ffmpeg}"
  COUNT="${3:-1000}"
  STAMP="$OUT/.stamp-$COUNT"

  if [ -f "$STAMP" ]; then exit 0; fi
  mkdir -p "$OUT"

  ARTISTS=(Björk "Marion Vale" "The Ellery" "Kite Season" "Anouk Rivière" "Halvard Sund"
           "Petra Lindqvist" "Nils Frøen" "Ada Sørensen" "Tomás Aguirre" "Yuki Kawabata"
           "Rosalind Mbeki" "Cormac Ó Sé" "Freya Lindholm" "Sébastien Roux" "Ines Dvořák"
           "Kalinda Reyes" "Otto Brandt" "Mira Kovač" "Lucien Abadie" "Sanna Virtanen"
           "Teodor Ilić" "Amaia Etxeberria" "Johan Krogh" "Neve Ó Braonáin")
  WORDS=(Homogenic Zephyr Coastline Nightfall Ember Harbour Solstice Meridian Cinder
         Lantern Tidal Vespers Kestrel Marram Aurora Pelagic)

  # One 0.4 s tone per file. Short on purpose: this measures traversal, tag reading and
  # inserting, not decoding, and the scanner never decodes audio.
  i=0
  while [ "$i" -lt "$COUNT" ]; do
    album_index=$(( i / 10 ))
    artist="${ARTISTS[$(( album_index % ${#ARTISTS[@]} ))]}"
    album="${WORDS[$(( album_index % ${#WORDS[@]} ))]} ${album_index}"
    track=$(( (i % 10) + 1 ))
    dir="$OUT/$(printf '%03d' "$album_index")"
    mkdir -p "$dir"
    "$FF" -v error -y -f lavfi \
      -i "aevalsrc=0.5*sin(2*PI*440*t):s=44100:d=0.4:c=stereo" \
      -af aformat=sample_fmts=s16 \
      -metadata TITLE="${WORDS[$(( i % ${#WORDS[@]} ))]} ${i}" \
      -metadata ARTIST="$artist" \
      -metadata ALBUMARTIST="$artist" \
      -metadata ALBUM="$album" \
      -metadata TRACKNUMBER="$track" \
      -metadata DATE=$(( 1990 + (album_index % 30) )) \
      "$dir/$(printf '%02d' "$track")-track-$i.flac"
    i=$(( i + 1 ))
  done

  touch "$STAMP"
  ```

- [ ] **Step 2: Write the support file**
  Create `Tests/KodaPerformanceTests/PerformanceSupport.swift`:
  ```swift
  import Foundation
  import Darwin
  import KodaCore
  import KodaTestSupport

  /// The performance suite is opt-in: it builds a 1,000-file corpus and inserts 100,000
  /// rows, which is far too slow for the ordinary `swift test` loop.
  ///
  ///     KODA_PERF=1 swift test -c release --filter Performance
  enum PerformanceCorpus {

      static var isEnabled: Bool {
          ProcessInfo.processInfo.environment["KODA_PERF"] == "1" && Fixtures.isAvailable
      }

      static let fileCount = 1_000

      private static let outputDirectory = Fixtures.packageRoot
          .appendingPathComponent(".build", isDirectory: true)
          .appendingPathComponent("koda-perf-corpus", isDirectory: true)

      private static let lock = NSLock()
      private static var built = false

      static func directory() throws -> URL {
          lock.lock()
          defer { lock.unlock() }
          if built { return outputDirectory }
          guard let ffmpeg = Fixtures.ffmpegPath else { throw Failure.ffmpegMissing }

          let script = Fixtures.packageRoot
              .appendingPathComponent("Scripts/make-perf-corpus.sh", isDirectory: false)
          let process = Process()
          process.executableURL = URL(fileURLWithPath: "/bin/bash")
          process.arguments = [script.path, outputDirectory.path, ffmpeg, "\(fileCount)"]
          let pipe = Pipe()
          process.standardOutput = pipe
          process.standardError = pipe
          try process.run()
          let log = pipe.fileHandleForReading.readDataToEndOfFile()
          process.waitUntilExit()
          guard process.terminationStatus == 0 else {
              throw Failure.corpusFailed(String(decoding: log, as: UTF8.self))
          }
          built = true
          return outputDirectory
      }

      enum Failure: Error {
          case ffmpegMissing
          case corpusFailed(String)
      }
  }

  /// Resident footprint of this process, in bytes.
  func residentBytes() -> UInt64 {
      var info = mach_task_basic_info()
      var count = mach_msg_type_number_t(
          MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
      let status = withUnsafeMutablePointer(to: &info) { pointer in
          pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
              task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
          }
      }
      return status == KERN_SUCCESS ? info.resident_size : 0
  }

  func megabytes(_ bytes: UInt64) -> Double { Double(bytes) / 1_048_576 }

  /// Milliseconds spent in `body`.
  func milliseconds(_ body: () throws -> Void) rethrows -> Double {
      let start = DispatchTime.now().uptimeNanoseconds
      try body()
      return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
  }

  /// A RawMetadata carrying everything a stored Track knows, so 100k rows can be built
  /// out of real scanned metadata rather than invented strings.
  func rawMetadata(from track: Track, titleSuffix: String) -> RawMetadata {
      RawMetadata(title: track.title + titleSuffix, artist: track.artist,
                  albumArtist: track.albumArtist, album: track.album,
                  trackNumber: track.trackNumber, discNumber: track.discNumber,
                  year: track.year, genre: track.genre, duration: track.duration,
                  sampleRate: track.sampleRate, bitDepth: track.bitDepth,
                  channels: track.channels, codec: track.codec,
                  replayGainTrackGain: track.replayGainTrackGain,
                  replayGainTrackPeak: track.replayGainTrackPeak)
  }
  ```

- [ ] **Step 3: Write the failing test**
  Create `Tests/KodaPerformanceTests/ScanPerformanceTests.swift`:
  ```swift
  import Testing
  import Foundation
  import KodaArtwork
  import KodaCore
  import KodaLibrary
  import KodaMetadata
  import KodaTestSupport
  @testable import KodaScanner

  @Suite("Scan performance", .serialized, .enabled(if: PerformanceCorpus.isEnabled))
  struct ScanPerformanceTests {

      /// Enumeration measured 85,674 files/s with prefetched resource keys, which is what
      /// makes a 100k library about 1.2 s. The budget is deliberately a quarter of that:
      /// this test guards the prefetch, not the constant.
      @Test func enumerationThroughput() throws {
          let root = try PerformanceCorpus.directory()
          var seen = 0
          let elapsed = milliseconds {
              kodaEnumerateAudioFiles(root: root, onError: { _, _ in }, shouldStop: { false }) { _, _ in
                  seen += 1
              }
          }
          let perSecond = Double(seen) / (elapsed / 1000)
          print("ENUMERATION \(seen) files in \(String(format: "%.1f", elapsed)) ms = \(Int(perSecond)) files/s")
          #expect(seen == PerformanceCorpus.fileCount)
          #expect(perSecond >= 20_000, "enumeration fell to \(Int(perSecond)) files/s")
      }

      /// The whole pipeline: traverse, read tags, resolve one cover per album, insert.
      /// The doc's bounded producer/consumer arrangement costs +0.5 MB against the naive
      /// unbounded TaskGroup's +168.5 MB, so footprint is asserted as well as speed.
      @Test func fullScanThroughputAndFootprint() async throws {
          let root = try PerformanceCorpus.directory()
          let temp = try TempDirectory(prefix: "koda-perf-scan")
          defer { temp.remove() }

          let store = LibraryStore(fileURL: temp.file("library.sqlite"))
          try store.open()
          defer { store.close() }
          let artwork = ArtworkCache(directory: try temp.subdirectory("artwork"))
          let scanner = LibraryScanner(store: store, metadata: MetadataReader(), artwork: artwork)

          let before = residentBytes()
          let start = DispatchTime.now().uptimeNanoseconds
          await scanner.scan(folders: [root]) { _ in }
          let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
          let growth = megabytes(residentBytes() &- before)

          let imported = try store.trackCount()
          let perSecond = Double(imported) / (elapsed / 1000)
          print("SCAN \(imported) files in \(String(format: "%.0f", elapsed)) ms = \(Int(perSecond)) files/s, +\(String(format: "%.1f", growth)) MB")

          #expect(imported == PerformanceCorpus.fileCount)
          #expect(perSecond >= 500, "full scan fell to \(Int(perSecond)) files/s")
          #expect(growth < 200, "the scan grew the process by \(growth) MB")
      }

      /// A rescan of an unchanged library is a stat() per file and nothing else.
      @Test func rescanOfAnUnchangedLibraryIsCheap() async throws {
          let root = try PerformanceCorpus.directory()
          let temp = try TempDirectory(prefix: "koda-perf-rescan")
          defer { temp.remove() }

          let store = LibraryStore(fileURL: temp.file("library.sqlite"))
          try store.open()
          defer { store.close() }
          let artwork = ArtworkCache(directory: try temp.subdirectory("artwork"))
          let scanner = LibraryScanner(store: store, metadata: MetadataReader(), artwork: artwork)

          await scanner.scan(folders: [root]) { _ in }
          let start = DispatchTime.now().uptimeNanoseconds
          await scanner.scan(folders: [root]) { _ in }
          let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000

          print("RESCAN \(PerformanceCorpus.fileCount) unchanged files in \(String(format: "%.0f", elapsed)) ms")
          #expect(try store.trackCount() == PerformanceCorpus.fileCount)
          #expect(elapsed < 2_000, "an unchanged rescan took \(elapsed) ms")
      }
  }
  ```

- [ ] **Step 4: Run test to verify it fails**
  Run: `KODA_PERF=1 swift test --filter ScanPerformanceTests`
  Expected: FAIL with `warning: No matching test cases were run` because the target does not exist yet.

- [ ] **Step 5: Declare the target**
  In `Package.swift`, after the `KodaUITests` entry, add:
  ```swift
        // Opt-in: needs KODA_PERF=1, builds a 1,000-file corpus and inserts 100,000 rows.
        .testTarget(
            name: "KodaPerformanceTests",
            dependencies: ["KodaCore", "KodaLibrary", "KodaScanner", "KodaMetadata",
                           "KodaArtwork", "KodaTestSupport"],
            swiftSettings: mode
        ),
  ```

- [ ] **Step 6: Run test to verify it passes**
  Run: `KODA_PERF=1 swift test -c release --filter ScanPerformanceTests`
  Expected: 3 tests pass. First run spends about a minute in ffmpeg building the corpus.
  Also confirm the suite stays out of the way by default: `swift test --filter ScanPerformanceTests`
  runs 0 tests without `KODA_PERF`.

- [ ] **Step 7: Commit**
  ```bash
  git add -A && git commit -m "test(perf): measure scan throughput against a real 1,000-file corpus"
  ```

---

### Task 19: 100,000 tracks — load, search and memory

The rows here are real: the corpus is scanned first, then each scanned row is replicated under a distinct path, so every title, artist and album is a string the metadata reader actually produced, diacritics and all.

**Files:**
- Create: `Tests/KodaPerformanceTests/LibraryPerformanceTests.swift`
- Test: `Tests/KodaPerformanceTests/LibraryPerformanceTests.swift`

**Interfaces:**
- Consumes: `PerformanceCorpus`, `residentBytes()`, `milliseconds(_:)`, `rawMetadata(from:titleSuffix:)` from Task 18; `LibraryStore.performBatch(_:)`.

- [ ] **Step 1: Write the failing test**
  Create `Tests/KodaPerformanceTests/LibraryPerformanceTests.swift`:
  ```swift
  import Testing
  import Foundation
  import KodaArtwork
  import KodaCore
  import KodaLibrary
  import KodaMetadata
  import KodaScanner
  import KodaTestSupport

  @Suite("Library performance", .serialized, .enabled(if: PerformanceCorpus.isEnabled))
  struct LibraryPerformanceTests {

      static let targetRows = 100_000

      /// Scan the real corpus, then replicate its rows to 100k under distinct paths.
      /// Built once and handed to every test in the suite.
      private static func makeHundredThousand() throws -> (LibraryStore, TempDirectory) {
          let temp = try TempDirectory(prefix: "koda-perf-library")
          let store = LibraryStore(fileURL: temp.file("library.sqlite"))
          try store.open()

          let corpus = try PerformanceCorpus.directory()
          let reader = MetadataReader()
          var seeds: [(URL, RawMetadata)] = []
          kodaEnumerateAudioFilesForPerf(root: corpus) { url in
              if let meta = try? reader.read(url: url, includeArtwork: false) {
                  seeds.append((url, meta))
              }
          }
          #expect(!seeds.isEmpty)

          let copies = Int((Double(targetRows) / Double(seeds.count)).rounded(.up))
          try store.performBatch {
              for copy in 0..<copies {
                  for (url, meta) in seeds {
                      var row = meta
                      row.title = (meta.title ?? url.lastPathComponent) + " \(copy)"
                      let path = "/library/\(copy)/\(url.lastPathComponent)"
                      try store.upsert(url: URL(fileURLWithPath: path), metadata: row,
                                       artworkKey: "0123456789abcdef0123",
                                       fileSize: 4_000_000,
                                       modifiedAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       fileID: "v:perf#\(copy)")
                  }
              }
          }
          return (store, temp)
      }

      /// 46 ms measured for a full 100k load against JSON's 496 ms. The budget guards the
      /// covering browse index and the raw-SQLite decode path, not the constant.
      @Test func fullLoadAndResidentMemory() throws {
          let (store, temp) = try Self.makeHundredThousand()
          defer { store.close(); temp.remove() }
          #expect(try store.trackCount() >= Self.targetRows)

          let before = residentBytes()
          var tracks: [Track] = []
          let elapsed = try milliseconds { tracks = try store.allTracks() }
          let growth = megabytes(residentBytes() &- before)

          print("LOAD \(tracks.count) tracks in \(String(format: "%.0f", elapsed)) ms, +\(String(format: "%.1f", growth)) MB")
          #expect(tracks.count >= Self.targetRows)
          #expect(elapsed <= 250, "a full load took \(elapsed) ms against a 46 ms baseline")
          #expect(growth <= 150, "a loaded library cost \(growth) MB against a 63 MB baseline")

          // The browse order must come out of the index, not a sort in memory.
          let firstFew = tracks.prefix(3).map { kodaSortKey($0.albumArtist) }
          #expect(firstFew == firstFew.sorted())
      }

      /// Albums and artists are derived by GROUP BY on every call, so they have to stay
      /// cheap at 100k rows or the sidebar stalls.
      @Test func derivedAlbumsAndArtists() throws {
          let (store, temp) = try Self.makeHundredThousand()
          defer { store.close(); temp.remove() }

          var albums: [Album] = []
          var artists: [Artist] = []
          let albumsMs = try milliseconds { albums = try store.albums() }
          let artistsMs = try milliseconds { artists = try store.artists() }

          print("ALBUMS \(albums.count) in \(String(format: "%.0f", albumsMs)) ms, ARTISTS \(artists.count) in \(String(format: "%.0f", artistsMs)) ms")
          #expect(!albums.isEmpty)
          #expect(!artists.isEmpty)
          #expect(albumsMs <= 400)
          #expect(artistsMs <= 400)
      }

      /// Search is two phases on purpose: an id-only covering scan, then at most `limit`
      /// primary key lookups. Selecting whole rows and sorting in SQL made a query whose
      /// matches all sort last cost 85 ms instead of 1 ms, so this asserts on p95 across a
      /// spread of queries rather than on one lucky one.
      @Test func searchLatencyAtOneHundredThousandRows() throws {
          let (store, temp) = try Self.makeHundredThousand()
          defer { store.close(); temp.remove() }

          let queries = ["bjork", "zephyr", "marion vale", "kite season", "homogenic",
                         "aurora", "pelagic 7", "ada sorensen", "nils froen", "vespers",
                         "zzzz-no-such-thing", "tomas aguirre", "kestrel", "solstice 3",
                         "anouk riviere", "cormac o se", "meridian", "lantern", "ember",
                         "yuki kawabata"]
          var samples: [Double] = []
          for _ in 0..<10 {
              for query in queries {
                  var hits: [Track] = []
                  samples.append(try milliseconds { hits = try store.search(query, limit: 100) })
                  #expect(hits.count <= 100)
              }
          }
          samples.sort()
          let p50 = samples[samples.count / 2]
          let p95 = samples[Int(Double(samples.count) * 0.95)]
          print("SEARCH p50 \(String(format: "%.2f", p50)) ms, p95 \(String(format: "%.2f", p95)) ms over \(samples.count) queries")
          #expect(p95 <= 25, "search p95 was \(p95) ms against a ~1 ms baseline")

          // Diacritic folding still holds at scale.
          #expect(try !store.search("bjork", limit: 10).isEmpty)
      }
  }

  /// Local traversal helper: the scanner's own enumerator is internal to KodaScanner and
  /// this file only needs the paths.
  func kodaEnumerateAudioFilesForPerf(root: URL, body: (URL) -> Void) {
      guard let enumerator = FileManager.default.enumerator(
          at: root, includingPropertiesForKeys: [.isRegularFileKey],
          options: [.skipsHiddenFiles]) else { return }
      for case let url as URL in enumerator
      where kodaAudioExtensions.contains(url.pathExtension.lowercased()) {
          body(url)
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**
  Run: `KODA_PERF=1 swift test -c release --filter LibraryPerformanceTests`
  Expected: FAIL to compile with `error: cannot find 'kodaEnumerateAudioFilesForPerf' in scope` if the helper at the bottom of the file was dropped, otherwise it runs. Fix and rerun until it runs.

- [ ] **Step 3: Run and record the numbers**
  Run: `KODA_PERF=1 swift test -c release --filter LibraryPerformanceTests 2>&1 | grep -E "LOAD|ALBUMS|SEARCH"`
  Expected: 3 tests pass. Paste the three printed lines into the commit message so the
  baseline is in the history.

- [ ] **Step 4: Commit**
  ```bash
  git add -A && git commit -m "test(perf): measure 100k load, derived queries, search latency and memory

  <paste the LOAD / ALBUMS / SEARCH lines here>"
  ```

---

### Task 20: Cold launch

`swift test` cannot measure launch, because launch is dyld plus AppKit plus the first library load. This one is measured against the built `.app`.

**Files:**
- Create: `Sources/Koda/LaunchBench.swift`
- Modify: `Sources/Koda/KodaApp.swift:29-33` (anchor: `await model.bootstrap()`)
- Create: `Scripts/bench-launch.sh`
- Test: `Scripts/bench-launch.sh` itself

**Interfaces:**
- Produces: `LaunchBench.reportAndExitIfRequested(trackCount:)`; env contract `KODA_BENCH_LAUNCH=1` plus `KODA_BENCH_T0=<unix seconds>`.

- [ ] **Step 1: Write the hook**
  Create `Sources/Koda/LaunchBench.swift`:
  ```swift
  import Foundation

  /// Launch timing, for `Scripts/bench-launch.sh` only.
  ///
  /// The wall clock starts in the shell rather than in here, because half of a cold launch
  /// is dyld and AppKit and neither of those is running any of our code yet. The script
  /// puts its own start time in KODA_BENCH_T0 and we subtract it once the library is on
  /// screen.
  enum LaunchBench {

      static func reportAndExitIfRequested(trackCount: Int) {
          let environment = ProcessInfo.processInfo.environment
          guard environment["KODA_BENCH_LAUNCH"] == "1" else { return }
          guard let raw = environment["KODA_BENCH_T0"], let start = Double(raw) else { return }

          let elapsed = (Date().timeIntervalSince1970 - start) * 1000
          print("koda.launch.ms=\(Int(elapsed.rounded())) tracks=\(trackCount)")
          fflush(stdout)
          exit(0)
      }
  }
  ```

- [ ] **Step 2: Call it**
  In `Sources/Koda/KodaApp.swift`, extend the `.task` block:
  ```swift
                  .task {
                      menu.follow(model)
                      PlaybackKeyMonitor.shared.install(model: model)
                      await model.bootstrap()
                      LaunchBench.reportAndExitIfRequested(trackCount: model.tracks.count)
                  }
  ```

- [ ] **Step 3: Write the bench script**
  Create `Scripts/bench-launch.sh` and `chmod +x` it:
  ```bash
  #!/bin/bash
  # Cold launch: process start to library on screen, five runs, median reported.
  #
  #   bash build-app.sh
  #   bash Scripts/bench-launch.sh
  #
  # The app is run straight from the bundle rather than through `open` so the shell is the
  # parent and the timing includes dyld.
  set -euo pipefail

  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  BIN="$ROOT/build/Koda Music.app/Contents/MacOS/Koda"
  RUNS="${RUNS:-5}"
  BUDGET_MS="${BUDGET_MS:-1500}"

  [ -x "$BIN" ] || { echo "no app at $BIN, run: bash build-app.sh" >&2; exit 1; }

  samples=()
  for _ in $(seq 1 "$RUNS"); do
    T0="$(python3 -c 'import time; print(time.time())')"
    line="$(KODA_BENCH_LAUNCH=1 KODA_BENCH_T0="$T0" "$BIN" 2>/dev/null | grep '^koda.launch.ms=' || true)"
    [ -n "$line" ] || { echo "no timing line, the app exited before bootstrap finished" >&2; exit 1; }
    ms="${line#koda.launch.ms=}"
    ms="${ms%% *}"
    echo "  run: ${ms} ms  (${line#* })"
    samples+=("$ms")
  done

  median="$(printf '%s\n' "${samples[@]}" | sort -n | awk '{a[NR]=$1} END {print a[int((NR+1)/2)]}')"
  echo "median: ${median} ms (budget ${BUDGET_MS} ms)"
  [ "$median" -le "$BUDGET_MS" ] || { echo "OVER BUDGET" >&2; exit 1; }
  ```

- [ ] **Step 4: Run it against an empty library**
  Run:
  ```bash
  bash build-app.sh && bash Scripts/bench-launch.sh
  ```
  Expected: five timing lines and a median under 1500 ms.

- [ ] **Step 5: Run it against 100,000 tracks**
  Point the app at the database the performance suite builds, so launch is measured with a
  real library behind it rather than an empty one:
  ```bash
  KODA_PERF=1 swift test -c release --filter LibraryPerformanceTests
  ```
  then copy the largest `library.sqlite` that run left in `/var/folders/**/koda-perf-library-*`
  over `~/Library/Application Support/co.sistercreatives.koda/library.sqlite` (back up
  whatever is there first), and run `bash Scripts/bench-launch.sh` again. Record the median.
  Restore your own database afterwards.

- [ ] **Step 6: Commit**
  ```bash
  git add -A && git commit -m "test(perf): add a cold launch benchmark

  Empty library median <N> ms, 100k tracks median <N> ms."
  ```

---

### Task 21: Close the loop

**Files:**
- Modify: `docs/superpowers/specs/2026-08-13-koda-music-design.md:191-204` (anchor: `## 9. Known gaps`)
- Test: the whole suite

**Interfaces:**
- Consumes: everything above. Produces: a design doc that is true again.

- [ ] **Step 1: Verify everything, in one pass**
  ```bash
  swift build 2>&1 | grep -cE "error:|warning:"   # expect 0
  swift test                                       # expect every suite green
  KODA_PERF=1 swift test -c release --filter Performance
  bash build-app.sh
  open -n --env KODA_LIBRARY_FOLDER=<a real music folder> "build/Koda Music.app"
  ```
  In the running app: scan completes, an album plays, F8 pauses, the scrubber tracks, and
  quitting and relaunching restores the queue and position.

- [ ] **Step 2: Rewrite section 9 of the design doc**
  Delete the three gaps this plan closed (`onError` severity, Swift 5 language mode, tests
  cover `KodaCore` only) and add one line under section 6 recording the measured numbers
  from Tasks 18 to 20 alongside the existing ones. Leave the MP3 gapless, playlists and app
  icon gaps alone; they are not this plan's work.

- [ ] **Step 3: Add a testing note to the doc**
  Under section 3, add:
  ```markdown
  **Tests.** One test target per module, all swift-testing: XCTest is not installable on a
  machine with no Xcode. Audio fixtures are generated by `Tests/Fixtures/make-fixtures.sh`
  with ffmpeg into `.build/koda-fixtures`, so nothing binary is committed and every
  assertion is reproducible from scratch. Audio behaviour is asserted through
  `AudioEngine`'s offline manual-rendering seam rather than in real time.
  ```

- [ ] **Step 4: Commit**
  ```bash
  git add -A && git commit -m "docs: close the gaps this plan fixed and record the new baselines"
  ```

