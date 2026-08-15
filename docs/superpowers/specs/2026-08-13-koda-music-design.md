# Koda Music — design

**Status:** v1 feature-complete. 2026-08-16.

A local-library music player for macOS with a Tidal-style dark interface. Point it at folders of
audio files; it scans them, builds a library, and plays them. No accounts, no network, no telemetry.

Every technical claim below was verified on the target machine before being written down. Where a
finding contradicts the obvious approach, the measurement is given, because the obvious approach
usually looks like it works.

---

## 1. Scope

**In v1:** library scan and watch; browse by album, artist and track; instant search; play queue with
shuffle and repeat; gapless playback; FLAC, ALAC, MP3, AAC, WAV and AIFF including hi-res; ReplayGain;
user-created playlists; media keys, Control Centre and dock menu; a menu-bar presence; and restoring
the queue and playback position across launches.

**Explicitly out:** scrobbling, lyrics, an equaliser, CD ripping, tag *editing*, streaming of any kind,
an iOS companion, smart or auto playlists.

**Ruled out at the start, with reasons.** Streaming from Tidal or Spotify is not buildable: Tidal has
no public playback API, and Spotify has no first-party macOS playback SDK, so a "Tidal client" could
only ever be a remote control for the official app. Apple Music tracks are DRM-protected and cannot be
played by a third party. Local files are the only source where this interface can be built end to end.

---

## 2. Platform constraints

These are properties of the machine, not preferences, and they shaped several decisions.

- **No Xcode.** Only Command Line Tools. `xcodebuild` does not exist. The app is built with Swift
  Package Manager and a hand-written `.app` bundle (`build-app.sh`).
- **The SDK is macOS 15.5**, even though the OS is 26.4. No macOS 26-only API is available — no Liquid
  Glass, no `glassEffect`. Deployment target is macOS 14.
- **SwiftData does not compile.** Command Line Tools ship `SwiftData.framework` but not
  `libSwiftDataMacros.dylib`, so every `@Model` fails. This is not a preference call.
- **XCTest does not exist.** There is no `XCTest.framework` in the SDK; importing it fails with
  "no such module". swift-testing (Testing library 124.4) is present, so every test uses
  `@Test` / `#expect`. Note that `swift build` does **not** build test targets, so a package can
  build clean while its tests do not compile — always run `swift test`.
- **Ad-hoc signing is sufficient** for everything the app does, including media keys and Control
  Centre. A Developer ID is needed only to distribute it — a locally built bundle carries no quarantine
  attribute, but a downloaded one would be blocked.

---

## 3. Architecture

Eight modules as SPM library targets plus a thin executable, so each is testable on its own and no
module knows about more than it needs.

| Module | Responsibility | Depends on |
|---|---|---|
| `KodaCore` | Models and the protocols every seam is expressed in | — |
| `KodaMetadata` | Tag, artwork and format reading | Core |
| `KodaLibrary` | SQLite store, queries, search | Core, GRDB |
| `KodaArtwork` | Artwork hashing, thumbnails, ambient colour | Core |
| `KodaScanner` | Folder traversal, incremental rescan, FSEvents | Core, Metadata, Library, Artwork |
| `KodaAudio` | Gapless engine, output devices | Core |
| `KodaSystem` | Now Playing, remote commands, dock and menu bar | Core |
| `KodaUI` | `AppModel` orchestration and all SwiftUI views | all of the above |
| `Koda` | `@main`, app delegate, window and menu setup | KodaUI |

`KodaCore/Contracts.swift` is the contract: `MetadataReading`, `ArtworkCaching`, `LibraryStoring`,
`AudioPlaying`, `SystemIntegrating`. Modules were implemented in parallel against it by agents that
never saw each other's code, and the package compiled with two trivial corrections — which is the
strongest evidence available that the boundaries are drawn in the right places.

`AppModel` is the only object that knows all six implementations exist. Views read published state
from it and call methods on it; they never touch a module directly.

---

## 4. Audio — the core of the thing

**One player node, one pinned render format.** The graph above `outputNode` is Float32,
non-interleaved, stereo, and is never reconfigured. `engine.start()` succeeds even when the device runs
at a different rate; the AUHAL absorbs the mismatch.

Each track streams through **one stateful `AVAudioConverter`** in ~100 ms chunks, scheduled with
`at: nil`, which concatenates sample-exactly. Measured: **0.0000 samples of join error**, including
across a 44.1 → 48 kHz track change, at 146.9 dB SRC signal-to-noise.

