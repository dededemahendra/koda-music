# Koda Music — implementation plans, in execution order

Four plans, **102 TDD tasks** in total. They were written in parallel by four planners who could not see each other's work, then sequenced and reconciled. The conflicts they contained have been fixed in place; the notes below record where one plan depends on another, because those dependencies are load-bearing and not obvious from inside any single file.

**Start here:** `2026-08-14-finish-v1.md`, **Task 1**. It runs `git init`. The project is not a git repository yet, and every other task in every other plan ends in a commit, so nothing else can begin until Task 1 has run. Do not start any other plan first.

Every plan is executed with `superpowers:subagent-driven-development` (preferred) or `superpowers:executing-plans`, task by task, with a review gate at the end of each task.

---

## Execution order

| # | Plan | Tasks | When |
|---|---|---|---|
| 1 | [`2026-08-14-finish-v1.md`](2026-08-14-finish-v1.md) | 30 | First. Task 1 creates the repository. |
| 2 | [`2026-08-14-hardening.md`](2026-08-14-hardening.md) — **Parts 1, 2 and 4 only** (Tasks 1-11, 18-21) | 15 | Second. |
| 3 | [`2026-08-14-new-capabilities.md`](2026-08-14-new-capabilities.md) | 31 | Third. |
| 4 | [`2026-08-14-design-polish.md`](2026-08-14-design-polish.md) | 20 | Fourth. |
| 5 | [`2026-08-14-hardening.md`](2026-08-14-hardening.md) — **Part 3 only** (Tasks 12-17) | 6 | Last, after everything else. |

The hardening plan is deliberately split. The reason is in the "Cross-plan dependencies" section below and in a banner at the head of its Part 3.

---

## 1. Finish v1 — `2026-08-14-finish-v1.md` (30 tasks)

Creates the git repository and a `.gitignore`, migrates the test suite off XCTest (which does not exist on this machine) onto swift-testing, and then clears the five interaction defects that break core use: the window dragging when you drag the scrubber, search never giving the keyboard back, the sidebar highlighting the wrong section, the Up Next card slicing its last row, and the queue row being drawn at two different sizes in two different views. From there it ships what v1 still owes: a pure, testable `PlayQueue` extracted out of `AppModel`; playlists end to end (SQLite schema, store, model, sidebar section, detail page, drag-and-drop); the queue panel and one shared track context menu; an output device picker; album ReplayGain with a settings window; MP3 and AAC gapless proved against measured thresholds; and a code-drawn app icon.

**It sits first because everything else stands on it.** It is the only plan that creates the repository. It also produces the vocabulary the other three consume: `PlayQueue`, `Playlist`, `TrackSelection`, `AudioOutputRouting`, `AudioSettings`, `Route.playlist(Int64)`, `AppModel.selection`, `TrackContextMenu`, the `playlists` and `playlist_items` tables, and the `Theme.queueRowHeight` / `queueArtSide` tokens. Plan 3's smart playlists extend Plan 1's playlists table rather than making a parallel one; Plan 3's tag editor hangs off Plan 1's selection model; Plan 4's design system has to carry Plan 1's Theme tokens forward.

## 2. Hardening — `2026-08-14-hardening.md`, Parts 1, 2 and 4 (15 of 21 tasks)

Turns a working slice into something defensible. Part 1 builds a per-module regression suite on reproducible ffmpeg fixtures, adds a non-shipping `KodaTestSupport` target, and adds an offline manual-rendering seam to `AudioEngine` so audio behaviour can be asserted deterministically rather than by ear. Part 2 puts a severity on playback errors, so a failure to prepare the *next* track stops pausing the *current* one, and makes `AppModel` constructible with test doubles. Part 4 measures scan throughput, 100k-track load, search latency, resident memory and cold launch against a real corpus, with every test printing its actual figure whether it passes or fails.

**It sits second because it is a safety net for the two large plans that follow.** Plans 3 and 4 add a great deal of code to modules that, before this plan, had almost no tests. Running the regression suite first means those plans break something visibly rather than quietly. Its Part 3 is the exception and runs last; see below.

## 3. New capabilities — `2026-08-14-new-capabilities.md` (31 tasks)

The six things v1 deliberately left out: tag editing (hand-rolled FLAC Vorbis-comment, ID3v2 and MPEG-4 writers, every write atomic, unknown frames copied verbatim, a dry run and one level of undo), play counts and smart playlists, a ten-band equaliser attached once and never reconnected, opt-in Last.fm scrobbling quarantined in a new `KodaScrobble` target, local-only lyrics, and folder browsing.

**It sits third because it is the last plan that changes behaviour.** It needs Plan 1's playlists table, `Route`, selection model and shared context menu; it needs Plan 2's regression suite to catch what it breaks in the audio graph and the library store. It comes before the design plan because polishing an interface and then adding six features to it is work done twice.

**Read its Global Constraints before writing a line.** This plan was drafted against XCTest, which does not exist here, so every test code block in it is wrong as written and must be transcribed to swift-testing. The constraints section carries the full mechanical conversion table and a worked example.

## 4. Design and polish — `2026-08-14-design-polish.md` (20 tasks)