The three alternatives are not merely worse, they are broken:

| Approach | Measured failure |
|---|---|
| Two player nodes into `mainMixer` | −17.4 frames of group delay the scheduler ignores; −0.3 dB glitch |
| A fresh converter per chunk | 19.59 samples discontinuity per boundary, **41% of audio silently dropped** |
| `memcpy` file frames into an engine-format buffer | 606.375 Hz where 660 Hz was intended — no error, no gap |

That last one is why buffers are always built with `file.processingFormat`. It fails silently and
sounds plausible.

**Position.** `playerTime.sampleTime` is one monotonic counter that never resets at a track change and
knows nothing about files, so `SegmentTimeline` keeps an explicit table mapping frame ranges to
(track, seconds). Every read of the player clock is guarded by
`isSampleTimeValid || isHostTimeValid` — without it, `playerTime(forNodeTime:)` raises an
Objective-C exception that cannot be caught and kills the process.

**ReplayGain** is multiplied into the PCM during conversion. `player.volume` ramps over 576 frames
(12 ms) and is node-wide, so it would bleed the previous track's gain across a gapless join.
Verified end to end: a −6.42 dB tag produces a measured RMS ratio of 0.4775293 against 0.4775293
expected.

**Cancellation.** `stop()` is the only usable cancel and costs 2048 frames (42.67 ms) of real silence.
`reset()` is a trap — the node renders silence permanently until a later `stop()` revives it. The
prebuffer is held at ~2 s so ordinary queue edits never need either.

**Hi-res.** Default is the fixed graph; resampling at 146.9 dB is inaudible. An optional
"follow track sample rate" mode retunes the device per track, accepting a brief gap, because changing
a device's nominal rate stops the engine (the notification arrives ~200 ms later, by which time
`isRunning` is already false). Exclusive/hog mode is **not** offered: a non-owner reads hog mode as
`-1` even while another process holds the device, so it cannot be implemented honestly.

---

## 5. Metadata

A hybrid reader dispatched on file extension, because no single API is correct for every format.

**FLAC goes entirely through a pure-Swift parser.** macOS exposes Vorbis comments only under an
undocumented keyspace (`org.xiph.vorbis-comment`), `commonMetadata` is empty for FLAC, and the
embedded PICTURE block is **unreachable through any system API** — `AVURLAsset` sees zero picture
items, and `kAudioFilePropertyAlbumArtwork` returns `noErr` with a NULL `CFData`, so checking the
status code alone reports success on nothing. The parser handles STREAMINFO, Vorbis comments,
ReplayGain, the native type-6 PICTURE block, and artwork stored as a base64
`METADATA_BLOCK_PICTURE` comment. It is also about 4× faster than `AVURLAsset`.

**Durations do not come from `AVURLAsset.duration`** for MP3 or FLAC: it reports the block-padded
length (3.030 s for a 3.000 s file). FLAC durations come from STREAMINFO, MP3 from the packet table.

`kAudioFilePropertyAlbumArtwork` is unsupported for MP3 entirely; MP3 artwork comes from ID3 `APIC`.

---

## 6. Library and scanning

**SQLite via GRDB.** Measured at 100,000 tracks: full load 46 ms and 63 MB resident, against JSON's
496 ms, 171 MB, and 364 ms to rewrite on every single tag edit. Albums and artists are derived by
query rather than stored, so a track edit never has to maintain a second table. Search matches against
a folded column so "bjork joga" finds "Björk — Jóga".

**Scanning** enumerates at ~85,674 files/s with prefetched resource keys, so a 100k library is about
1.2 s. Metadata extraction uses a bounded producer/consumer pipeline: +0.5 MB, against +168.5 MB and
3.6× slower for the naive unbounded `TaskGroup`. Rescans skip unchanged files by size, modification
date and file identifier.

Three traps that are handled deliberately:

- An ejected volume and a deleted file **both** raise `NSCocoaErrorDomain` 260. Treating 260 as
  "deleted" would erase a user's library the moment they unplug a drive, so the volume is checked
  first and the scan aborts rather than deleting.
- `URL.resourceValues()` caches on the URL instance and will report stale sizes.
- FSEvents flags are cumulative per path, not a per-event log, so the change type is never inferred
  from flags — the path is re-stat'd. Atomic-save sidecar files are filtered out.

---

## 7. System integration

`MPRemoteCommandCenter` **only**. It receives F7/F8/F9 while backgrounded with no TCC grant and no
entitlement, and serves Control Centre, Siri and AirPods through one implementation. A `CGEventTap` is
deliberately not shipped: it requires Accessibility, macOS 26 refuses to prompt for it, and an ad-hoc
signature's cdhash changes on every code edit, so the grant would break on every rebuild.

F8 maps to `togglePlayPause`, not `play`. Now Playing is pushed only on real changes — track change,
play/pause, seek, rate change — because MediaRemote extrapolates position itself and discards
identical updates. `LSUIElement` is omitted: a Dock icon and a menu-bar item coexist without it.

Sessions autosave every 8 s as well as on transitions, because `applicationWillTerminate` fires on
⌘Q but not on `SIGTERM` or `SIGKILL`.

---

## 8. Interface

Dark only, `#0A0A0A`. A hand-rolled `HStack` sidebar at a fixed 160 pt rather than
`NavigationSplitView`, which needed five extra modifiers to reach the right colour and still injected
its own divider, a draggable width fighting the fixed spec, and an unrequested item into the Help menu.

The Tracks view is a `LazyVStack`, not `Table`: native `Table` cannot be fully themed — its header and
zebra striping resist restyling. Measured at 5,000 album cells, the grid scrolls locked to the display
refresh (p50 = p95 = 13.34 ms).

The now-playing view is the one place the design raises its voice: large artwork, ambient background
sampled from the cover, format badge, up-next list. Everywhere else stays calm.

---

## 9. Known gaps

- **`onError` has no severity.** The engine reports fatal and non-fatal conditions through
  one channel, and `AppModel` pauses playback on all of them. No reproduction has been
  found, but the design is wrong and should be split.
- **Swift 5 language mode** is set on every target. Strict concurrency was deferred
  deliberately while eight modules were built in parallel; it should be revisited now the
  boundaries have settled.
- **Test coverage is uneven.** `KodaCore` and the playlist half of `KodaLibrary` have real
  suites, as do the gapless join and the ReplayGain calculation. `KodaScanner`,
  `KodaArtwork` and the SwiftUI views are still covered by manual checks only.
- **Four build warnings.** They arrive from a newer toolchain than the one this was written
  against (Swift 6.3.3 against 6.1.2): one deliberate `AVSyncMetadata` deprecation, one
  unsafe-pointer warning in `HAL.array`, and two `Sendable` warnings from `AppModel`'s
  search closure. None is new code, and none has been touched.

### Closed since 2026-08-13

- **Tests could not run at all.** Command Line Tools ship no XCTest module for macOS, so
  `swift test` failed to build. The suite is swift-testing now, which Command Line Tools
  do ship. Note that plain `swift test` still does not work: SwiftPM puts neither
  `Testing.framework` nor `lib_TestingInterop.dylib` on a search path, so the suite is run
  through `run-tests.sh`, which supplies both. 102 tests pass.
- **MP3 gapless is verified.** Against ffmpeg-produced fixtures, an MP3 whose packet table
  reports a LAME trim of 576 + 1,080 frames around 88,200 valid ones reports
  `AVAudioFile.length == 88,200` — the trim is already applied — and the reader delivers
  exactly 88,200. Measured join error **0.0722 samples** for MP3 and **0.0391** for AAC
  (priming 1,024, remainder 888), against a WAV/FLAC baseline of **0.0725**, which is the
  phase estimator's own floor on bit-exact data. `manualEncoderDelayTrim` therefore stays
  off: applying the trim twice would cut 576 real frames off the front of every track.
- **Playlists are built.** Two tables, `playlists` and `playlist_items`, with duplicates
  allowed and items addressed by position. Sidebar section, detail page, drag to add,
  drag to reorder, rename and delete.
- **The window is no longer draggable by its controls.** `isMovableByWindowBackground` was
  making AppKit start a window drag on mouseDown before any SwiftUI gesture could
  recognise: a 200 pt drag on the scrubber moved the window 200 pt and never seeked. Drag
  is opt-in now, through one region covering the empty title strip.
- **Album ReplayGain is read and stored** (migration `v3_album_replaygain`), and the
  settings window offers off/track/album with a preamp and clipping prevention.
- **An output device picker exists**, speaking in device UIDs rather than `AudioDeviceID`,
  and falling back to the system output with a banner when a remembered device has gone.
- **An app icon exists**, drawn by `tools/make-icon.swift`.