Builds the repo's own screenshot and pixel-measurement toolkit, then turns `Theme.swift` into a real design system — colour tokens, an eight-step space ladder, eleven type roles, nine icon roles, five elevations, a ten-role motion table that honours Reduce Motion — and enforces it with a lint that fails the build on any raw font size, colour, shadow, radius or hex literal in a view. It then fixes the eight outstanding visual defects, builds the six missing states (first run, determinate scanning, missing files, disconnected drives, very long titles, empty search) and makes the window behave. Every visual task is accepted by a screenshot captured at exactly 1280x840 and measured with a pixel probe against exact numbers, not by opinion.

**It sits fourth because a design system is only worth building over the finished set of views.** By the time it runs, Plans 1 and 3 have added around a dozen files to `Sources/KodaUI/Views/`; the lint's burn-down list covers all of them, and the plan says so explicitly in Task 3.

## 5. Hardening, Part 3 — Swift 6 strict concurrency (6 tasks)

`2026-08-14-hardening.md`, Tasks 12 to 17. Moves every target from `.swiftLanguageMode(.v5)` to `.v6`, module by module in dependency order, and deletes the `mode` constant from `Package.swift`.

**It runs last, and this is the single most important sequencing decision in the programme.** Part 3 deletes the `mode` constant that Plans 3 and 4 both still edit and pass to `swiftSettings:`; running it earlier breaks their `Package.swift` edits outright. Worse, Plan 3 adds a whole `KodaScrobble` target built on `URLSession`, a Keychain wrapper, a persisted queue with its own retry timer, an `AVAudioUnitEQ` on the audio graph and hand-rolled tag writers doing file I/O; Plan 4 adds two AppKit notification observers. Every one of those is new non-`Sendable` surface that would invalidate a completed migration. Migrating before them means migrating twice.

---

## Cross-plan dependencies (all of these are real; none is optional)

1. **Everything depends on Plan 1 Task 1.** It is the `git init`. No plan has a commit step that can run before it.
2. **Plan 2 Part 3 must run after Plans 3 and 4.** Table row 5 above. Plans 3 and 4 both state `.v5` in their own constraints and both edit `Package.swift`; Part 3 removes the constant they use.
3. **Plan 3's smart playlists extend Plan 1's `playlists` table** via `ALTER TABLE` (`is_smart`, `rules_json`), not a parallel structure. Plan 3's Task 15 opens with a `.schema playlists` check and says to rename mechanically if Plan 1's spelling differs. GRDB migration identifiers are now `v1_tracks`, `v2_playlists`, `v3_album_replaygain` (Plan 1), then `v4_play_stats`, `v5_smart_playlists` (Plan 3), in that order and with no duplicate prefix.
4. **Plan 3's tag editor reuses Plan 1's selection.** `TrackSelection`, `AppModel.selection`, `AppModel.tracksForCommand(startingAt:shownIn:)` and `TrackContextMenu` all come from Plan 1 Tasks 13, 14 and 18. Plan 3 Task 10 adds one menu item and one sheet, and does not touch `TrackListView.swift`.
5. **Plan 3's EQ must survive Plan 1's `rebuildGraph(atRate:)`.** Plan 1 Task 25's opt-in "follow the track's sample rate" is the only code besides `init` that calls `engine.connect`. Plan 3 Task 18 Step 3b routes it through the EQ node; without that, the equaliser silently drops out of the signal path after the first track at a different rate.
6. **Plan 4's `Theme.swift` rewrite must carry Plan 1's queue tokens.** `queueRowHeight` (56) and `queueArtSide` (44) are in the replacement and asserted by a test, because a wholesale file replacement is exactly how they would be lost.
7. **Plan 4's `content(_:)` rewrite in `NowPlayingView` must carry Plan 3's lyrics column.** Plan 4 Task 11 is written against the two-column composition and says how to fold the third column back in.
8. **One `KodaTests` dependency array, four plans editing it.** Plan 1 adds `KodaUI` and `exclude: ["Fixtures/gapless"]`; Plan 2 adds `KodaTestSupport`; Plan 3 adds `KodaScanner` and `KodaScrobble`. Every one of those edits is now written as an *append*. Never retype the array from a code block — you will drop another plan's dependency.
9. **Four plans update `docs/superpowers/specs/2026-08-13-koda-music-design.md`** (Plan 1 Task 30, Plan 2 Task 17 Step 6, Plan 3 Task 31, Plan 4 Task 20). They edit different bullets and the last one to run wins the file, so run them in plan order and read the current text before editing.

## Standing environment facts, true for all four plans

- macOS 26.4 arm64, Swift 6.1.2, SwiftPM only. **`xcodebuild` does not exist.** No Xcode.
- The only SDK is `MacOSX15.5.sdk`; deployment target is macOS 14. No macOS 26-only API, no Liquid Glass.
- **XCTest is not installed.** `import XCTest` fails with `no such module 'XCTest'`. swift-testing (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`) ships with the Command Line Tools and is the only test framework available.
- SwiftData cannot be used: Command Line Tools ship no `libSwiftDataMacros.dylib`, so `@Model` does not compile. Persistence is SQLite via GRDB 7.11.1.
- Build the app: `bash build-app.sh`. Run tests: `swift test`. The build stays at **zero warnings** throughout.
- Australian English in user-facing strings, sentence case, no em dashes, no exclamation marks in UI copy. Dark only, `#0A0A0A` canvas.
