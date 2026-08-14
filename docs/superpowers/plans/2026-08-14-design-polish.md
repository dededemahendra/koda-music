# Design and Polish Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn Koda's working vertical slice into a finished interface: fix every outstanding visual defect, put every view on one design system, add restrained motion, build the missing states, and make the window behave.

**Architecture:** All work is inside `Sources/KodaUI` (plus three small reaches into `KodaCore`, `KodaScanner` and the `Koda` executable target for scan progress and window chrome). `Sources/KodaUI/Views/Theme.swift` becomes the single source of every colour, type role, space step, elevation, border and motion curve; a lint test in `Tests/KodaTests` fails the build if any view carries a raw value. Every visual change is accepted by a screenshot captured with the repo's own capture toolkit and measured with a pixel probe, not by opinion.

**Tech Stack:** Swift 6.1.2, SwiftPM (no Xcode, no xcodebuild), SwiftUI on macOS 14 deployment target, MacOSX15.5 SDK, swift-testing (`import Testing`), `screencapture` + CoreGraphics + Accessibility for screenshots.

## Global Constraints

- macOS 26.4 arm64, Swift 6.1.2, Swift Package Manager only. `xcodebuild` does not exist. Never suggest it.
- The only SDK is MacOSX15.5.sdk. Deployment target is macOS 14. No macOS 26-only API: no Liquid Glass, no `glassEffect`, no `.scrollEdgeEffect`, no `NavigationSplitView` restyling tricks that need 26.
- Every target keeps `.swiftLanguageMode(.v5)`. Do not add strict concurrency to any target in this plan.
- SwiftData cannot be used (Command Line Tools ship no `libSwiftDataMacros.dylib`). Persistence stays GRDB 7.11.1.
- **XCTest is not installed on this machine.** `/Library/Developer/CommandLineTools` has no `XCTest.framework`, so `import XCTest` fails with `no such module 'XCTest'`. Every test in this plan uses **swift-testing**: `import Testing`, `@Suite`, `@Test`, `#expect(...)`. Verified working: `Testing.framework` and `libTestingMacros.dylib` ship with the Command Line Tools.
- Build the app: `cd /Users/warrenroberts/Developer/Project/gede/koda-music && bash build-app.sh` (produces ad-hoc signed `build/Koda Music.app`).
- Run tests: `cd /Users/warrenroberts/Developer/Project/gede/koda-music && swift test`. Filter one test: `swift test --filter <testFunctionName>`.
- Run the app seeded: `open -n --env KODA_LIBRARY_FOLDER=<folder> "/Users/warrenroberts/Developer/Project/gede/koda-music/build/Koda Music.app"`.
- Git already exists (created by Plan 1). Every task ends with a Conventional Commits commit.
- **This plan runs fourth, after Plans 1, 2 and 3.** Two consequences, and they matter in almost every task:
  1. **Every line number in this plan is stale.** They were taken on 2026-08-14 against the pre-Plan-1 source. Plans 1 and 3 added roughly a dozen files to `Sources/KodaUI/Views/` and edited most of the rest. Anchor on the quoted symbol or code text, never on the number.
  2. **Plans 1 and 3 added view files this plan never anticipated**, and they are all subject to the design token lint from Task 3 onward: `WindowDragArea.swift`, `TrackDrag.swift`, `PlaylistDetailView.swift`, `PlaylistSidebarSection.swift`, `QueuePanelView.swift`, `TrackContextMenu.swift`, `OutputDeviceMenu.swift`, `SettingsView.swift`, `TagEditorSheet.swift`, `SmartPlaylistEditor.swift`, `EqualiserPanel.swift`, `ScrobbleSettingsView.swift`, `LyricsPane.swift`, `FolderBrowserView.swift`. Task 3 says how to handle them.
- Plan 2's Part 3 (its Swift 6 strict-concurrency tasks) is deliberately held back until **after** this plan, so `.swiftLanguageMode(.v5)` and the `mode` constant in `Package.swift` are both still in force while you work. Do not pre-empt it.
- **House style, enforced in every user-facing string:** Australian English ("colour", "organise", "centre"). Sentence case. No em dashes, no en dashes, no exclamation marks in UI copy. Comments explain WHY, not WHAT, and only where the reason is non-obvious.
- Dark only. Canvas is `#0A0A0A` = `Color(red: 0.039, green: 0.039, blue: 0.039)`. One accent: `Color(red: 0.35, green: 0.87, blue: 0.98)`. Restraint over decoration.
- **Screenshots are captured 1:1**: the target display renders 1 point = 1 pixel, verified (a 1280x840 window produces a 1280x840 PNG). So every pixel measurement in this plan is also a layout-point measurement.
- **All acceptance screenshots are taken at exactly 1280x840** unless a task says otherwise, because every measured expectation below was computed at that size.
- Posting synthetic mouse events and reading window geometry needs the Accessibility grant for the terminal running the commands; `screencapture` needs the Screen Recording grant. Both are already granted on this machine (the before-shots were produced with them).

---

## File Structure

### Created

| File | Single responsibility |
|---|---|
| `tools/kodawin.swift` | Reads and sets the Koda window's screen frame, so every screenshot is taken at a known size. |
| `tools/kodapix.swift` | Measures a PNG: edge positions along a scanline, mean colour and deviation in a box. Turns "looks better" into numbers. |
| `tools/kodadrive.swift` | Posts clicks, moves, drags, scrolls and keys at window-relative coordinates, so hover and drag states can be captured. |
| `tools/build-tools.sh` | Compiles the three Swift tools into `.build/tools/`. |
| `tools/shot.sh` | Pins the window size, captures it, writes `docs/design/shots/<phase>/<name>.png`. |
| `tools/make-test-library.sh` | Generates the fixture library, including the pathological long-name album. |
| `tools/reset-library.sh` | Deletes Koda's database, artwork cache and defaults, so first-run state can be captured. |
| `Sources/KodaUI/Views/Motion.swift` | `MotionPreference`: reads and republishes `accessibilityDisplayShouldReduceMotion`. `WindowChrome`: full-screen state. |
| `Sources/KodaUI/Views/Identity.swift` | `KodaIdentity`: deterministic artist initials and hue. The only other file allowed to construct a colour. |
| `Sources/KodaUI/Views/ArtistGridView.swift` | The Artists page as a responsive grid of identity avatars. |
| `Sources/KodaUI/Views/PageTint.swift` | The pinned ambient wash behind the album and artist pages, with no hard edges. |
| `Tests/KodaTests/DesignTokenLintTests.swift` | Fails when a view carries a raw font size, colour, shadow, radius or hex. |
| `Tests/KodaTests/ThemeTests.swift` | Asserts the space scale, type scale, elevation and motion tables have the exact documented values. |
| `Tests/KodaTests/IdentityTests.swift` | Asserts artist initials and hues are deterministic and spread. |
| `docs/design/design-system.md` | The written record of the tokens, for a human. |
| `docs/design/shots/before/*.png`, `docs/design/shots/after/*.png` | Acceptance evidence. |

### Modified

| File | What changes |
|---|---|
| `Package.swift` | Test target gains `KodaUI` so tokens and identity can be tested. |
| `Tests/KodaTests/CoreModelTests.swift` | Migrated from XCTest to swift-testing if it has not been already. |
| `Sources/KodaUI/Views/Theme.swift` | Becomes the whole design system: surfaces, fills, text, accent, structure, space scale, corners, grid, elevation, border, type roles, motion table. |
| `Sources/KodaUI/Views/Chrome.swift` | `IconButton` takes a named glyph font, not a size. Adds `kodaTopFade`. Tokens. |
| `Sources/KodaUI/Views/TopBarView.swift` | Tokens. |
| `Sources/KodaUI/Views/SidebarView.swift` | Tokens, compact mode, full-screen inset. |
| `Sources/KodaUI/Views/TransportBar.swift` | Tokens, visible volume knob, artwork cross-fade hook. |
| `Sources/KodaUI/Views/Scrubber.swift` | Tokens, drag chrome, never animates position. |
| `Sources/KodaUI/Views/TrackListView.swift` | Tokens, 10pt glyph in a fixed slot, missing-file row state. |
| `Sources/KodaUI/Views/ArtistListView.swift` | `ArtistAvatar` becomes an identity avatar; `ArtistDetailView` drops its own ambient block. |
| `Sources/KodaUI/Views/AlbumGridView.swift` | Tokens, `AlbumCard.secondary`, stable caption height. |
| `Sources/KodaUI/Views/AlbumDetailView.swift` | Tokens, drops its clipped ambient block, passes `.year` to the strip. |
| `Sources/KodaUI/Views/NowPlayingView.swift` | Balanced two-column composition, tokens. |
| `Sources/KodaUI/Views/ArtworkImage.swift` | True cross-fade between covers. |
| `Sources/KodaUI/Views/HomeView.swift` | Top fade, artist row reuse. |
| `Sources/KodaUI/Views/SearchResultsView.swift` | Top fade, empty-result action. |
| `Sources/KodaUI/Views/ScanProgressView.swift` | Determinate bar and percentage. |
| `Sources/KodaUI/Views/EmptyLibraryView.swift` | First-run polish and folder drop target. |
| `Sources/KodaUI/Views/RootView.swift` | Route transitions, page tint, compact layout, offline banner, window sizing. |
| `Sources/KodaUI/AppModel.swift` | `unavailableTrackIDs`, `offlineFolders`. |
| `Sources/KodaCore/Contracts.swift` | `ScanProgress.filesTotal`. |
| `Sources/KodaScanner/LibraryScanner.swift` | Reports `filesTotal` from the previous scan's stamp table. |
| `Sources/Koda/KodaApp.swift` | One set of window sizes. |
| `Sources/Koda/KodaLaunchDelegate.swift` | Window background from the token, off-screen frame recovery. |
| `.gitignore` | Ignores `.build/tools/`, `.fixtures/`, `docs/design/shots/tmp/`. |

---

## Task 1: Screenshot and measurement toolkit

**Files:**
- Create: `tools/kodawin.swift`
- Create: `tools/kodapix.swift`
- Create: `tools/kodadrive.swift`
- Create: `tools/build-tools.sh`
- Create: `tools/shot.sh`
- Modify: `.gitignore`
- Test: manual, by capture (this task builds the test harness every later task uses)

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `bash tools/shot.sh <name> [before|after]` writes `docs/design/shots/<phase>/<name>.png` and prints the path. Exit 2 when no Koda window is on screen.
  - `.build/tools/kodawin bounds` prints `X Y W H`; `.build/tools/kodawin set <x> <y> <w> <h>` resizes.
  - `.build/tools/kodapix row <png> <y> [threshold]` prints edge x positions; `col <png> <x> [threshold]`; `rect <png> <x> <y> <w> <h>` prints `mean r g b maxdev d`.
  - `.build/tools/kodadrive move|click|drag|scroll|key|type` in window-relative coordinates.

- [ ] **Step 1: Write the failing test**

  `tools/shot.sh` must refuse to produce a screenshot when the app is not on screen, because a silent 0-byte or stale PNG would let a later task "pass" on evidence of nothing. Create `tools/kodawin.swift`:

  ```swift
  import AppKit
  import ApplicationServices

  // kodawin bounds              -> prints "X Y W H" of the Koda Music window, screen points
  // kodawin set <x> <y> <w> <h> -> moves and resizes it through the Accessibility API
  //
  // Exit 2 when there is no on-screen Koda window, so callers fail loudly rather than
  // capturing whatever happens to be behind.

  func fail(_ message: String) -> Never {
      FileHandle.standardError.write(Data((message + "\n").utf8))
      exit(2)
  }

  func kodaWindowBounds() -> (x: Int, y: Int, w: Int, h: Int)? {
      guard let list = CGWindowListCopyWindowInfo(
          [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
      else { return nil }
      for window in list {
          let owner = window[kCGWindowOwnerName as String] as? String ?? ""
          guard owner.contains("Koda") else { continue }
          guard let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
          let w = bounds["Width"] ?? 0, h = bounds["Height"] ?? 0
          // The status item and any panel are far smaller than the main window.
          guard w > 400, h > 300 else { continue }
          return (Int(bounds["X"] ?? 0), Int(bounds["Y"] ?? 0), Int(w), Int(h))
      }
      return nil
  }

  let args = CommandLine.arguments
  guard args.count >= 2 else { fail("usage: kodawin bounds | kodawin set <x> <y> <w> <h>") }

  switch args[1] {
  case "bounds":
      guard let b = kodaWindowBounds() else { fail("no on-screen Koda window") }
      print("\(b.x) \(b.y) \(b.w) \(b.h)")

  case "set":
      guard args.count >= 6,
            let x = Double(args[2]), let y = Double(args[3]),
            let w = Double(args[4]), let h = Double(args[5])
      else { fail("usage: kodawin set <x> <y> <w> <h>") }
      guard let app = NSWorkspace.shared.runningApplications.first(where: {
          ($0.localizedName ?? "").contains("Koda")
      }) else { fail("Koda is not running") }
      let element = AXUIElementCreateApplication(app.processIdentifier)
      var windowsValue: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windowsValue) == .success,
            let windows = windowsValue as? [AXUIElement], let window = windows.first
      else { fail("no Accessibility window (is the Accessibility grant in place?)") }
      var position = CGPoint(x: x, y: y)
      var size = CGSize(width: w, height: h)
      guard let positionValue = AXValueCreate(.cgPoint, &position),
            let sizeValue = AXValueCreate(.cgSize, &size) else { fail("cannot build AX values") }
      _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
      _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
      // Setting size can be refused by a minimum; report what actually happened.
      guard let after = kodaWindowBounds() else { fail("window vanished after resize") }
      print("\(after.x) \(after.y) \(after.w) \(after.h)")

  default:
      fail("usage: kodawin bounds | kodawin set <x> <y> <w> <h>")
  }
  ```

  Create `tools/build-tools.sh`:

  ```bash
  #!/bin/bash
  # Compile the screenshot tools into .build/tools. Cheap enough to run every time;
  # swiftc skips nothing, so callers should only invoke this when a tool is missing.
  set -euo pipefail
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  OUT="$ROOT/.build/tools"
  mkdir -p "$OUT"
  for tool in kodawin kodapix kodadrive; do
    if [ ! -x "$OUT/$tool" ] || [ "$ROOT/tools/$tool.swift" -nt "$OUT/$tool" ]; then
      swiftc -O -o "$OUT/$tool" "$ROOT/tools/$tool.swift"
    fi
  done
  echo "tools in $OUT"
  ```

  Create `tools/shot.sh`:

  ```bash
  #!/bin/bash
  # Usage: tools/shot.sh <name> [before|after] [width height]
  #
  # Pins the window to a known size before capturing, because every measurement in the
  # design plan was computed at 1280x840 and a screenshot at any other size cannot be
  # compared with it.
  set -euo pipefail
  NAME="${1:?usage: shot.sh <name> [before|after] [width height]}"
  PHASE="${2:-after}"
  W="${3:-1280}"
  H="${4:-840}"

  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  bash "$ROOT/tools/build-tools.sh" >/dev/null
  BIN="$ROOT/.build/tools"

  "$BIN/kodawin" set 340 90 "$W" "$H" >/dev/null || {
    echo "cannot size the Koda window; is the app running?" >&2; exit 2; }
  # Give AppKit a beat to finish the resize and SwiftUI a beat to relayout.
  sleep 0.6

  read -r X Y GOTW GOTH < <("$BIN/kodawin" bounds) || {
    echo "no on-screen Koda window" >&2; exit 2; }
  if [ "$GOTW" != "$W" ] || [ "$GOTH" != "$H" ]; then
    echo "window is ${GOTW}x${GOTH}, wanted ${W}x${H}" >&2; exit 2
  fi

  DIR="$ROOT/docs/design/shots/$PHASE"
  mkdir -p "$DIR"
  OUT="$DIR/$NAME.png"
  rm -f "$OUT"
  screencapture -x -R "$X,$Y,$W,$H" "$OUT"
  [ -s "$OUT" ] || { echo "capture produced nothing" >&2; exit 2; }
  echo "$OUT"
  ```

- [ ] **Step 2: Run test to verify it fails**

  With the app **not** running:
  Run: `pkill -x Koda; sleep 1; bash tools/shot.sh probe before; echo "exit=$?"`
  Expected: FAIL with `cannot size the Koda window; is the app running?` and `exit=2`, and no file at `docs/design/shots/before/probe.png`.

- [ ] **Step 3: Write minimal implementation**

  Create `tools/kodapix.swift`:

  ```swift
  import AppKit

  // kodapix row  <png> <y> [threshold]        edge x positions along a horizontal scanline
  // kodapix col  <png> <x> [threshold]        edge y positions along a vertical scanline
  // kodapix rect <png> <x> <y> <w> <h>        mean colour and the largest deviation from it
  //
  // Screenshots are captured 1:1, so an image coordinate is a layout point. Threshold is
  // the per-channel difference that counts as an edge; 0.03 finds card edges on the near
  // black canvas without firing on gradient artwork.

  func fail(_ message: String) -> Never {
      FileHandle.standardError.write(Data((message + "\n").utf8))
      exit(2)
  }

  let args = CommandLine.arguments
  guard args.count >= 3 else { fail("usage: kodapix row|col|rect <png> ...") }
  guard let image = NSImage(contentsOfFile: args[2]),
        let rep = image.representations.first as? NSBitmapImageRep
  else { fail("cannot read \(args[2])") }

  func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
      guard x >= 0, y >= 0, x < rep.pixelsWide, y < rep.pixelsHigh,
            let c = rep.colorAt(x: x, y: y) else { return (0, 0, 0) }
      return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
  }
  func distance(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
      max(abs(a.0 - b.0), max(abs(a.1 - b.1), abs(a.2 - b.2)))
  }

  switch args[1] {
  case "row", "col":
      guard args.count >= 4, let fixed = Int(args[3]) else { fail("need a coordinate") }
      let threshold = args.count >= 5 ? (Double(args[4]) ?? 0.03) : 0.03
      let isRow = args[1] == "row"
      let length = isRow ? rep.pixelsWide : rep.pixelsHigh
      var previous = isRow ? rgb(0, fixed) : rgb(fixed, 0)
      var edges: [Int] = []
      for i in 1..<length {
          let current = isRow ? rgb(i, fixed) : rgb(fixed, i)
          if distance(current, previous) > threshold { edges.append(i) }
          previous = current
      }
      print(edges.map(String.init).joined(separator: " "))

  case "rect":
      guard args.count >= 7, let x = Int(args[3]), let y = Int(args[4]),
            let w = Int(args[5]), let h = Int(args[6]), w > 0, h > 0
      else { fail("usage: kodapix rect <png> <x> <y> <w> <h>") }
      var sum = (0.0, 0.0, 0.0)
      var count = 0.0
      for j in y..<(y + h) {
          for i in x..<(x + w) {
              let p = rgb(i, j)
              sum = (sum.0 + p.0, sum.1 + p.1, sum.2 + p.2)
              count += 1
          }
      }
      let mean = (sum.0 / count, sum.1 / count, sum.2 / count)
      var deviation = 0.0
      for j in y..<(y + h) {
          for i in x..<(x + w) { deviation = max(deviation, distance(rgb(i, j), mean)) }
      }
      print(String(format: "mean %.3f %.3f %.3f maxdev %.3f", mean.0, mean.1, mean.2, deviation))

  default:
      fail("usage: kodapix row|col|rect <png> ...")
  }
  ```

  Create `tools/kodadrive.swift`:

  ```swift
  import AppKit

  // All coordinates are relative to the Koda window's top-left corner, so a coordinate
  // read off a screenshot can be used directly.
  //
  // kodadrive move <x> <y>
  // kodadrive click <x> <y>
  // kodadrive drag <x1> <y1> <x2> <y2>
  // kodadrive scroll <x> <y> <amount>      negative scrolls the content up
  // kodadrive key <keycode>                53 = escape, 49 = space
  // kodadrive type <text>

  func fail(_ message: String) -> Never {
      FileHandle.standardError.write(Data((message + "\n").utf8))
      exit(2)
  }

  func windowOrigin() -> CGPoint {
      guard let list = CGWindowListCopyWindowInfo(
          [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
      else { fail("cannot read the window list") }
      for window in list {
          let owner = window[kCGWindowOwnerName as String] as? String ?? ""
          guard owner.contains("Koda"),
                let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                (bounds["Width"] ?? 0) > 400, (bounds["Height"] ?? 0) > 300 else { continue }
          return CGPoint(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0)
      }
      fail("no on-screen Koda window")
  }

  func post(_ type: CGEventType, _ point: CGPoint) {
      CGEvent(mouseEventSource: nil, mouseType: type,
              mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
  }

  let args = CommandLine.arguments
  guard args.count >= 2 else { fail("usage: kodadrive move|click|drag|scroll|key|type ...") }
  let origin = windowOrigin()
  func global(_ x: Double, _ y: Double) -> CGPoint {
      CGPoint(x: origin.x + x, y: origin.y + y)
  }

  switch args[1] {
  case "move":
      guard args.count >= 4, let x = Double(args[2]), let y = Double(args[3]) else { fail("need x y") }
      post(.mouseMoved, global(x, y))
      usleep(250_000)

  case "click":
      guard args.count >= 4, let x = Double(args[2]), let y = Double(args[3]) else { fail("need x y") }
      let p = global(x, y)
      post(.mouseMoved, p); usleep(150_000)
      post(.leftMouseDown, p); usleep(60_000)
      post(.leftMouseUp, p); usleep(200_000)

  case "drag":
      guard args.count >= 6, let x1 = Double(args[2]), let y1 = Double(args[3]),
            let x2 = Double(args[4]), let y2 = Double(args[5]) else { fail("need x1 y1 x2 y2") }
      post(.mouseMoved, global(x1, y1)); usleep(150_000)
      post(.leftMouseDown, global(x1, y1)); usleep(150_000)
      for step in 1...20 {
          let t = Double(step) / 20
          post(.leftMouseDragged, global(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t))
          usleep(40_000)
      }
      usleep(200_000)
      post(.leftMouseUp, global(x2, y2))

  case "scroll":
      guard args.count >= 5, let x = Double(args[2]), let y = Double(args[3]),
            let amount = Int32(args[4]) else { fail("need x y amount") }
      let p = global(x, y)
      post(.mouseMoved, p); usleep(120_000)
      let step: Int32 = amount > 0 ? 3 : -3
      for _ in 0..<(abs(amount) / 3) {
          guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                    wheelCount: 1, wheel1: step, wheel2: 0, wheel3: 0) else { break }
          event.location = p
          event.post(tap: .cghidEventTap)
          usleep(12_000)
      }
      usleep(250_000)

  case "key":
      guard args.count >= 3, let code = UInt16(args[2]) else { fail("need a keycode") }
      CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)?
          .post(tap: .cghidEventTap)
      usleep(40_000)
      CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false)?
          .post(tap: .cghidEventTap)
      usleep(150_000)

  case "type":
      guard args.count >= 3 else { fail("need text") }
      for character in args[2] {
          var utf16 = Array(String(character).utf16)
          if let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true) {
              down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
              down.post(tap: .cghidEventTap)
          }
          usleep(45_000)
          if let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
              up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
              up.post(tap: .cghidEventTap)
          }
          usleep(45_000)
      }
      usleep(200_000)

  default:
      fail("usage: kodadrive move|click|drag|scroll|key|type ...")
  }
  ```

  Append to `.gitignore`:

  ```
  .build/tools/
  .fixtures/
  docs/design/shots/tmp/
  ```

  Make the scripts executable: `chmod +x tools/build-tools.sh tools/shot.sh`.

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  cd /Users/warrenroberts/Developer/Project/gede/koda-music
  bash tools/build-tools.sh
  bash build-app.sh
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  ```
  (The fixture folder does not exist yet; Task 2 creates it. For this step any folder of audio will do, or launch with no seed.)
  Then:
  ```bash
  sleep 4
  bash tools/shot.sh probe before
  .build/tools/kodapix rect docs/design/shots/before/probe.png 0 0 40 40
  ```
  Expected: prints `docs/design/shots/before/probe.png`, the PNG is 1280x840 (`sips -g pixelWidth -g pixelHeight` confirms), and `kodapix rect` prints a mean near `0.039 0.039 0.039` (the canvas) or the traffic-light colours if the crop overlaps them.

- [ ] **Step 5: Commit**

  ```bash
  git add tools .gitignore && git commit -m "build: add screenshot capture and pixel measurement toolkit"
  ```

---

## Task 2: Test target sees KodaUI, and tests run at all

**Files:**
- Modify: `Package.swift:51-55`
- Modify: `Tests/KodaTests/CoreModelTests.swift` (only if it still imports XCTest)
- Create: `tools/make-test-library.sh`
- Create: `tools/reset-library.sh`
- Test: `Tests/KodaTests/CoreModelTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces: `swift test` runs green; `@testable import KodaUI` is available to every later test; `bash tools/make-test-library.sh .fixtures/TestMusic` produces the fixture library.

- [ ] **Step 1: Write the failing test**

  First establish the ground truth. Run `swift test` and read the output.

  - If it fails with `error: no such module 'XCTest'`, this environment has no XCTest and the existing suite must be migrated. Replace the whole of `Tests/KodaTests/CoreModelTests.swift` with the swift-testing version below.
  - If it already passes, the migration happened in an earlier plan: skip the replacement and go straight to the `Package.swift` edit.

  ```swift
  import Foundation
  import Testing
  @testable import KodaCore

  // XCTest does not exist on this machine: the Command Line Tools ship no
  // XCTest.framework. swift-testing does ship, so every test here uses it.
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

          // bitDepth is nil for MP3 and ALAC: the badge must degrade, not print "0".
          let lossy = Track(id: 2, url: URL(fileURLWithPath: "/a.mp3"), title: "t", artist: "a",
                            albumArtist: "a", album: "al", duration: 100,
                            sampleRate: 44100, bitDepth: nil, codec: .mp3)
          #expect(lossy.formatBadge == "MP3 44.1")
      }
  }
  ```

  Then add a test that cannot compile until `KodaUI` is a test dependency. Create `Tests/KodaTests/ThemeTests.swift`:

  ```swift
  import SwiftUI
  import Testing
  @testable import KodaUI

  @Suite("Theme")
  struct ThemeTests {
      @Test func themeIsReachableFromTests() {
          #expect(Theme.gutter == 20)
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter themeIsReachableFromTests`
  Expected: FAIL with `error: no such module 'KodaUI'`.

- [ ] **Step 3: Write minimal implementation**

  In `Package.swift`, make sure `"KodaUI"` is in the `KodaTests` target's dependencies. Plan 1's Task 2 already added it, and Plans 2 and 3 added `"KodaTestSupport"`, `"KodaScanner"` and `"KodaScrobble"` beside it, so **append if missing and otherwise leave the array alone** — retyping it drops the other plans' dependencies and breaks their tests. If Plan 1 was skipped, the minimum this plan needs is:

  ```swift
          .testTarget(
              name: "KodaTests",
              dependencies: ["KodaCore", "KodaMetadata", "KodaLibrary", "KodaAudio", "KodaUI"],
              swiftSettings: mode
          ),
  ```

  Run `swift build 2>&1 | grep -c "warning:"` afterwards and expect `0`; if it is not, Plan 1's `exclude: ["Fixtures/gapless"]` on that target has been lost and must be put back.

  Create `tools/make-test-library.sh` (needs `ffmpeg`, present at `/opt/homebrew/bin/ffmpeg`):

  ```bash
  #!/bin/bash
  # Generate the fixture library used by every screenshot in the design plan.
  # Usage: tools/make-test-library.sh <outdir> [--edge-cases]
  #
  # --edge-cases adds one album whose title, artist and track names are far longer than
  # any layout allows, so truncation can be photographed rather than imagined.
  set -euo pipefail
  OUT="${1:?usage: make-test-library.sh <outdir> [--edge-cases]}"
  EDGE="${2:-}"
  rm -rf "$OUT"; mkdir -p "$OUT"

  # album|artist|year|genre|format|colour0|colour1|track;track;track
  ALBUMS=(
  "Ceremony|Hollow Coast|2019|Ambient|flac|0xE8623A|0x3B1D5E|Slow Ascent;Hollow Year;Ceremony;Low Tide"
  "Tidewater|Marion Vale|2021|Folk|mp3|0x1F6F6A|0x0D2B3E|Tidewater;Salt and Pine;Harbour Light"
  "Paper Sun|The Ellery|2018|Indie|flac|0xD9C9A8|0x6B4A2F|Paper Sun;Reservoir;Long Way Down;Aster"
  "Nightform|Aviare|2023|Electronic|m4a|0x5B5F97|0x101020|Nightform;Pale Signal;Undertow"
  "Red Harbour|Sons of Ash|2016|Rock|mp3|0xB8352F|0x2A0A0A|Red Harbour;Ironwood;Dry Season;Ash Wednesday"
  "Verdant|K. Lindqvist|2022|Classical|flac|0x2E7D5B|0x0B1F18|Verdant;First Thaw;Meadowlark"
  "Gold Line|Marion Vale|2024|Folk|mp3|0xC9A227|0x3A2A05|Gold Line;Carriageway;Nine Bells;Terminus"
  "Violet Hours|Nova Sim|2020|Ambient|flac|0x7A3F8C|0x160B22|Violet Hours;Dusk Cycle;Nocturne"
  )

  if [ "$EDGE" = "--edge-cases" ]; then
    LONG_ALBUM="Recordings for the Slow Return of Light to the Northern Harbour Towns, Volume Two"
    LONG_ARTIST="The Somerville Municipal Chamber Orchestra and Occasional Choir"
    LONG_TRACK="An Extremely Long Track Title That No Sensible Column Width Will Ever Accommodate In Full"
    ALBUMS+=("$LONG_ALBUM|$LONG_ARTIST|2025|Classical|flac|0x24506E|0x0A1420|$LONG_TRACK;Short One;$LONG_TRACK Reprise")
  fi

  n=0
  for row in "${ALBUMS[@]}"; do
    IFS='|' read -r album artist year genre fmt c0 c1 tracks <<< "$row"
    dir="$OUT/${artist//\//-}/${album//\//-}"
    mkdir -p "$dir"
    cover="$dir/cover.png"
    ffmpeg -y -loglevel error -f lavfi \
      -i "gradients=s=600x600:c0=$c0:c1=$c1:x0=0:y0=0:x1=600:y1=600:d=1" \
      -frames:v 1 "$cover"

    IFS=';' read -ra TITLES <<< "$tracks"
    total=${#TITLES[@]}
    i=0
    for title in "${TITLES[@]}"; do
      i=$((i+1)); n=$((n+1))
      dur=$(( 140 + (n * 37) % 130 ))
      freq=$(( 180 + (n * 53) % 400 ))
      rate=44100; [ "$fmt" = "flac" ] && [ $((n % 4)) -eq 0 ] && rate=96000
      safe="${title//\//-}"
      f="$dir/$(printf '%02d' $i) $safe.$fmt"
      common=(-metadata title="$title" -metadata artist="$artist" -metadata album="$album"
              -metadata album_artist="$artist" -metadata date="$year" -metadata genre="$genre"
              -metadata track="$i/$total")
      case "$fmt" in
        flac)
          ffmpeg -y -loglevel error -f lavfi \
            -i "sine=frequency=$freq:sample_rate=$rate:duration=$dur" -i "$cover" \
            -map 0:a -map 1:v -c:a flac -c:v mjpeg -disposition:v attached_pic \
            -metadata REPLAYGAIN_TRACK_GAIN="-$(( 3 + n % 6 )).${n}0 dB" \
            -metadata REPLAYGAIN_TRACK_PEAK="0.9$(( n % 90 ))" "${common[@]}" "$f" ;;
        mp3)
          ffmpeg -y -loglevel error -f lavfi \
            -i "sine=frequency=$freq:sample_rate=44100:duration=$dur" -i "$cover" \
            -map 0:a -map 1:v -c:a libmp3lame -b:a 320k -c:v mjpeg -disposition:v attached_pic \
            -id3v2_version 3 "${common[@]}" "$f" ;;
        m4a)
          ffmpeg -y -loglevel error -f lavfi \
            -i "sine=frequency=$freq:sample_rate=44100:duration=$dur" -i "$cover" \
            -map 0:a -map 1:v -c:a alac -c:v mjpeg -disposition:v attached_pic \
            "${common[@]}" "$f" ;;
      esac
    done
    rm -f "$cover"
  done
  echo "albums: ${#ALBUMS[@]}  tracks: $n"
  ```

  Create `tools/reset-library.sh`:

  ```bash
  #!/bin/bash
  # Wipe everything Koda remembers, so the first-run state can be captured.
  # The app must not be running: it autosaves every 8 seconds and would write it back.
  set -euo pipefail
  pkill -x Koda 2>/dev/null || true
  sleep 1
  rm -rf "$HOME/Library/Application Support/co.sistercreatives.koda"
  rm -rf "$HOME/Library/Application Support/Koda Music"
  defaults delete co.sistercreatives.koda 2>/dev/null || true
  echo "library, artwork cache and preferences removed"
  ```

  `chmod +x tools/make-test-library.sh tools/reset-library.sh`, then build the fixture:
  `bash tools/make-test-library.sh .fixtures/TestMusic --edge-cases`

- [ ] **Step 4: Run test to verify it passes**

  Run: `swift test`
  Expected: PASS. Output ends with `Test run with N tests passed`, N at least 6.
  Also expected: `ls .fixtures/TestMusic` lists 8 artist folders plus `The Somerville Municipal Chamber Orchestra and Occasional Choir`.

- [ ] **Step 5: Commit**

  ```bash
  git add Package.swift Tests tools && git commit -m "test: run KodaUI under swift-testing and add fixture library generator"
  ```

---

## Task 3: Design token lint

**Files:**
- Create: `Tests/KodaTests/DesignTokenLintTests.swift`
- Test: `Tests/KodaTests/DesignTokenLintTests.swift`

**Interfaces:**
- Consumes: nothing (reads source files from disk with `#filePath`).
- Produces: `DesignTokenLint.pending: Set<String>` — the list of files still allowed to carry raw values. Every later task removes its own file from this set. The final task asserts the set is empty.

- [ ] **Step 1: Write the failing test**

  Create `Tests/KodaTests/DesignTokenLintTests.swift`. Note the empty `pending` set: the first run is meant to fail and name every offender.

  ```swift
  import Foundation
  import Testing

  /// A design system is only real if nothing bypasses it. This walks the view sources and
  /// fails on any raw value that belongs in Theme.swift.
  ///
  /// `pending` is the shrinking list of files not yet migrated. It must reach empty.
  enum DesignTokenLint {

      /// Files that define the design system, and are therefore allowed to hold raw values.
      static let sources: Set<String> = ["Theme.swift", "Identity.swift"]

      /// Not yet migrated. Remove one entry per migration task.
      static let pending: Set<String> = []

      struct Rule {
          let name: String
          let pattern: String
      }

      static let rules: [Rule] = [
          Rule(name: "raw font size", pattern: #"\.system\(size:"#),
          Rule(name: "raw rgb colour", pattern: #"Color\(red:"#),
          Rule(name: "raw grey colour", pattern: #"Color\(white:"#),
          Rule(name: "raw NSColor", pattern: #"NSColor\(srgbRed:"#),
          Rule(name: "raw white or black opacity", pattern: #"\.(white|black)\.opacity\("#),
          Rule(name: "raw shadow", pattern: #"\.shadow\(color:"#),
          Rule(name: "raw corner radius", pattern: #"cornerRadius: [0-9]"#),
          Rule(name: "hex literal", pattern: #"0x[0-9A-Fa-f]{6}"#),
      ]

      /// Repository root, derived from this file's own path: Tests/KodaTests/<file>.
      static var root: URL {
          URL(fileURLWithPath: #filePath)
              .deletingLastPathComponent()
              .deletingLastPathComponent()
              .deletingLastPathComponent()
      }

      static var lintedFiles: [URL] {
          let directories = ["Sources/KodaUI/Views", "Sources/Koda"]
          var found: [URL] = []
          for directory in directories {
              let url = root.appendingPathComponent(directory)
              let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
              for name in names.sorted() where name.hasSuffix(".swift") {
                  guard !sources.contains(name), !pending.contains(name) else { continue }
                  found.append(url.appendingPathComponent(name))
              }
          }
          return found
      }

      /// "<file>:<line> <rule>" for every violation in the files currently under the lint.
      static func violations() -> [String] {
          var found: [String] = []
          for file in lintedFiles {
              guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
              let lines = text.components(separatedBy: .newlines)
              for (index, line) in lines.enumerated() {
                  // A comment explaining a value is not a use of it.
                  let code = line.trimmingCharacters(in: .whitespaces)
                  if code.hasPrefix("//") { continue }
                  for rule in rules {
                      guard line.range(of: rule.pattern, options: .regularExpression) != nil else { continue }
                      found.append("\(file.lastPathComponent):\(index + 1) \(rule.name)")
                  }
              }
          }
          return found
      }
  }

  @Suite("Design token lint")
  struct DesignTokenLintTests {

      @Test func viewsCarryNoRawValues() {
          let violations = DesignTokenLint.violations()
          #expect(violations.isEmpty, "raw values outside the design system:\n" + violations.joined(separator: "\n"))
      }

      @Test func lintCanSeeTheSources() {
          // A lint that silently reads nothing always passes. Prove it found the views.
          #expect(DesignTokenLint.lintedFiles.count >= 8)
      }

      @Test func pendingListShrinksToNothing() {
          // Flips to a hard failure in the final task of the design plan.
          #expect(DesignTokenLint.pending.count <= 14)
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter viewsCarryNoRawValues`
  Expected: FAIL, listing violations in every unmigrated file, beginning with `AlbumDetailView.swift`, and including `Chrome.swift`, `NowPlayingView.swift`, `TransportBar.swift` and `KodaLaunchDelegate.swift`.

  **Read the failure output; do not assume it.** The fourteen-file list in Step 3 was measured before Plans 1 and 3 ran, and those plans added around a dozen more files to `Sources/KodaUI/Views/`. They were written to use `Theme` tokens throughout, so most should be clean, but any that are not will appear in this failure too.

- [ ] **Step 3: Write minimal implementation**

  Fill `pending` with **exactly the set of file names the Step 2 run printed** — one entry per distinct offending file, and nothing that did not offend. That measured list is the baseline the rest of this plan burns down. As of the pre-Plan-1 measurement it was these fourteen; add to it any file from Plans 1 and 3 that Step 2 named, and drop any of these fourteen that Step 2 did not:

  ```swift
      static let pending: Set<String> = [
          "AlbumDetailView.swift",
          "AlbumGridView.swift",
          "ArtistListView.swift",
          "ArtworkImage.swift",
          "Chrome.swift",
          "EmptyLibraryView.swift",
          "NowPlayingView.swift",
          "ScanProgressView.swift",
          "Scrubber.swift",
          "SidebarView.swift",
          "TopBarView.swift",
          "TrackListView.swift",
          "TransportBar.swift",
          "KodaLaunchDelegate.swift",
      ]
  ```

  If Step 2 named a file from Plans 1 or 3 (say `SettingsView.swift`), you have two choices and both are acceptable: fix its handful of raw values now and leave it out of `pending`, or add it to `pending` and fix it in Task 20, which is where `pending` is asserted empty. Prefer fixing it now — these files are small and the violation is usually one colour.

  Then relax the third test to match the real baseline, because `<= 14` was written against the pre-Plan-1 count:

  ```swift
      @Test func pendingListShrinksToNothing() {
          // Flips to a hard failure in Task 20. The bound is the measured baseline, so
          // that adding a file to the allowlist mid-plan is a visible decision.
          #expect(DesignTokenLint.pending.count <= 18)
      }
  ```

- [ ] **Step 4: Run test to verify it passes**

  Run: `swift test --filter "Design token lint"`
  Expected: PASS, 3 tests. `lintCanSeeTheSources` proves the walker still reads at least 8 files — after Plans 1 and 3 the non-pending set is much larger than 8, and includes `DarkAppearance.swift`, `HomeView.swift`, `Navigator.swift`, `RootView.swift`, `SearchResultsView.swift`, `KodaApp.swift`, `MenuState.swift`, `PlaybackKeyMonitor.swift` and `WindowConfigurator.swift` as well as the new view files from Plans 1 and 3.

- [ ] **Step 5: Commit**

  ```bash
  git add Tests/KodaTests/DesignTokenLintTests.swift && git commit -m "test: lint views for raw design values with a shrinking allowlist"
  ```

---

## Task 4: The design system

**Files:**
- Modify: `Sources/KodaUI/Views/Theme.swift` (whole file replaced; it is no longer 155 lines — Plan 1's Task 6 added tokens to it)
- Create: `Sources/KodaUI/Views/Motion.swift`

**Before you replace the file, diff it.** This task replaces `Theme.swift` wholesale, and Plan 1 added tokens to it after this plan was written. Run `grep -n "public static let" Sources/KodaUI/Views/Theme.swift` and check every name against the Produces list below; anything present in the file and absent from the list must be carried across into the replacement or the build breaks at its call sites. The known case is Plan 1's `queueRowHeight` (56) and `queueArtSide` (44), which are already folded into the Rows section of the replacement below.
- Modify: `Tests/KodaTests/ThemeTests.swift`
- Test: `Tests/KodaTests/ThemeTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces, all `public`:
  - Surfaces: `Theme.canvas`, `.sidebar`, `.elevated`, `.elevatedHigh`, `.hairline`, `.rowHover`, `.rowSelected`, `.control`, `.controlHover`, `.scrim`
  - Fills: `Theme.selectionWash`, `.chip`, `.chipHover`, `.primaryFill`, `.primaryFillHover`, `.primaryFillDisabled`, `.panelFill`, `.groove`, `.grooveFill`, `.grooveFillIdle`, `.knobFill`, `.borderSoft`, `.coverScrim`
  - Text: `Theme.textPrimary`, `.textSecondary`, `.textTertiary`, `.textOnPrimaryFill`
  - Accent: `Theme.accent`, `.accentSoft`, `.warning`
  - Structure: `Theme.sidebarWidth`, `.compactSidebarWidth`, `.compactThreshold`, `.transportHeight`, `.topBarHeight`, `.trafficLightInset`, `.fullScreenInset`, `.queueWidth`, `.minWindow`, `.defaultWindow`, `.cardCaptionHeight`, `.pageTintHeight`, `.edgeFade`
  - Space: `Theme.gapHair`(2) `.gapSmall`(4) `.gapTight`(6) `.gap`(10) `.gapMedium`(14) `.gapWide`(18) `.gapLarge`(24) `.sectionGap`(34) `.gutter`(20)
  - Rows: `Theme.rowHeight`, `.sidebarRowHeight`, `.compactSidebarRowHeight`, `.headerHeight`, `.trackNumberWidth`, `.glyphSlotWidth`, `.artistRowHeight`, `.queueRowHeight`(56), `.queueArtSide`(44) — the last two carried over from Plan 1's Task 6
  - Corners: `Theme.cornerTiny`(3) `.cornerSmall`(4) `.cornerMedium`(6) `.cornerLarge`(10)
  - Grid: unchanged functions `Theme.gridUsableWidth(for:)`, `.gridColumnCount(for:)`, `.gridCellSide(for:columns:)`, plus `.gridCellSideCompact`
  - `Theme.Shadow`, `Theme.Elevation.knob/.card/.raised/.hero/.stage`, `View.kodaShadow(_:)`
  - `Theme.Border.hairlineWidth`(0.5), `.strongWidth`(1)
  - `Theme.Motion.Role`, `Theme.Motion.animation(for:reduced:) -> Animation?`, `Theme.Motion.animation(for:) -> Animation?`, `Theme.Motion.slide(_:reduced:) -> AnyTransition`
  - Type: `Font.kodaLabel/.kodaCaption/.kodaSmall/.kodaBody/.kodaMedium/.kodaTitle/.kodaSubhead/.kodaHeading/.kodaHero/.kodaDisplay/.kodaWordmark/.kodaNumeric/.kodaNumericSmall`, icons `.kodaIconMicro/.kodaIconSmall/.kodaIconMedium/.kodaIconBold/.kodaIcon/.kodaIconLarge/.kodaIconTransport/.kodaIconEmpty/.kodaIconSplash`, factories `Font.kodaMonogram(side:)`, `Font.kodaPlaceholder(side:)`, `Font.kodaPlayGlyph(diameter:)`
  - `MotionPreference.shared.reduced`, `WindowChrome.shared.isFullScreen`
  - Kept for now, deleted in Task 15: `Theme.hoverFade`, `Theme.panelMove`

- [ ] **Step 1: Write the failing test**

  Replace `Tests/KodaTests/ThemeTests.swift` with:

  ```swift
  import SwiftUI
  import Testing
  @testable import KodaUI

  @Suite("Theme")
  struct ThemeTests {

      @Test func spaceScaleIsAStrictlyIncreasingLadder() {
          let scale: [CGFloat] = [Theme.gapHair, Theme.gapSmall, Theme.gapTight, Theme.gap,
                                  Theme.gapMedium, Theme.gapWide, Theme.gapLarge, Theme.sectionGap]
          #expect(scale == [2, 4, 6, 10, 14, 18, 24, 34])
          #expect(zip(scale, scale.dropFirst()).allSatisfy { $0 < $1 })
          #expect(Theme.gutter == 20)
      }

      @Test func typeScaleHasOneRolePerSize() {
          #expect(Font.kodaLabel == .system(size: 10, weight: .semibold))
          #expect(Font.kodaCaption == .system(size: 10, weight: .regular))
          #expect(Font.kodaSmall == .system(size: 11, weight: .regular))
          #expect(Font.kodaBody == .system(size: 12, weight: .regular))
          #expect(Font.kodaMedium == .system(size: 12, weight: .medium))
          #expect(Font.kodaTitle == .system(size: 13, weight: .semibold))
          #expect(Font.kodaSubhead == .system(size: 15, weight: .semibold))
          #expect(Font.kodaHeading == .system(size: 20, weight: .bold))
          #expect(Font.kodaHero == .system(size: 24, weight: .bold))
          #expect(Font.kodaDisplay == .system(size: 28, weight: .bold))
      }

      @Test func iconScaleCoversEveryGlyphInTheApp() {
          #expect(Font.kodaIconMicro == .system(size: 9, weight: .semibold))
          #expect(Font.kodaIconSmall == .system(size: 10, weight: .semibold))
          #expect(Font.kodaIconMedium == .system(size: 11, weight: .medium))
          #expect(Font.kodaIconBold == .system(size: 11, weight: .bold))
          #expect(Font.kodaIcon == .system(size: 12, weight: .medium))
          #expect(Font.kodaIconLarge == .system(size: 13, weight: .semibold))
          #expect(Font.kodaIconTransport == .system(size: 12, weight: .bold))
          #expect(Font.kodaIconEmpty == .system(size: 26, weight: .light))
          #expect(Font.kodaIconSplash == .system(size: 40, weight: .ultraLight))
          // The 8pt smudge beside the track number is gone: the smallest glyph is 9pt.
          #expect(Font.kodaMonogram(side: 100) == .system(size: 36, weight: .semibold))
          #expect(Font.kodaPlaceholder(side: 30) == .system(size: 11, weight: .light))
          #expect(Font.kodaPlaceholder(side: 200) == .system(size: 48, weight: .light))
          #expect(Font.kodaPlayGlyph(diameter: 50) == .system(size: 18, weight: .bold))
      }

      @Test func elevationTableIsExact() {
          #expect(Theme.Elevation.knob.radius == 2 && Theme.Elevation.knob.y == 1)
          #expect(Theme.Elevation.card.radius == 8 && Theme.Elevation.card.y == 3)
          #expect(Theme.Elevation.raised.radius == 14 && Theme.Elevation.raised.y == 6)
          #expect(Theme.Elevation.hero.radius == 22 && Theme.Elevation.hero.y == 10)
          #expect(Theme.Elevation.stage.radius == 44 && Theme.Elevation.stage.y == 20)
          #expect(Theme.Border.hairlineWidth == 0.5)
          #expect(Theme.Border.strongWidth == 1)
      }

      @Test func motionTableIsExact() {
          #expect(Theme.Motion.animation(for: .hover, reduced: false) == .easeOut(duration: 0.12))
          #expect(Theme.Motion.animation(for: .press, reduced: false) == .easeOut(duration: 0.10))
          #expect(Theme.Motion.animation(for: .artwork, reduced: false) == .easeInOut(duration: 0.28))
          #expect(Theme.Motion.animation(for: .page, reduced: false) == .easeOut(duration: 0.14))
          #expect(Theme.Motion.animation(for: .sheetIn, reduced: false)
                  == .spring(response: 0.42, dampingFraction: 0.90))
          #expect(Theme.Motion.animation(for: .sheetOut, reduced: false)
                  == .spring(response: 0.28, dampingFraction: 1.00))
          #expect(Theme.Motion.animation(for: .drawer, reduced: false)
                  == .spring(response: 0.34, dampingFraction: 0.88))
          #expect(Theme.Motion.animation(for: .ambient, reduced: false) == .easeInOut(duration: 0.50))
      }

      @Test func reduceMotionRemovesMovementButKeepsFades() {
          // Movement and scale become nothing at all.
          #expect(Theme.Motion.animation(for: .hover, reduced: true) == nil)
          #expect(Theme.Motion.animation(for: .press, reduced: true) == nil)
          #expect(Theme.Motion.animation(for: .scrubChrome, reduced: true) == nil)
          // Springs become short fades: a sheet still needs to read as arriving.
          #expect(Theme.Motion.animation(for: .sheetIn, reduced: true) == .easeOut(duration: 0.16))
          #expect(Theme.Motion.animation(for: .sheetOut, reduced: true) == .easeOut(duration: 0.12))
          #expect(Theme.Motion.animation(for: .drawer, reduced: true) == .easeOut(duration: 0.14))
          // A cross-fade is not movement, so it survives untouched.
          #expect(Theme.Motion.animation(for: .artwork, reduced: true) == .easeInOut(duration: 0.28))
          #expect(Theme.Motion.animation(for: .ambient, reduced: true) == .easeInOut(duration: 0.50))
      }

      @Test func theQueueRowTokensSurviveTheRewrite() {
          // Plan 1's Task 6 put these here so the Up Next card and the transport's queue
          // drawer could not drift apart again. A wholesale Theme rewrite is exactly how
          // they would get lost, so assert them.
          #expect(Theme.queueRowHeight == 56)
          #expect(Theme.queueArtSide == 44)
      }

      @Test func windowSizesAreOneNumber() {
          #expect(Theme.minWindow == CGSize(width: 900, height: 620))
          #expect(Theme.defaultWindow == CGSize(width: 1280, height: 840))
          #expect(Theme.compactThreshold == 1040)
          #expect(Theme.compactSidebarWidth == 56)
      }

      @Test func gridStaysBetweenFourAndSixColumns() {
          #expect(Theme.gridColumnCount(for: 900) == 4)
          #expect(Theme.gridColumnCount(for: 1120) == 5)
          #expect(Theme.gridColumnCount(for: 1600) == 6)
          #expect(Theme.gridCellSide(for: 1120, columns: 5) == 198)
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter Theme`
  Expected: FAIL to compile with `type 'Font' has no member 'kodaCaption'`, `type 'Theme' has no member 'gapHair'`, `type 'Theme' has no member 'Elevation'`, `type 'Theme' has no member 'Motion'`.

- [ ] **Step 3: Write minimal implementation**

  Replace `Sources/KodaUI/Views/Theme.swift` in full:

  ```swift
  import SwiftUI

  /// Every colour, metric, type role, elevation and motion curve in the app. Views
  /// reference these and never literal values, so the whole look can be retuned from one
  /// file. `Tests/KodaTests/DesignTokenLintTests.swift` fails the build if a view slips.
  ///
  /// The palette is dark-only and deliberately narrow: a near-black canvas, three levels
  /// of white text, one accent. Contrast does the work that borders usually do.
  public enum Theme {

      // MARK: - Surfaces

      /// #0A0A0A. The window ground, used by the content area, sidebar and transport bar.
      public static let canvas = Color(red: 0.039, green: 0.039, blue: 0.039)
      public static let sidebar = Color(red: 0.039, green: 0.039, blue: 0.039)
      /// #161617. Artwork wells, chips, anything that must read as "on top of" the canvas.
      public static let elevated = Color(red: 0.086, green: 0.086, blue: 0.090)
      /// One step brighter again, for panels floating over content.
      public static let elevatedHigh = Color(red: 0.114, green: 0.114, blue: 0.122)

      public static let hairline = Color.white.opacity(0.07)
      public static let rowHover = Color.white.opacity(0.045)
      public static let rowSelected = Color.white.opacity(0.10)
      public static let control = Color.white.opacity(0.07)
      public static let controlHover = Color.white.opacity(0.12)
      public static let scrim = Color.black.opacity(0.38)

      // MARK: - Fills

      /// Wash behind the selected sidebar row, beside its accent marker.
      public static let selectionWash = Color.white.opacity(0.06)
      public static let chip = Color.white.opacity(0.11)
      public static let chipHover = Color.white.opacity(0.18)
      /// The white primary: Play buttons, the transport play circle.
      public static let primaryFill = Color.white
      public static let primaryFillHover = Color.white.opacity(0.88)
      public static let primaryFillDisabled = Color.white.opacity(0.35)
      /// Floating panel over artwork, e.g. the now-playing queue card.
      public static let panelFill = Color.black.opacity(0.28)
      public static let borderSoft = Color.white.opacity(0.16)

      /// Slider and scrubber parts.
      public static let groove = Color.white.opacity(0.16)
      public static let grooveFill = Color.white.opacity(0.85)
      public static let grooveFillIdle = Color.white.opacity(0.35)
      public static let knobFill = Color.white

      /// Darkens the foot of a cover so a white play glyph stays legible on pale art.
      public static let coverScrim = LinearGradient(
          colors: [Color.clear, Color.black.opacity(0.55)],
          startPoint: .center, endPoint: .bottom
      )

      // MARK: - Text

      public static let textPrimary = Color(white: 0.96)
      public static let textSecondary = Color(white: 0.60)
      public static let textTertiary = Color(white: 0.42)
      /// Label colour on top of `primaryFill`.
      public static let textOnPrimaryFill = Color.black

      // MARK: - Accent

      /// The single accent. Active nav marker, scrubber under the pointer, active
      /// transport toggles, the now-playing track.
      public static let accent = Color(red: 0.35, green: 0.87, blue: 0.98)
      public static let accentSoft = Color(red: 0.35, green: 0.87, blue: 0.98).opacity(0.16)
      public static let warning = Color(red: 0.98, green: 0.55, blue: 0.42)

      // MARK: - Structure

      public static let sidebarWidth: CGFloat = 160
      public static let compactSidebarWidth: CGFloat = 56
      /// Below this window width the sidebar drops to icons only.
      public static let compactThreshold: CGFloat = 1040
      public static let transportHeight: CGFloat = 62
      public static let topBarHeight: CGFloat = 52
      /// Vertical clearance so sidebar content clears the traffic lights of a
      /// hidden-title-bar window.
      public static let trafficLightInset: CGFloat = 78
      /// In full screen there are no traffic lights to clear.
      public static let fullScreenInset: CGFloat = 20
      public static let queueWidth: CGFloat = 300
      public static let minWindow = CGSize(width: 900, height: 620)
      public static let defaultWindow = CGSize(width: 1280, height: 840)
      /// Fixed height of the two caption lines under an album or artist card, so a card
      /// with a one-line caption still lines up with its neighbours.
      public static let cardCaptionHeight: CGFloat = 34
      /// How far the pinned ambient wash reaches down an album or artist page.
      public static let pageTintHeight: CGFloat = 380
      /// The soft edge at the top of a scrolling region.
      public static let edgeFade: CGFloat = 18

      // MARK: - Space
      //
      // One ladder, eight steps. Anything not on it is a mistake or a structural metric.

      public static let gapHair: CGFloat = 2
      public static let gapSmall: CGFloat = 4
      public static let gapTight: CGFloat = 6
      public static let gap: CGFloat = 10
      public static let gapMedium: CGFloat = 14
      public static let gapWide: CGFloat = 18
      public static let gapLarge: CGFloat = 24
      public static let sectionGap: CGFloat = 34
      /// Horizontal page gutter. Everything in the content area lines up on this.
      public static let gutter: CGFloat = 20

      // MARK: - Rows

      public static let rowHeight: CGFloat = 30
      public static let sidebarRowHeight: CGFloat = 30
      public static let compactSidebarRowHeight: CGFloat = 36
      public static let headerHeight: CGFloat = 28
      public static let artistRowHeight: CGFloat = 46
      /// One size for a queue row wherever it is drawn. Added by Plan 1's Task 6 after the
      /// Up Next card and the transport's queue drawer were found rendering the same
      /// content at 56/44 and 42/30. `QueueRow`'s stored defaults read from these, so
      /// deleting them silently reintroduces the drift.
      public static let queueRowHeight: CGFloat = 56
      public static let queueArtSide: CGFloat = 44
      /// Width of the leading "#" column in every track list. Wide enough to hold a three
      /// digit number and the playing glyph beside it, so the number never has to be
      /// given up to say what is playing.
      public static let trackNumberWidth: CGFloat = 36
      /// Always-present slot for that glyph. Reserved whether or not a glyph is showing,
      /// so the numbers do not shift sideways under the pointer.
      public static let glyphSlotWidth: CGFloat = 12

      // MARK: - Corners

      public static let cornerTiny: CGFloat = 3
      public static let cornerSmall: CGFloat = 4
      public static let cornerMedium: CGFloat = 6
      public static let cornerLarge: CGFloat = 10

      // MARK: - Grid

      /// Target cell pitch. Widths between these bounds give 4 to 6 columns.
      public static let gridCellPitch: CGFloat = 210
      public static let gridMinColumns = 4
      public static let gridMaxColumns = 6
      public static let gridSpacing: CGFloat = 18
      public static let gridRowSpacing: CGFloat = 22
      /// Width always held back for the scroller. Reserved on every grid page whether or
      /// not that page happens to overflow, so a card is the same size on Home, on
      /// Albums, on an artist and in search results.
      public static let scrollerReserve: CGFloat = 16
      /// Cover size for the small horizontal strips, e.g. "more by this artist".
      public static let gridCellSideCompact: CGFloat = 132

      /// The space a grid of cards may use inside a content area of `width`.
      public static func gridUsableWidth(for width: CGFloat) -> CGFloat {
          max(width - gutter * 2 - scrollerReserve, gridCellPitch)
      }

      /// Number of columns for a content area of `width`, clamped to 4...6.
      public static func gridColumnCount(for width: CGFloat) -> Int {
          let raw = Int(gridUsableWidth(for: width) / gridCellPitch)
          return min(gridMaxColumns, max(gridMinColumns, raw))
      }

      /// Side length of a square cell once gutters, the scroller and inter-column spacing
      /// are removed. Whole points, so the same width always gives the same card.
      public static func gridCellSide(for width: CGFloat, columns: Int) -> CGFloat {
          let usable = gridUsableWidth(for: width) - CGFloat(columns - 1) * gridSpacing
          return max(60, (usable / CGFloat(columns)).rounded(.down))
      }

      // MARK: - Elevation

      public struct Shadow: Sendable {
          public let colour: Color
          public let radius: CGFloat
          public let y: CGFloat
      }

      /// Five heights, from a knob resting on a groove to a cover on a stage.
      public enum Elevation {
          public static let knob = Shadow(colour: .black.opacity(0.45), radius: 2, y: 1)
          public static let card = Shadow(colour: .black.opacity(0.45), radius: 8, y: 3)
          public static let raised = Shadow(colour: .black.opacity(0.45), radius: 14, y: 6)
          public static let hero = Shadow(colour: .black.opacity(0.50), radius: 22, y: 10)
          public static let stage = Shadow(colour: .black.opacity(0.55), radius: 44, y: 20)
      }

      // MARK: - Border

      public enum Border {
          public static let hairlineWidth: CGFloat = 0.5
          public static let strongWidth: CGFloat = 1
      }

      // MARK: - Motion
      //
      // Every animation in the app comes from this table. Reduce Motion removes movement
      // and scale entirely and shortens the rest to a plain fade, following the system
      // guidance that a transition may still be shown, it just may not travel.

      public enum Motion {
          public enum Role: Sendable {
              /// Hover tints and reveals.
              case hover
              /// Press scale on a button.
              case press
              /// Knob and groove growing under a drag. Never the playhead position.
              case scrubChrome
              /// Cover cross-fade when the track changes.
              case artwork
              /// Content area swapping from one route to another.
              case page
              /// Now playing arriving.
              case sheetIn
              /// Now playing leaving.
              case sheetOut
              /// Queue drawer.
              case drawer
              /// Scan and error strips.
              case banner
              /// Ambient wash settling on a new colour.
              case ambient
          }

          public static func animation(for role: Role, reduced: Bool) -> Animation? {
              if reduced {
                  switch role {
                  case .hover, .press, .scrubChrome: return nil
                  case .artwork: return .easeInOut(duration: 0.28)
                  case .page: return .easeOut(duration: 0.14)
                  case .sheetIn: return .easeOut(duration: 0.16)
                  case .sheetOut: return .easeOut(duration: 0.12)
                  case .drawer: return .easeOut(duration: 0.14)
                  case .banner: return .easeOut(duration: 0.20)
                  case .ambient: return .easeInOut(duration: 0.50)
                  }
              }
              switch role {
              case .hover: return .easeOut(duration: 0.12)
              case .press: return .easeOut(duration: 0.10)
              case .scrubChrome: return .easeOut(duration: 0.12)
              case .artwork: return .easeInOut(duration: 0.28)
              case .page: return .easeOut(duration: 0.14)
              case .sheetIn: return .spring(response: 0.42, dampingFraction: 0.90)
              case .sheetOut: return .spring(response: 0.28, dampingFraction: 1.00)
              case .drawer: return .spring(response: 0.34, dampingFraction: 0.88)
              case .banner: return .easeOut(duration: 0.20)
              case .ambient: return .easeInOut(duration: 0.50)
              }
          }

          /// Reads the live accessibility setting. Views call this one.
          @MainActor public static func animation(for role: Role) -> Animation? {
              animation(for: role, reduced: MotionPreference.shared.reduced)
          }

          /// A panel arriving from `edge`, or a plain fade when movement is unwanted.
          public static func slide(_ edge: Edge, reduced: Bool) -> AnyTransition {
              reduced ? .opacity : .move(edge: edge).combined(with: .opacity)
          }

          @MainActor public static func slide(_ edge: Edge) -> AnyTransition {
              slide(edge, reduced: MotionPreference.shared.reduced)
          }
      }

      // MARK: - Deprecated
      //
      // Kept only until every view has moved to Theme.Motion. Task 15 deletes them.

      public static let hoverFade = Animation.easeOut(duration: 0.12)
      public static let panelMove = Animation.spring(response: 0.34, dampingFraction: 0.86)
  }

  // MARK: - View sugar

  public extension View {
      /// The only way a shadow enters the app.
      func kodaShadow(_ shadow: Theme.Shadow) -> some View {
          self.shadow(color: shadow.colour, radius: shadow.radius, y: shadow.y)
      }
  }

  // MARK: - Type scale

  public extension Font {
      /// All-caps section labels: PLAYLISTS, TITLE, ARTIST, UP NEXT.
      static let kodaLabel: Font = .system(size: 10, weight: .semibold)
      /// Quiet counts under a card.
      static let kodaCaption: Font = .system(size: 10, weight: .regular)
      static let kodaSmall: Font = .system(size: 11, weight: .regular)
      static let kodaBody: Font = .system(size: 12, weight: .regular)
      static let kodaMedium: Font = .system(size: 12, weight: .medium)
      static let kodaTitle: Font = .system(size: 13, weight: .semibold)
      static let kodaSubhead: Font = .system(size: 15, weight: .semibold)
      static let kodaHeading: Font = .system(size: 20, weight: .bold)
      /// Now playing track title, the largest thing that is not a page name.
      static let kodaHero: Font = .system(size: 24, weight: .bold)
      static let kodaDisplay: Font = .system(size: 28, weight: .bold)
      static let kodaWordmark: Font = .system(size: 17, weight: .bold)
      /// Digits that must not jitter as they count: times, track numbers.
      static let kodaNumeric: Font = .system(size: 11, weight: .regular).monospacedDigit()
      static let kodaNumericSmall: Font = .system(size: 10, weight: .regular).monospacedDigit()

      // Icons. The smallest is 9pt: below that an SF Symbol renders as a smudge.
      static let kodaIconMicro: Font = .system(size: 9, weight: .semibold)
      static let kodaIconSmall: Font = .system(size: 10, weight: .semibold)
      static let kodaIconMedium: Font = .system(size: 11, weight: .medium)
      static let kodaIconBold: Font = .system(size: 11, weight: .bold)
      static let kodaIcon: Font = .system(size: 12, weight: .medium)
      static let kodaIconLarge: Font = .system(size: 13, weight: .semibold)
      static let kodaIconTransport: Font = .system(size: 12, weight: .bold)
      static let kodaIconEmpty: Font = .system(size: 26, weight: .light)
      static let kodaIconSplash: Font = .system(size: 40, weight: .ultraLight)

      /// Sizes that must scale with the thing they sit inside still live here, so no view
      /// ever calls `.system(size:)` itself.
      static func kodaMonogram(side: CGFloat) -> Font {
          .system(size: (side * 0.36).rounded(), weight: .semibold)
      }

      static func kodaPlaceholder(side: CGFloat) -> Font {
          .system(size: max(11, (side * 0.24).rounded()), weight: .light)
      }

      static func kodaPlayGlyph(diameter: CGFloat) -> Font {
          .system(size: (diameter * 0.36).rounded(), weight: .bold)
      }
  }

  // MARK: - Small shared formatting

  /// "1 album" / "2,400 albums". Australian English, grouped digits.
  func kodaCount(_ n: Int, _ singular: String, _ plural: String) -> String {
      "\(n.formatted()) \(n == 1 ? singular : plural)"
  }

  /// "48 minutes" / "3 hours 12 minutes". Used for album and playlist totals.
  func kodaLongDuration(_ seconds: Double) -> String {
      guard seconds.isFinite, seconds > 0 else { return "" }
      let total = Int(seconds.rounded())
      let hours = total / 3600
      let minutes = (total % 3600) / 60
      if hours > 0 {
          return minutes > 0
              ? "\(hours) \(hours == 1 ? "hour" : "hours") \(minutes) \(minutes == 1 ? "minute" : "minutes")"
              : "\(hours) \(hours == 1 ? "hour" : "hours")"
      }
      return "\(max(minutes, 1)) \(max(minutes, 1) == 1 ? "minute" : "minutes")"
  }

  /// Joins the parts of a subtitle with the dot separator used throughout the app.
  func kodaJoin(_ parts: [String?]) -> String {
      parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
  }
  ```

  Create `Sources/KodaUI/Views/Motion.swift`:

  ```swift
  import AppKit
  import SwiftUI

  /// The live state of System Settings > Accessibility > Display > Reduce motion.
  ///
  /// Held as a singleton and injected at the root as an environment object: reading the
  /// value through `Theme.Motion.animation(for:)` needs no plumbing, and publishing from
  /// the same object still rebuilds the tree when the setting changes mid-session.
  @MainActor
  public final class MotionPreference: ObservableObject {
      public static let shared = MotionPreference()

      @Published public private(set) var reduced: Bool

      private init() {
          reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
          NSWorkspace.shared.notificationCenter.addObserver(
              forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
              object: nil, queue: .main
          ) { [weak self] _ in
              MainActor.assumeIsolated {
                  self?.reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
              }
          }
      }
  }

  /// Whether the window is in full screen, which changes how much room the sidebar must
  /// leave at the top: in full screen there are no traffic lights to clear.
  @MainActor
  public final class WindowChrome: ObservableObject {
      public static let shared = WindowChrome()

      @Published public private(set) var isFullScreen = false

      private init() {
          let centre = NotificationCenter.default
          centre.addObserver(forName: NSWindow.didEnterFullScreenNotification,
                             object: nil, queue: .main) { [weak self] _ in
              MainActor.assumeIsolated { self?.isFullScreen = true }
          }
          centre.addObserver(forName: NSWindow.didExitFullScreenNotification,
                             object: nil, queue: .main) { [weak self] _ in
              MainActor.assumeIsolated { self?.isFullScreen = false }
          }
      }

      /// Clearance the sidebar must leave above its first row.
      public var topInset: CGFloat {
          isFullScreen ? Theme.fullScreenInset : Theme.trafficLightInset
      }
  }
  ```

- [ ] **Step 4: Run test to verify it passes**

  Run: `swift test --filter Theme`
  Expected: PASS, 8 tests.
  Then: `swift build 2>&1 | grep -cE "error: |warning: "`
  Expected: `0`. Nothing was removed from `Theme`, so every existing view still compiles.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI/Views/Theme.swift Sources/KodaUI/Views/Motion.swift Tests/KodaTests/ThemeTests.swift
  git commit -m "feat(ui): add the design system: space, type, elevation, border and motion tokens"
  ```

---

## Task 5: Chrome, top bar and sidebar on tokens

**Files:**
- Modify: `Sources/KodaUI/Views/Chrome.swift:99-159` and `:163-193`
- Modify: `Sources/KodaUI/Views/TopBarView.swift:10-70`
- Modify: `Sources/KodaUI/Views/SidebarView.swift:106-195`
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove three entries from `pending`)
- Test: `Tests/KodaTests/DesignTokenLintTests.swift`

**Interfaces:**
- Consumes: `Font.kodaIconMicro/.kodaIconSmall/.kodaIconMedium/.kodaIconBold/.kodaIcon/.kodaIconEmpty`, `Theme.chip`, `Theme.primaryFill`, `Theme.primaryFillHover`, `Theme.textOnPrimaryFill`, `Theme.selectionWash`, `Theme.Border.hairlineWidth`, `Theme.Motion.animation(for:)`.
- Produces: **`IconButton` changes shape.** It no longer takes `size: CGFloat`; it takes `glyph: Font = .kodaIcon`. Every call site must be updated in this task or the build breaks. New signature:
  `IconButton(symbol: String, glyph: Font = .kodaIcon, active: Bool = false, enabled: Bool = true, filled: Bool = false, help: String? = nil, action: @escaping () -> Void)`
  **Find the call sites, do not list them from memory.** Plans 1 and 3 added new ones this plan never saw — the output device button in `TransportBar.swift` and `OutputDeviceMenu.swift`, the queue drawer's controls in `QueuePanelView.swift`, the equaliser toggle in `TransportBar.swift`, and buttons in `PlaylistSidebarSection.swift`, `SettingsView.swift`, `TagEditorSheet.swift` and `EqualiserPanel.swift`. Run `grep -rn "IconButton(" Sources/` first and update every hit. Any call passing `size: 12` becomes `glyph: .kodaIcon`; `size: 11` becomes `glyph: .kodaIconMedium`; `size: 10` becomes `glyph: .kodaIconSmall`; `size: 13` becomes `glyph: .kodaIconLarge`; a transport control becomes `glyph: .kodaIconTransport`.

- [ ] **Step 1: Write the failing test**

  Remove these three lines from `DesignTokenLint.pending` in `Tests/KodaTests/DesignTokenLintTests.swift`:

  ```swift
          "Chrome.swift",
          "SidebarView.swift",
          "TopBarView.swift",
  ```

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter viewsCarryNoRawValues`
  Expected: FAIL listing `Chrome.swift:101 raw font size`, `Chrome.swift:111 raw white or black opacity`, `Chrome.swift:123 raw white or black opacity`, `Chrome.swift:143 raw font size`, `Chrome.swift:173 raw font size`, `SidebarView.swift:110 raw font size`, `SidebarView.swift:123 raw white or black opacity`, `SidebarView.swift:173 raw font size`, `TopBarView.swift:38 raw font size`, `TopBarView.swift:52 raw font size`.

- [ ] **Step 3: Write minimal implementation**

  In `Chrome.swift`, replace `PillButton`, `IconButton` and the `EmptyStateView` symbol:

  ```swift
  /// Pill button. `prominent` is the white primary used for Play; the plain variant is the
  /// translucent secondary used for Shuffle and Choose Folder.
  struct PillButton: View {
      let title: String
      var symbol: String?
      var prominent: Bool = false
      let action: () -> Void
      @State private var hover = false

      var body: some View {
          Button(action: action) {
              HStack(spacing: Theme.gapTight) {
                  if let symbol {
                      Image(systemName: symbol).font(.kodaIconBold)
                  }
                  Text(title).font(.kodaMedium)
              }
              .foregroundStyle(prominent
                               ? Theme.textOnPrimaryFill
                               : (hover ? Theme.textPrimary : Theme.textSecondary))
              .padding(.horizontal, 16)
              .frame(height: 30)
              .background(
                  Capsule().fill(
                      prominent
                          ? (hover ? Theme.primaryFillHover : Theme.primaryFill)
                          : (hover ? Theme.controlHover : Theme.control)
                  )
              )
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .onHover { hover = $0 }
          .animation(Theme.Motion.animation(for: .hover), value: hover)
      }
  }

  /// Round icon button used in the top bar, transport bar and panel headers.
  ///
  /// The glyph is a named role from the type scale rather than a point size, so no caller
  /// can invent an 8pt icon that renders as a smudge.
  struct IconButton: View {
      let symbol: String
      var glyph: Font = .kodaIcon
      var active: Bool = false
      var enabled: Bool = true
      var filled: Bool = false
      var help: String?
      let action: () -> Void
      @State private var hover = false

      private var tint: Color {
          if !enabled { return Theme.textTertiary.opacity(0.45) }
          if active { return Theme.accent }
          return hover ? Theme.textPrimary : Theme.textSecondary
      }

      var body: some View {
          Button(action: action) {
              Image(systemName: symbol)
                  .font(glyph)
                  .foregroundStyle(tint)
                  .frame(width: 26, height: 26)
                  .background {
                      if filled {
                          Circle().fill(hover && enabled ? Theme.controlHover : Theme.control)
                      }
                  }
                  .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .disabled(!enabled)
          .onHover { hover = $0 }
          .animation(Theme.Motion.animation(for: .hover), value: hover)
          .help(help ?? "")
      }
  }
  ```

  In `EmptyStateView`, replace the symbol font and use the space ladder:

  ```swift
          VStack(spacing: Theme.gapMedium) {
              Image(systemName: symbol)
                  .font(.kodaIconEmpty)
                  .foregroundStyle(Theme.textTertiary)
  ```

  In `TextButton`, replace `Theme.hoverFade` with `Theme.Motion.animation(for: .hover)`.

  Add the scroll edge fade to `Chrome.swift`, at the end of the file. It is used from Task 12 onwards but belongs with the other chrome:

  ```swift
  /// Softens the top edge of a scrolling region so content dissolves under a sticky page
  /// header instead of being guillotined by the scroll view's clip.
  ///
  /// A mask rather than an overlay: an overlay would have to be painted in the canvas
  /// colour and would show as a grey band anywhere the background is not exactly canvas,
  /// for example over an album page's ambient wash.
  struct TopFade: ViewModifier {
      var height: CGFloat = Theme.edgeFade

      func body(content: Content) -> some View {
          content.mask(
              VStack(spacing: 0) {
                  LinearGradient(colors: [Color.clear, Color.black],
                                 startPoint: .top, endPoint: .bottom)
                      .frame(height: height)
                  Rectangle().fill(Color.black)
              }
          )
      }
  }

  extension View {
      /// Apply to the ScrollView, not to its content: the fade belongs to the viewport.
      func kodaTopFade(_ height: CGFloat = Theme.edgeFade) -> some View {
          modifier(TopFade(height: height))
      }
  }
  ```

  In `TopBarView.swift`, update the two `IconButton` call sites and the two glyph fonts:

  ```swift
              IconButton(symbol: "chevron.left", glyph: .kodaIconBold,
                         enabled: nav.canGoBack, filled: true, help: "Back") {
                  nav.goBack()
              }
              IconButton(symbol: "chevron.right", glyph: .kodaIconBold,
                         enabled: nav.canGoForward, filled: true, help: "Forward") {
                  nav.goForward()
              }
  ```

  and in `SearchField`:

  ```swift
              Image(systemName: "magnifyingglass")
                  .font(.kodaIconMedium)
                  .foregroundStyle(focused ? Theme.textPrimary : Theme.textTertiary)
  ```
  ```swift
                  Button { text = "" } label: {
                      Image(systemName: "xmark.circle.fill")
                          .font(.kodaIconMedium)
                          .foregroundStyle(Theme.textTertiary)
                  }
  ```
  and replace `Theme.hoverFade` with `Theme.Motion.animation(for: .hover)` on the field, and `lineWidth: 1` with `lineWidth: Theme.Border.strongWidth`.

  In `SidebarView.swift`:

  ```swift
                  Image(systemName: icon)
                      .font(.kodaIcon)
                      .frame(width: 16)
  ```
  ```swift
                  .background(alignment: .leading) {
                      if selected {
                          HStack(spacing: 0) {
                              Rectangle().fill(Theme.accent).frame(width: 2)
                              Rectangle().fill(Theme.selectionWash)
                          }
                      } else if hover {
                          Rectangle().fill(Theme.rowHover)
                      }
                  }
  ```
  and in `SidebarFooter`:
  ```swift
                          Image(systemName: "plus").font(.kodaIconSmall)
  ```
  ```swift
                      IconButton(symbol: "arrow.clockwise", glyph: .kodaIconSmall,
                                 enabled: !model.libraryFolders.isEmpty && model.scanProgress == nil,
                                 help: "Rescan library") {
                          Task { await model.rescan() }
                      }
  ```

  Finally fix the other `IconButton` call sites so the package still builds. In `NowPlayingView.swift:303`:
  ```swift
                  IconButton(symbol: "xmark", glyph: .kodaIconSmall, help: "Close queue", action: dismiss)
  ```
  In `TransportBar.swift`, the five call sites become `glyph: .kodaIcon` for shuffle and repeat, `glyph: .kodaIconLarge` for backward and forward, and `glyph: .kodaIcon` for the queue button. (Task 6 rewrites this file; making it compile now is enough.)

- [ ] **Step 4: Run test to verify it passes**

  Run: `swift test --filter viewsCarryNoRawValues && swift build 2>&1 | grep -cE "error: |warning: "`
  Expected: the lint passes and the build prints `0`.

  Then capture the visual regression check:
  ```bash
  bash build-app.sh
  pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  bash tools/shot.sh 05-chrome after
  ```
  Expected: the sidebar, top bar and buttons are pixel-identical to `docs/design/shots/before/01-home.png` apart from the two 11pt back and forward chevrons, which were 11pt before and are 11pt now. Confirm with:
  `.build/tools/kodapix row docs/design/shots/after/05-chrome.png 26 0.03`
  Expected: edges around x=181..205 and x=217..241 (the two filled circles) and x=253..512 (the search capsule), matching the before-shot's edges on the same row within 2pt.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "refactor(ui): put chrome, top bar and sidebar on design tokens"
  ```

---

## Task 6: Transport bar, scrubber and a volume knob you can see

**Files:**
- Modify: `Sources/KodaUI/Views/TransportBar.swift:52-257`
- Modify: `Sources/KodaUI/Views/Scrubber.swift:23-65`
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove two entries)
- Test: `Tests/KodaTests/DesignTokenLintTests.swift`, plus a screenshot

**Interfaces:**
- Consumes: `Theme.groove`, `.grooveFill`, `.grooveFillIdle`, `.knobFill`, `.primaryFill`, `.primaryFillDisabled`, `.cornerTiny`, `Theme.Elevation.knob`, `Font.kodaIconTransport/.kodaIconBold/.kodaIconMedium`, `Theme.Motion.animation(for:)`.
- Produces: `VolumeControl(value:width:knobIdle:knobActive:hitHeight:)` with `knobIdle: CGFloat = 8` and `knobActive: CGFloat = 11`; `VolumeControl.fraction(atX:width:knob:)` unchanged.

**The defect being fixed.** `VolumeControl` draws its knob at `opacity(lit ? 1 : 0)`, so at rest the control is a 3pt hairline with a 5.5pt stub of fill on the left and nothing to grab. Measured on `docs/design/shots/before/01-home.png`: at row 809 the only marks between x=1176 and x=1258 are the groove and a stub about 5pt wide. A control that gives no affordance is not a control.

**The fix.** The knob is always drawn: 8pt at rest, growing to 11pt under the pointer or a drag. The travel maths is unchanged, so the value under a given x does not move; only the drawn diameter changes. Growth uses `Theme.Motion.animation(for: .scrubChrome)`, which is nil under Reduce Motion, so the knob simply appears at its larger size instead of growing.

- [ ] **Step 1: Write the failing test**

  Capture and measure the defect. With the app running and a track loaded:

  ```bash
  bash tools/shot.sh 06-volume-rest before
  .build/tools/kodapix row docs/design/shots/before/06-volume-rest.png 809 0.03
  ```

  Record the output. Then remove `"TransportBar.swift"` and `"Scrubber.swift"` from `DesignTokenLint.pending`.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter viewsCarryNoRawValues`
  Expected: FAIL listing `Scrubber.swift:31 raw white or black opacity`, `Scrubber.swift:34 raw white or black opacity`, `Scrubber.swift:39 raw shadow`, `TransportBar.swift:56 raw corner radius`, `TransportBar.swift:58 raw corner radius`, `TransportBar.swift:62 raw font size`, `TransportBar.swift:154 raw white or black opacity`, `TransportBar.swift:157 raw font size`, `TransportBar.swift:177 raw font size`, `TransportBar.swift:220 raw white or black opacity`, `TransportBar.swift:223 raw white or black opacity`, `TransportBar.swift:228 raw shadow`.

  Also expected, from Step 1: the volume row shows no knob. `kodapix row ... 809` prints at most two edges in the 1176..1258 range, where a drawn knob would produce four.

- [ ] **Step 3: Write minimal implementation**

  In `TransportBar.swift`, replace the artwork button, the play button, the volume symbol and the whole `VolumeControl`:

  ```swift
              Button { showNowPlaying = true } label: {
                  ZStack {
                      ArtworkImage(key: track?.artworkKey, side: 40, corner: Theme.cornerTiny)
                      if track != nil {
                          RoundedRectangle(cornerRadius: Theme.cornerTiny, style: .continuous)
                              .fill(Theme.scrim)
                              .overlay(
                                  Image(systemName: "chevron.up")
                                      .font(.kodaIconBold)
                                      .foregroundStyle(Theme.textPrimary)
                              )
                              .frame(width: 40, height: 40)
                              .opacity(artHover ? 1 : 0)
                      }
                  }
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .disabled(track == nil)
              .onHover { artHover = $0 }
              .animation(Theme.Motion.animation(for: .hover), value: artHover)
              .help("Now playing")
  ```

  ```swift
      private var playButton: some View {
          Button { model.togglePlayPause() } label: {
              ZStack {
                  Circle()
                      .fill(track == nil ? Theme.primaryFillDisabled : Theme.primaryFill)
                      .frame(width: 30, height: 30)
                  Image(systemName: model.playbackState == .playing ? "pause.fill" : "play.fill")
                      .font(.kodaIconTransport)
                      .foregroundStyle(Theme.textOnPrimaryFill)
                      .offset(x: model.playbackState == .playing ? 0 : 1)
              }
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .disabled(track == nil)
          .help(model.playbackState == .playing ? "Pause" : "Play")
      }
  ```

  ```swift
              HStack(spacing: Theme.gap) {
                  Image(systemName: volumeSymbol)
                      .font(.kodaIconMedium)
                      .foregroundStyle(Theme.textSecondary)
                      .frame(width: 14, alignment: .leading)
                  VolumeControl(value: volume)
              }
  ```

  ```swift
  /// Volume.
  ///
  /// The knob travels between the ends of the track rather than along its full width, so at
  /// 100% it sits inside the control instead of hanging off the end against the window
  /// edge, and the whole 24pt height is draggable rather than the 3pt line.
  ///
  /// The knob is always drawn. Hiding it until hover left the resting state as a hairline
  /// with a 5pt stub, which reads as a progress indicator rather than something to drag.
  /// Under the pointer it grows from 8pt to 11pt and the fill takes the accent.
  struct VolumeControl: View {
      @Binding var value: Double
      var width: CGFloat = 84
      var knobIdle: CGFloat = 8
      var knobActive: CGFloat = 11
      /// Comfortable pointer target, well above the height of what is drawn.
      var hitHeight: CGFloat = 24

      @State private var hovering = false
      @State private var dragging = false

      var body: some View {
          GeometryReader { geo in
              let w = max(geo.size.width, 1)
              let lit = hovering || dragging
              // Travel is measured against the larger knob in both states, so the value
              // under a given pointer x does not shift when the knob grows.
              let travel = max(w - knobActive, 1)
              let pct = min(max(value, 0), 1)
              let diameter = lit ? knobActive : knobIdle

              ZStack(alignment: .leading) {
                  Capsule()
                      .fill(Theme.groove)
                      .frame(height: 3)
                  Capsule()
                      .fill(lit ? Theme.accent : Theme.grooveFill)
                      .frame(width: knobActive / 2 + travel * pct, height: 3)
                  Circle()
                      .fill(Theme.knobFill)
                      .frame(width: diameter, height: diameter)
                      .kodaShadow(Theme.Elevation.knob)
                      .offset(x: travel * pct + (knobActive - diameter) / 2)
              }
              .frame(maxHeight: .infinity, alignment: .center)
              .contentShape(Rectangle())
              .gesture(
                  DragGesture(minimumDistance: 0)
                      .onChanged { g in
                          dragging = true
                          value = VolumeControl.fraction(atX: g.location.x, width: w, knob: knobActive)
                      }
                      .onEnded { g in
                          dragging = false
                          value = VolumeControl.fraction(atX: g.location.x, width: w, knob: knobActive)
                      }
              )
              .onHover { hovering = $0 }
              .animation(Theme.Motion.animation(for: .scrubChrome), value: lit)
          }
          .frame(width: width, height: hitHeight)
          .help("Volume")
          .accessibilityLabel("Volume")
      }

      /// Pointer position to 0...1, measured from the centre of the knob at each end.
      static func fraction(atX x: CGFloat, width: CGFloat, knob: CGFloat) -> Double {
          let travel = max(width - knob, 1)
          return Double(min(max((x - knob / 2) / travel, 0), 1))
      }
  }
  ```

  In `Scrubber.swift`, put it on tokens and make the drag chrome explicit. The playhead position must never be animated: the caller updates `fraction` ten times a second from the engine clock, and an animation on it makes the playhead swim behind the audio.

  ```swift
      var body: some View {
          GeometryReader { geo in
              let width = max(geo.size.width, 1)
              let pct = min(max(fraction, 0), 1)
              let lit = (hovering || dragging) && enabled
              let barHeight = dragging ? height + 2 : height

              ZStack(alignment: .leading) {
                  Capsule()
                      .fill(Theme.groove)
                      .frame(height: barHeight)
                  Capsule()
                      .fill(lit ? Theme.accent : (enabled ? Theme.grooveFill : Theme.grooveFillIdle))
                      .frame(width: width * pct, height: barHeight)
                  Circle()
                      .fill(Theme.knobFill)
                      .frame(width: knob, height: knob)
                      .kodaShadow(Theme.Elevation.knob)
                      .scaleEffect(dragging ? 1.25 : 1)
                      .offset(x: width * pct - knob / 2)
                      .opacity(lit ? 1 : 0)
              }
              .frame(height: max(knob, height))
              // The hit area is taller than the track so it is easy to grab.
              .frame(maxHeight: .infinity, alignment: .center)
              .contentShape(Rectangle())
              .gesture(
                  DragGesture(minimumDistance: 0)
                      .onChanged { value in
                          guard enabled else { return }
                          dragging = true
                          onScrub(Scrubber.fraction(atX: value.location.x, width: width))
                      }
                      .onEnded { value in
                          guard enabled else { return }
                          dragging = false
                          onCommit(Scrubber.fraction(atX: value.location.x, width: width))
                      }
              )
              .onHover { hovering = $0 }
              // Only the chrome animates. `fraction` is deliberately left out of every
              // animation: it arrives from the engine clock at 10 Hz, and easing it makes
              // the playhead lag the sound.
              .animation(Theme.Motion.animation(for: .scrubChrome), value: hovering)
              .animation(Theme.Motion.animation(for: .scrubChrome), value: dragging)
          }
          .frame(height: max(knob, height))
      }
  ```

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter viewsCarryNoRawValues
  swift build 2>&1 | grep -cE "error: |warning: "
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  bash tools/shot.sh 06-volume-rest after
  .build/tools/kodapix row docs/design/shots/after/06-volume-rest.png 809 0.03
  ```
  Expected: the lint passes, the build prints `0`, and the volume row now shows **four** edges within 4pt of each other around the knob position (its left and right sides against the groove), where the before-shot had none. Set the volume to 50% first with `.build/tools/kodadrive click 1216 809` so the knob sits mid-track and cannot be confused with the end cap.

  Then the hover state:
  ```bash
  .build/tools/kodadrive move 1216 809
  bash tools/shot.sh 06-volume-hover after
  .build/tools/kodapix row docs/design/shots/after/06-volume-hover.png 809 0.03
  ```
  Expected: the knob's two edges are now 11pt apart rather than 8pt, and the fill left of it reads as accent: `.build/tools/kodapix rect docs/design/shots/after/06-volume-hover.png 1180 808 20 3` prints a mean with a blue channel above 0.8 and a red channel below 0.5.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "fix(ui): draw the volume knob at rest and put the transport on tokens"
  ```

---

## Task 7: Track rows, and a playing glyph that is not a smudge

**Files:**
- Modify: `Sources/KodaUI/Views/TrackListView.swift:75-220`
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove one entry)
- Test: `Tests/KodaTests/DesignTokenLintTests.swift`, plus a screenshot

**Interfaces:**
- Consumes: `Theme.glyphSlotWidth`, `Theme.trackNumberWidth`, `Font.kodaIconSmall`, `Font.kodaIconMicro`.
- Produces: `TrackRow` unchanged in signature. `TrackListHeader` unchanged in signature.

**The defect being fixed.** The speaker and hover-play glyphs render at `.system(size: 8)`. At 8pt an SF Symbol next to an 11pt numeral is a grey smear. Worse, the glyph is inserted into the `HStack` only while hovering, so the track number slides left by 12pt under the pointer: a list of numbers that twitches as the mouse crosses it.

**The fix.** A permanent 12pt slot before the number, holding the glyph when there is one and nothing when there is not, and the glyph at `Font.kodaIconSmall` (10pt semibold). `Theme.trackNumberWidth` stays 36: the slot is 12, the gap 4, and a three digit monospaced numeral at 11pt is 20, which is exactly 36.

- [ ] **Step 1: Write the failing test**

  Capture the defect. With a track playing and the Tracks page open:

  ```bash
  bash tools/shot.sh 07-tracks-idle before
  .build/tools/kodadrive move 400 161
  bash tools/shot.sh 07-tracks-hover before
  .build/tools/kodapix row docs/design/shots/before/07-tracks-idle.png 161 0.05
  .build/tools/kodapix row docs/design/shots/before/07-tracks-hover.png 161 0.05
  ```
  Record the first edge of the numeral on each row. Then remove `"TrackListView.swift"` from `DesignTokenLint.pending`.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter viewsCarryNoRawValues`
  Expected: FAIL listing `TrackListView.swift:108 raw font size`, `TrackListView.swift:174 raw font size`, `TrackListView.swift:178 raw font size`.

  Also expected, from Step 1: the numeral's leading edge moves between the idle and hover shots on the hovered row, and the glyph occupies fewer than 8 columns of ink.

- [ ] **Step 3: Write minimal implementation**

  In `TrackListHeader.column(_:_:width:trailing:)`, replace the sort chevron font:

  ```swift
                  if sort == key {
                      Image(systemName: ascending ? "chevron.up" : "chevron.down")
                          .font(.kodaIconMicro)
                  }
  ```

  In `TrackRow.body`, replace the leading number block:

  ```swift
          HStack(spacing: Theme.gap) {
              // The number is never given up: a list that reads 14, speaker, 16 has lost
              // its index. The glyph sits beside it in a slot that is always reserved, so
              // hovering a row cannot shunt every number sideways.
              HStack(spacing: Theme.gapSmall) {
                  Spacer(minLength: 0)
                  ZStack {
                      if hover {
                          Image(systemName: "play.fill")
                              .font(.kodaIconSmall)
                              .foregroundStyle(Theme.textPrimary)
                      } else if isCurrent {
                          Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                              .font(.kodaIconSmall)
                              .foregroundStyle(Theme.accent)
                      }
                  }
                  .frame(width: Theme.glyphSlotWidth, height: Theme.glyphSlotWidth)

                  Text("\(number)")
                      .font(.kodaNumeric)
                      .foregroundStyle(isCurrent ? Theme.accent : Theme.textTertiary)
              }
              .frame(width: Theme.trackNumberWidth, alignment: .trailing)
  ```

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter viewsCarryNoRawValues
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  .build/tools/kodadrive click 60 183     # Tracks in the sidebar
  bash tools/shot.sh 07-tracks-idle after
  .build/tools/kodadrive move 400 161
  bash tools/shot.sh 07-tracks-hover after
  .build/tools/kodapix row docs/design/shots/after/07-tracks-idle.png 161 0.05
  .build/tools/kodapix row docs/design/shots/after/07-tracks-hover.png 161 0.05
  ```
  Expected:
  1. The numeral's leading edge is at the **same x** in both shots, within 1pt. The number no longer moves under the pointer.
  2. The glyph on the playing row spans at least 9 columns of ink: `.build/tools/kodapix rect docs/design/shots/after/07-tracks-idle.png 194 126 12 12` prints `maxdev` above 0.25, meaning there is a real glyph in the slot rather than a smear.
  3. Compared with `docs/design/shots/before/07-tracks-idle.png`, the row height, the title x position and the TIME column are unchanged.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "fix(ui): give the track playing glyph a reserved 12pt slot at 10pt"
  ```

---

## Task 8: Artist identity, and the Artists page as a grid

**Files:**
- Create: `Sources/KodaUI/Views/Identity.swift`
- Create: `Sources/KodaUI/Views/ArtistGridView.swift`
- Create: `Tests/KodaTests/IdentityTests.swift`
- Modify: `Sources/KodaUI/Views/ArtistListView.swift:1-108` (avatar) and `:155-184` (detail header)
- Modify: `Sources/KodaUI/Views/RootView.swift:103-104` (the `.artists` route)
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove one entry)
- Test: `Tests/KodaTests/IdentityTests.swift`, plus a screenshot

**Interfaces:**
- Consumes: `Font.kodaMonogram(side:)`, `Theme.gridColumnCount(for:)`, `Theme.gridCellSide(for:columns:)`, `Theme.cardCaptionHeight`, `kodaSortKey(_:)` from `KodaCore`.
- Produces:
  - `KodaIdentity.initials(for: String) -> String`
  - `KodaIdentity.hueDegrees(for: String) -> Int` (0...359)
  - `KodaIdentity.gradient(for: String) -> LinearGradient`
  - `ArtistAvatar(name: String, side: CGFloat)` — **the initialiser changes**: it takes a name, not an `Artist`, and no longer needs `@EnvironmentObject var model`.
  - `ArtistGridView()`, `ArtistCard(artist:side:open:)`
  - `ArtistRow` unchanged, still used by Home and search results.

**The defect being fixed.** Two separate problems the verifier found. First, `ArtistAvatar` is a round crop of one of the artist's covers; at 30pt a 600px gradient cover becomes a flat coloured dot, and several artists in the fixture library are indistinguishable. Second, the Artists page leaves roughly 370pt of dead canvas under seven 46pt rows in a 678pt viewport.

**The design decision.** An artist row is an index entry, not a gallery: the artist's covers appear one page deeper anyway. So the avatar stops pretending to be a photograph and becomes an identity mark — deterministic initials on a deterministic hue — which is legible at 30pt and distinct at any size. And because the mark is now worth looking at, the Artists page becomes a responsive grid on the same column maths as Albums, which fills the page instead of trailing off. `ArtistRow` survives for Home's preview and search results, where a compact list is right.

**Measured.** At a 1280x840 window the content area is 1119pt wide, so `gridColumnCount` returns 5 and `gridCellSide` returns 198. Seven artists make two rows: `2 * (198 + 34) + 22 = 486pt` of content in a 678pt viewport, against 322pt before. The empty band under the last row falls from about 370pt to under 200pt.

- [ ] **Step 1: Write the failing test**

  Create `Tests/KodaTests/IdentityTests.swift`:

  ```swift
  import SwiftUI
  import Testing
  @testable import KodaUI

  @Suite("Artist identity")
  struct IdentityTests {

      @Test func initialsSkipArticlesAndJoiningWords() {
          #expect(KodaIdentity.initials(for: "Aviare") == "A")
          #expect(KodaIdentity.initials(for: "Marion Vale") == "MV")
          #expect(KodaIdentity.initials(for: "Hollow Coast") == "HC")
          #expect(KodaIdentity.initials(for: "Nova Sim") == "NS")
          // Punctuation is a separator, not a letter.
          #expect(KodaIdentity.initials(for: "K. Lindqvist") == "KL")
          // The leading article is dropped, exactly as it is for sorting.
          #expect(KodaIdentity.initials(for: "The Ellery") == "E")
          // "of" is a joining word, so the mark reads from the words that carry meaning.
          #expect(KodaIdentity.initials(for: "Sons of Ash") == "SA")
          // Diacritics fold, so the mark matches what the list is sorted by.
          #expect(KodaIdentity.initials(for: "Sigur Rós") == "SR")
          #expect(KodaIdentity.initials(for: "björk") == "B")
      }

      @Test func initialsNeverReturnNothing() {
          #expect(KodaIdentity.initials(for: "") == "?")
          #expect(KodaIdentity.initials(for: "   ") == "?")
          #expect(KodaIdentity.initials(for: "!!!") == "?")
      }

      @Test func hueIsDeterministic() {
          #expect(KodaIdentity.hueDegrees(for: "Aviare") == KodaIdentity.hueDegrees(for: "Aviare"))
          // Folded, so a tag written two ways still gives one identity.
          #expect(KodaIdentity.hueDegrees(for: "The Ellery") == KodaIdentity.hueDegrees(for: "the ellery"))
          #expect((0..<360).contains(KodaIdentity.hueDegrees(for: "Marion Vale")))
      }

      @Test func hueIsPinnedToKnownValues() {
          // FNV-1a over the folded name, modulo 360. Written down so a change to the hash
          // is a deliberate act rather than a silent reshuffle of everyone's colour.
          #expect(KodaIdentity.hueDegrees(for: "Aviare") == 341)
          #expect(KodaIdentity.hueDegrees(for: "The Ellery") == 186)
          #expect(KodaIdentity.hueDegrees(for: "Hollow Coast") == 104)
          #expect(KodaIdentity.hueDegrees(for: "K. Lindqvist") == 54)
          #expect(KodaIdentity.hueDegrees(for: "Marion Vale") == 91)
          #expect(KodaIdentity.hueDegrees(for: "Nova Sim") == 116)
          #expect(KodaIdentity.hueDegrees(for: "Sons of Ash") == 253)
      }

      @Test func huesSpreadAcrossTheWheel() {
          let names = ["Aviare", "The Ellery", "Hollow Coast", "K. Lindqvist",
                       "Marion Vale", "Nova Sim", "Sons of Ash"]
          let hues = names.map { KodaIdentity.hueDegrees(for: $0) }
          #expect(Set(hues).count == names.count)
          // Two artists may land in the same neighbourhood; their initials still differ.
          // Five of seven falling in separate 30 degree segments is the bar.
          #expect(Set(hues.map { $0 / 30 }).count >= 5)
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter "Artist identity"`
  Expected: FAIL to compile with `cannot find 'KodaIdentity' in scope`.

- [ ] **Step 3: Write minimal implementation**

  Create `Sources/KodaUI/Views/Identity.swift`:

  ```swift
  import SwiftUI
  import KodaCore

  /// A stable visual identity for an artist, derived from the name alone.
  ///
  /// Local libraries have no artist photographs. The previous stand-in was a round crop of
  /// one of the artist's covers, which at 30pt is a coloured dot: several artists in a
  /// small library became indistinguishable. Initials on a hashed hue are legible at any
  /// size, never change, and cost nothing to draw.
  ///
  /// This file and Theme.swift are the only places in the app allowed to construct a
  /// colour from raw components.
  public enum KodaIdentity {

      /// Words that carry no identity, so "Sons of Ash" reads SA rather than SO.
      private static let joiningWords: Set<String> = [
          "of", "and", "the", "a", "an", "de", "du", "da", "la", "le", "los", "las", "y", "el"
      ]

      /// Up to two initials, folded the same way the list is sorted so the mark always
      /// matches the letter the artist files under.
      public static func initials(for name: String) -> String {
          let folded = kodaSortKey(name)
          let words = folded
              .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
              .map(String.init)
          let carrying = words.filter { !joiningWords.contains($0) }
          let use = carrying.isEmpty ? words : carrying
          let letters = use.prefix(2).compactMap(\.first).map { String($0).uppercased() }
          return letters.isEmpty ? "?" : letters.joined()
      }

      /// FNV-1a, 64 bit. Chosen because it is four lines, has no dependencies and, unlike
      /// String.hashValue, is stable across launches, which a colour must be.
      static func hash(_ value: String) -> UInt64 {
          var result: UInt64 = 0xcbf2_9ce4_8422_2325
          for byte in value.utf8 {
              result ^= UInt64(byte)
              result = result &* 0x0000_0100_0000_01b3
          }
          return result
      }

      public static func hueDegrees(for name: String) -> Int {
          Int(hash(kodaSortKey(name)) % 360)
      }

      /// Saturation and brightness are fixed so no artist can be brighter than the artwork
      /// beside them. Only the hue varies.
      public static func gradient(for name: String) -> LinearGradient {
          let hue = Double(hueDegrees(for: name)) / 360
          let second = (hue + 0.055).truncatingRemainder(dividingBy: 1)
          return LinearGradient(
              colors: [
                  Color(hue: hue, saturation: 0.42, brightness: 0.44),
                  Color(hue: second, saturation: 0.55, brightness: 0.24)
              ],
              startPoint: .topLeading, endPoint: .bottomTrailing
          )
      }
  }
  ```

  In `ArtistListView.swift`, replace `ArtistAvatar` and delete `Monogram` (nothing else uses it):

  ```swift
  /// What an artist looks like. See KodaIdentity for why this is a mark rather than a crop
  /// of one of their covers.
  struct ArtistAvatar: View {
      let name: String
      var side: CGFloat = 30

      var body: some View {
          Circle()
              .fill(KodaIdentity.gradient(for: name))
              .overlay(
                  Text(KodaIdentity.initials(for: name))
                      .font(.kodaMonogram(side: side))
                      .foregroundStyle(Theme.textPrimary)
              )
              .overlay(
                  Circle().strokeBorder(Theme.hairline, lineWidth: Theme.Border.hairlineWidth)
              )
              .frame(width: side, height: side)
              .accessibilityHidden(true)
      }
  }
  ```

  Update the two call sites in the same file: `ArtistAvatar(name: artist.name, side: 30)` in `ArtistRow`, and in `ArtistDetailView.header`:

  ```swift
              ArtistAvatar(name: artist.name, side: 76)
                  .kodaShadow(Theme.Elevation.raised)
  ```
  and replace the row chevron font:
  ```swift
              Image(systemName: "chevron.right")
                  .font(.kodaIconMicro)
                  .foregroundStyle(hover ? Theme.textSecondary : Theme.textTertiary.opacity(0.5))
  ```
  and the row height token: `.frame(height: Theme.artistRowHeight)`.

  Delete `ArtistListView` itself from `ArtistListView.swift` (the `struct ArtistListView` at lines 5-31) and create `Sources/KodaUI/Views/ArtistGridView.swift`:

  ```swift
  import SwiftUI
  import KodaCore

  /// Every artist in the library as a grid of identity marks.
  ///
  /// A list left roughly 370pt of dead canvas under seven rows. The same seven artists as
  /// cards fill two rows of the same column grid the Albums page uses, so the two pages
  /// read as one family and neither trails off into nothing. The compact `ArtistRow` is
  /// still what Home and search results want.
  struct ArtistGridView: View {
      @EnvironmentObject private var model: AppModel
      @EnvironmentObject private var nav: Navigator

      var body: some View {
          VStack(alignment: .leading, spacing: 0) {
              ContentHeader("Artists", subtitle: kodaCount(model.artists.count, "artist", "artists"))

              if model.artists.isEmpty {
                  EmptyStateView(
                      symbol: "music.mic",
                      title: "No artists yet",
                      message: "Add a folder of music and Koda will build your library from it."
                  )
              } else {
                  GeometryReader { geo in
                      ScrollView {
                          ArtistGridContent(artists: model.artists, width: geo.size.width)
                              .padding(.top, Theme.gapSmall)
                              .padding(.bottom, Theme.gapLarge)
                      }
                      .kodaTopFade()
                  }
              }
          }
      }
  }

  /// The grid without a scroll view, so a page can stack it under other sections.
  struct ArtistGridContent: View {
      @EnvironmentObject private var nav: Navigator

      let artists: [Artist]
      let width: CGFloat
      var limit: Int?

      private var shown: [Artist] {
          guard let limit, artists.count > limit else { return artists }
          return Array(artists.prefix(limit))
      }

      var body: some View {
          let count = Theme.gridColumnCount(for: width)
          let side = Theme.gridCellSide(for: width, columns: count)
          let columns = Array(
              repeating: GridItem(.fixed(side), spacing: Theme.gridSpacing, alignment: .topLeading),
              count: count
          )

          LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.gridRowSpacing) {
              ForEach(shown) { artist in
                  ArtistCard(artist: artist, side: side) { nav.go(.artist(artist.id)) }
              }
          }
          .padding(.horizontal, Theme.gutter)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
  }

  struct ArtistCard: View {
      let artist: Artist
      let side: CGFloat
      let open: () -> Void

      @State private var hover = false

      var body: some View {
          VStack(spacing: Theme.gap) {
              ArtistAvatar(name: artist.name, side: side)
                  .overlay(
                      Circle().strokeBorder(hover ? Theme.borderSoft : Color.clear,
                                            lineWidth: Theme.Border.strongWidth)
                  )

              VStack(spacing: Theme.gapHair) {
                  Text(artist.name)
                      .font(.kodaMedium)
                      .foregroundStyle(Theme.textPrimary)
                      .lineLimit(1)
                      .truncationMode(.tail)
                  Text(kodaJoin([
                      kodaCount(artist.albumCount, "album", "albums"),
                      kodaCount(artist.trackCount, "track", "tracks")
                  ]))
                  .font(.kodaCaption)
                  .foregroundStyle(Theme.textTertiary)
                  .lineLimit(1)
              }
              .frame(width: side, height: Theme.cardCaptionHeight, alignment: .top)
              .multilineTextAlignment(.center)
          }
          .frame(width: side)
          .contentShape(Rectangle())
          .onTapGesture(perform: open)
          .onHover { hover = $0 }
          .animation(Theme.Motion.animation(for: .hover), value: hover)
          .help(artist.name)
      }
  }
  ```

  In `RootView.swift`, point the `.artists` route at the grid:

  ```swift
              case .artists:
                  ArtistGridView()
  ```

  Remove `"ArtistListView.swift"` from `DesignTokenLint.pending`.

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter "Artist identity"
  swift test --filter viewsCarryNoRawValues
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  .build/tools/kodadrive click 60 153     # Artists in the sidebar
  bash tools/shot.sh 08-artists after
  .build/tools/kodapix col docs/design/shots/after/08-artists.png 280 0.03
  ```
  Expected:
  1. Both test suites pass.
  2. `kodapix col` shows card content down to roughly y=590, against y=410 in `docs/design/shots/before/05-artists.png`. The dead band above the transport bar is under 200pt, was about 370pt.
  3. Open the after-shot and the before-shot side by side: seven flat dots become seven distinct lettered marks. `.build/tools/kodapix rect docs/design/shots/after/08-artists.png 200 150 100 100` and the same box on the next column print means whose hue differs; both print a `maxdev` above 0.3, which a flat dot cannot.
  4. Home is unaffected: `bash tools/shot.sh 08-home after` still shows the compact artist rows under "Artists".

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "feat(ui): give artists a deterministic identity mark and a grid page"
  ```

---

## Task 9: Album cards stop repeating the artist's own name

**Files:**
- Modify: `Sources/KodaUI/Views/AlbumGridView.swift:38-187`
- Modify: `Sources/KodaUI/Views/AlbumDetailView.swift:87-95` (the two strips)
- Modify: `Sources/KodaUI/Views/ArtistListView.swift:138-141` (the artist page grid)
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove one entry)
- Test: `Tests/KodaTests/DesignTokenLintTests.swift`, plus a screenshot

**Interfaces:**
- Consumes: `Theme.coverScrim`, `Theme.cardCaptionHeight`, `Font.kodaPlayGlyph(diameter:)`, `Theme.Elevation.card`.
- Produces:
  - `AlbumCard.Secondary` enum with cases `artist`, `year`, `none`
  - `AlbumCard(album:side:secondary:open:play:)`, default `secondary: .artist`
  - `AlbumGridContent(albums:width:limit:secondary:)`, default `.artist`
  - `AlbumStrip(albums:side:secondary:)`, default `.artist`

**The defect being fixed.** `AlbumCard` always prints the album artist under the cover. On an artist's own page, and in the "More by <artist>" strip on an album page, that is the artist's name repeated under every single cover, which the reader has already been told twice in the heading above.

- [ ] **Step 1: Write the failing test**

  Capture the defect:
  ```bash
  .build/tools/kodadrive click 60 153      # Artists
  .build/tools/kodadrive click 250 200     # first artist card
  bash tools/shot.sh 09-artist-page before
  ```
  Expected in the shot: the artist's name appears once in the page heading and again under each cover in the Albums grid below it.

  Then remove `"AlbumGridView.swift"` from `DesignTokenLint.pending`.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter viewsCarryNoRawValues`
  Expected: FAIL listing `AlbumGridView.swift:126 raw white or black opacity`, `AlbumGridView.swift:173 raw shadow`, `AlbumGridView.swift:175 raw font size`.

- [ ] **Step 3: Write minimal implementation**

  In `AlbumGridView.swift`, add the secondary-line choice and thread it through:

  ```swift
  struct AlbumGridContent: View {
      @EnvironmentObject private var model: AppModel
      @EnvironmentObject private var nav: Navigator

      let albums: [Album]
      let width: CGFloat
      var limit: Int?
      /// What the second caption line says. An artist's own page already names them.
      var secondary: AlbumCard.Secondary = .artist

      private var shown: [Album] {
          guard let limit, albums.count > limit else { return albums }
          return Array(albums.prefix(limit))
      }

      var body: some View {
          let count = Theme.gridColumnCount(for: width)
          let side = Theme.gridCellSide(for: width, columns: count)
          let columns = Array(
              repeating: GridItem(.fixed(side), spacing: Theme.gridSpacing, alignment: .topLeading),
              count: count
          )

          LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.gridRowSpacing) {
              ForEach(shown) { album in
                  AlbumCard(album: album, side: side, secondary: secondary) {
                      nav.go(.album(album.id))
                  } play: {
                      model.playAlbum(album)
                  }
              }
          }
          .padding(.horizontal, Theme.gutter)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
  }

  /// A horizontal strip of the same card at a smaller size, for the short lists that do not
  /// deserve a grid, e.g. "more by this artist".
  struct AlbumStrip: View {
      @EnvironmentObject private var model: AppModel
      @EnvironmentObject private var nav: Navigator

      let albums: [Album]
      var side: CGFloat = Theme.gridCellSideCompact
      var secondary: AlbumCard.Secondary = .artist

      var body: some View {
          ScrollView(.horizontal) {
              HStack(alignment: .top, spacing: Theme.gridSpacing) {
                  ForEach(albums) { album in
                      AlbumCard(album: album, side: side, secondary: secondary) {
                          nav.go(.album(album.id))
                      } play: {
                          model.playAlbum(album)
                      }
                  }
              }
              .padding(.horizontal, Theme.gutter)
          }
          .scrollIndicators(.never)
      }
  }
  ```

  Replace `AlbumCard` and `PlayGlyphButton`:

  ```swift
  /// One cover with its title and one line beneath.
  ///
  /// The two things a cover can do are kept apart on purpose: the cover opens the album,
  /// and the play button, parked in the bottom corner, white on a dark gradient, appearing
  /// on hover, plays it. Nothing plays from the middle of a cover, which is where a pointer
  /// lands when someone means to open it.
  struct AlbumCard: View {
      /// The second caption line. On an artist's own page the artist's name under every
      /// cover is noise, so the year takes the line instead.
      enum Secondary {
          case artist
          case year
          case none
      }

      let album: Album
      let side: CGFloat
      var secondary: Secondary = .artist
      let open: () -> Void
      let play: () -> Void

      @State private var hover = false

      /// Big enough to be an obvious target, never so big it swamps a small cover.
      private var playDiameter: CGFloat { min(42, max(28, side * 0.22)) }
      private var playInset: CGFloat { side < 150 ? 8 : 10 }

      private var secondaryText: String? {
          switch secondary {
          case .artist: return album.artist
          case .year: return album.year.map(String.init)
          case .none: return nil
          }
      }

      var body: some View {
          VStack(alignment: .leading, spacing: Theme.gapSmall + Theme.gapSmall) {
              ZStack(alignment: .bottomTrailing) {
                  ArtworkImage(key: album.artworkKey, side: side)
                      .overlay {
                          RoundedRectangle(cornerRadius: Theme.cornerSmall, style: .continuous)
                              .fill(Theme.coverScrim)
                              .opacity(hover ? 1 : 0)
                      }

                  PlayGlyphButton(diameter: playDiameter, action: play)
                      .padding(playInset)
                      .opacity(hover ? 1 : 0)
                      .offset(y: hover ? 0 : 8)
                      .allowsHitTesting(hover)
                      .help("Play \(album.title)")
              }
              .frame(width: side, height: side)

              // Fixed height whether or not there is a second line, so a card with no year
              // still lines up with the cards beside it.
              VStack(alignment: .leading, spacing: Theme.gapHair) {
                  Text(album.title)
                      .font(.kodaMedium)
                      .foregroundStyle(Theme.textPrimary)
                      .lineLimit(1)
                      .truncationMode(.tail)
                  if let secondaryText {
                      Text(secondaryText)
                          .font(.kodaSmall)
                          .foregroundStyle(hover ? Theme.textPrimary : Theme.textSecondary)
                          .lineLimit(1)
                          .truncationMode(.tail)
                  }
              }
              .frame(width: side, height: Theme.cardCaptionHeight, alignment: .topLeading)
          }
          .frame(width: side, alignment: .leading)
          .contentShape(Rectangle())
          .onTapGesture(perform: open)
          .onHover { hover = $0 }
          .animation(Theme.Motion.animation(for: .hover), value: hover)
          .help(album.title)
      }
  }

  /// The white circular play button that appears over artwork.
  struct PlayGlyphButton: View {
      var diameter: CGFloat = 42
      let action: () -> Void
      @State private var hover = false

      var body: some View {
          Button(action: action) {
              ZStack {
                  Circle()
                      .fill(Theme.primaryFill)
                      .kodaShadow(Theme.Elevation.card)
                  Image(systemName: "play.fill")
                      .font(.kodaPlayGlyph(diameter: diameter))
                      .foregroundStyle(Theme.textOnPrimaryFill)
                      .offset(x: diameter * 0.03)
              }
              .frame(width: diameter, height: diameter)
              .scaleEffect(hover ? 1.06 : 1)
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .onHover { hover = $0 }
          .animation(Theme.Motion.animation(for: .press), value: hover)
      }
  }
  ```

  In `ArtistListView.swift`, the artist page passes `.year`:

  ```swift
                      SectionHeader(title: "Albums")
                      AlbumGridContent(albums: albums, width: geo.size.width, secondary: .year)
  ```

  In `AlbumDetailView.swift`, "More by this artist" passes `.year`; "More from your library" keeps `.artist` because those covers are by someone else:

  ```swift
              if !moreByArtist.isEmpty {
                  SectionHeader(title: "More by \(album.artist)")
                      .padding(.top, Theme.sectionGap)
                  AlbumStrip(albums: moreByArtist, secondary: .year)
              } else if !elsewhereInLibrary.isEmpty {
                  SectionHeader(title: "More from your library")
                      .padding(.top, Theme.sectionGap)
                  AlbumStrip(albums: elsewhereInLibrary)
              }
  ```

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter viewsCarryNoRawValues
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  .build/tools/kodadrive click 60 153
  .build/tools/kodadrive click 250 200
  bash tools/shot.sh 09-artist-page after
  ```
  Expected: on the artist page the name appears once, in the heading. Under each cover the second line is a four digit year, or nothing for an album with no year tag. Card tops and captions still line up across the row: `.build/tools/kodapix col docs/design/shots/after/09-artist-page.png 250 0.03` and the same on x=460 give caption edges within 1pt of each other.

  Then check "More by":
  ```bash
  .build/tools/kodadrive click 250 200     # an album by an artist with two albums
  bash tools/shot.sh 09-album-more after
  ```
  Expected: the "More by Marion Vale" strip shows years, not "Marion Vale" repeated.

  And check Albums and Home are unchanged: `bash tools/shot.sh 09-albums after` compared with `docs/design/shots/before/04-albums.png` shows the same titles and artists, with the caption block now a fixed 34pt so the rows below sit 2pt lower at most.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "fix(ui): stop repeating the artist name under every cover on their own page"
  ```

---

## Task 10: An ambient wash with no seams

**Files:**
- Create: `Sources/KodaUI/Views/PageTint.swift`
- Modify: `Sources/KodaUI/Views/AlbumDetailView.swift:100-151` (remove the clipped backdrop block, tokens)
- Modify: `Sources/KodaUI/Views/RootView.swift:49-92` (the content column gains the tint)
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove one entry)
- Test: screenshot, plus `Tests/KodaTests/DesignTokenLintTests.swift`

**Interfaces:**
- Consumes: `AmbientColourCache.shared.colour(for:from:)` and `.cached(_:)` from `ArtworkImage.swift`, `Theme.pageTintHeight`, `Theme.Motion.animation(for: .ambient)`.
- Produces: `PageTint(key: String?)`, a view with no intrinsic size that draws a `Theme.pageTintHeight` tall wash at the top of whatever it backs.

**The defect being fixed.** The album header sets `AmbientBackdrop` as a `.background(alignment: .top)` with a fixed `196 + 120 = 316pt` frame. Two hard edges result. At the top, the wash starts at the header's own top edge, which is the boundary with the top bar, so there is a straight seam at y=52. At the bottom, `AmbientBackdrop` paints `Theme.canvas` as its own base layer, so the masked block is an opaque rectangle whose fade to `.clear` still leaves a visible cut around y=250.

**The fix.** The wash moves out of the page and behind the whole content column, so it starts above the top bar and there is nothing for it to butt against. It paints no canvas of its own, only tint over transparency, so its mask genuinely fades to nothing. And it is pinned rather than scrolled, which is what an ambient wash is for. `RootView` picks the key from the route, so the artist page gets the same treatment for free.

- [ ] **Step 1: Write the failing test**

  Capture and measure the seams:
  ```bash
  .build/tools/kodadrive click 60 123        # Albums
  .build/tools/kodadrive click 250 200       # first album
  bash tools/shot.sh 10-album-hero before
  .build/tools/kodapix col docs/design/shots/before/10-album-hero.png 900 0.012
  ```
  Expected: edges at roughly y=52 (top bar boundary, where the wash begins) and near y=250 (where the block ends). Two straight horizontal cuts, both of which must be gone.

  Then remove `"AlbumDetailView.swift"` from `DesignTokenLint.pending`.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter viewsCarryNoRawValues`
  Expected: FAIL listing `AlbumDetailView.swift:103 raw shadow` and `AlbumDetailView.swift:147 raw white or black opacity`.

- [ ] **Step 3: Write minimal implementation**

  Create `Sources/KodaUI/Views/PageTint.swift`:

  ```swift
  import SwiftUI

  /// The ambient wash behind an album or artist page.
  ///
  /// Pinned behind the whole content column, including the top bar, rather than drawn
  /// inside the page. Two reasons. It has no edge to butt against at the top, and it does
  /// not slide away with the header, which is what an ambient wash is for.
  ///
  /// It paints tint over transparency and never its own ground colour. The previous version
  /// laid down Theme.canvas first, so masking it produced a visible opaque rectangle rather
  /// than a fade.
  struct PageTint: View {
      let key: String?

      @EnvironmentObject private var model: AppModel
      @State private var tint: Color?

      var body: some View {
          Group {
              if let tint {
                  ZStack {
                      LinearGradient(
                          colors: [tint.opacity(0.55), tint.opacity(0.12), Color.clear],
                          startPoint: .top, endPoint: .bottom
                      )
                      RadialGradient(
                          colors: [tint.opacity(0.40), Color.clear],
                          center: .init(x: 0.16, y: 0.10), startRadius: 0, endRadius: 520
                      )
                  }
                  // Blur first, then mask: masking a blurred layer keeps the soft edge the
                  // mask asks for, where blurring a masked layer smears the cut back in.
                  .blur(radius: 40)
                  .frame(height: Theme.pageTintHeight)
                  .mask(
                      LinearGradient(
                          stops: [
                              .init(color: .black, location: 0),
                              .init(color: .black.opacity(0.45), location: 0.55),
                              .init(color: .clear, location: 1)
                          ],
                          startPoint: .top, endPoint: .bottom
                      )
                  )
              }
          }
          .frame(maxWidth: .infinity, alignment: .top)
          .allowsHitTesting(false)
          .animation(Theme.Motion.animation(for: .ambient), value: tint)
          .task(id: key) {
              guard let key else { tint = nil; return }
              if let hit = AmbientColourCache.shared.cached(key) {
                  tint = hit
                  return
              }
              let colour = await AmbientColourCache.shared.colour(for: key, from: model.artwork)
              guard !Task.isCancelled else { return }
              tint = colour
          }
      }
  }
  ```

  In `AlbumDetailView.swift`, delete the whole `.background(alignment: .top) { AmbientBackdrop... }` block from the header (lines 143-150) and put the cover shadow on the token:

  ```swift
      private var header: some View {
          HStack(alignment: .bottom, spacing: Theme.gapWide) {
              ArtworkImage(key: album.artworkKey, side: Self.coverSide, corner: Theme.cornerMedium)
                  .kodaShadow(Theme.Elevation.hero)
              // ... unchanged ...
              Spacer(minLength: 0)
          }
          .padding(.horizontal, Theme.gutter)
          .padding(.top, Theme.gapSmall)
          .padding(.bottom, 26)
      }
  ```

  In `RootView.swift`, put the tint behind the content column and give `RootView` the key:

  ```swift
      /// The cover whose colour washes the page behind the content column. Only detail
      /// routes have one, and search replaces the page wherever the user is, so it clears.
      private var pageTintKey: String? {
          guard model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          else { return nil }
          switch nav.route {
          case .album(let id):
              return model.albums.first { $0.id == id }?.artworkKey
          case .artist(let id):
              guard let artist = model.artists.first(where: { $0.id == id }) else { return nil }
              return model.albums.first { $0.artist == artist.name && $0.artworkKey != nil }?.artworkKey
          default:
              return nil
          }
      }
  ```

  and in `shell`, replace the content column's background:

  ```swift
                      VStack(spacing: 0) {
                          TopBarView(searchFocused: $searchFocused)
                          content
                      }
                      .frame(maxWidth: .infinity, maxHeight: .infinity)
                      // Behind both, so the wash reaches under the top bar and there is no
                      // seam at the boundary. A background is painted below its content, so
                      // the back and forward buttons stay on top of it.
                      .background(alignment: .top) { PageTint(key: pageTintKey) }
                      .background(Theme.canvas)
  ```

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter viewsCarryNoRawValues
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  .build/tools/kodadrive click 60 123
  .build/tools/kodadrive click 250 200
  bash tools/shot.sh 10-album-hero after
  .build/tools/kodapix col docs/design/shots/after/10-album-hero.png 900 0.012
  ```
  Expected:
  1. **No edge at y=52.** The wash now begins at y=0 and the top bar sits on it.
  2. **No edge near y=250.** The column scan reports no run of adjacent edges between y=60 and y=430; the tint falls away gradually. At threshold 0.012 a genuine gradient produces scattered single edges, never a cut.
  3. `.build/tools/kodapix rect docs/design/shots/after/10-album-hero.png 880 40 40 20` and `... 880 240 40 20` print means that differ by less than 0.05 per channel, where the before-shot's two boxes straddled a hard step.
  4. Scroll the page: `.build/tools/kodadrive scroll 640 400 -300; bash tools/shot.sh 10-album-scrolled after`. The wash stays where it is while the header moves under it.
  5. The artist page gets the same wash: `.build/tools/kodadrive click 60 153; .build/tools/kodadrive click 250 200; bash tools/shot.sh 10-artist-hero after`.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "fix(ui): pin the ambient wash behind the content column so it has no seams"
  ```

---

## Task 11: Now playing, balanced

**Files:**
- Modify: `Sources/KodaUI/Views/NowPlayingView.swift` (anchors: `private func content(_ track: Track)` and `private func hero(_ track: Track, side:` for the composition; the raw values the lint names for the tokens)
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove one entry)
- Test: screenshot, plus `Tests/KodaTests/DesignTokenLintTests.swift`

**Interfaces:**
- Consumes: `Font.kodaHero`, `Font.kodaIconSmall`, `Theme.chip`, `Theme.chipHover`, `Theme.borderSoft`, `Theme.panelFill`, `Theme.Elevation.stage`, `Theme.Border.hairlineWidth`.
- Produces: `UpNextList(tracks:maxHeight:)` unchanged; `QueueRow`, `FormatBadge`, `QueuePanel` unchanged in signature.

**⚠️ `content(_:)` is not what it was when this task was written.** Plan 1's Tasks 6 and 7 reworked `UpNextList` and `QueueRow`, and **Plan 3's Task 28 added a lyrics column to `content(_:)`** driven by `AppModel.currentLyrics` and rendered by `LyricsPane`. The replacement below is written against the two-column composition and **drops the lyrics column if you paste it verbatim.** Read the current `content(_:)` first. If it has a lyrics branch, keep it: put `LyricsPane` in the same `HStack` after the queue column, give it the same `height: side` slot the queue column gets, and include its width in the group-width arithmetic below — `lane = geo.size.width - pageInset * 2 - (hasQueue ? panelWidth + columnGap : 0) - (hasLyrics ? lyricsWidth + columnGap : 0)`. The measured geometry in this task assumes the two-column case (no lyrics loaded), which is what the acceptance screenshot must be taken in: play a track with no embedded lyrics and no `.lrc` sidecar beside it.

**The defect being fixed, measured.** On `docs/design/shots/before/np/n1-navy.png` at 1280x840, `kodapix row ... 330` gives cover edges at x=212 and x=691, and `kodapix col ... 1070` gives card edges at y=92 and y=251. So: the cover ends at 692, the card starts at 913, and **221pt of empty column sits between them**. The card is 159pt tall and the space beneath it, down to the transport bar at y=778, is **527pt tall and 316pt wide**. The hero is centred in the lane the panel leaves behind, which pushes it left; the panel is pinned to the top of a full-height column, which strands it.

**The fix.** Stop centring the cover inside a lane and start centring the pair as one object. The cover and the card become a single group, `side + 56 + 320` wide, centred in the page. The card gets a slot exactly as tall as the cover and sits centred inside it, so a two-row queue is level with the middle of the artwork instead of hanging from its top edge. Nothing else changes: the artwork sizing maths, the caption block and the close chip are all as they were.

**Expected geometry after, at 1280x840.** `lane = 1280 - 96 - (320 + 56) = 808`; `side = min(808, 840 - 64 - 48 - 152, 480) = 480`. Group width `480 + 56 + 320 = 856`, centred in `1280 - 96 = 1184` gives a leading edge at `48 + (1184 - 856) / 2 = 212`. So the cover still spans x=212 to x=692, the card spans **x=748 to x=1068**, the gap is exactly **56pt**, and the card's vertical centre equals the cover's.

- [ ] **Step 1: Write the failing test**

  Reproduce the before measurement in this repo's own shot directory so the comparison is like for like:
  ```bash
  # play something with a short queue, then open now playing
  .build/tools/kodadrive click 60 123
  .build/tools/kodadrive click 250 200
  .build/tools/kodadrive click 431 237      # Play
  sleep 1
  .build/tools/kodadrive click 33 809       # the transport artwork opens now playing
  sleep 1
  bash tools/shot.sh 11-nowplaying before
  .build/tools/kodapix row docs/design/shots/before/11-nowplaying.png 330 0.03
  .build/tools/kodapix col docs/design/shots/before/11-nowplaying.png 1070 0.03
  ```
  Expected: row 330 gives `212 691 692` and nothing else, proving the card is not even on the cover's centre line; col 1070 gives `92 251 778`, proving 527pt of nothing under the card.

  Then remove `"NowPlayingView.swift"` from `DesignTokenLint.pending`.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter viewsCarryNoRawValues`
  Expected: FAIL listing `NowPlayingView.swift:92 raw shadow`, `NowPlayingView.swift:96 raw font size`, `NowPlayingView.swift:149 raw font size`, `NowPlayingView.swift:159 raw white or black opacity`, `NowPlayingView.swift:160 raw white or black opacity`, `NowPlayingView.swift:245 raw white or black opacity`.

- [ ] **Step 3: Write minimal implementation**

  In `NowPlayingView.swift`, replace `content(_:)` and `hero(_:side:)`:

  ```swift
      @ViewBuilder
      private func content(_ track: Track) -> some View {
          GeometryReader { geo in
              let hasQueue = !model.upNext.isEmpty
              // The lane the cover may use once the queue column has taken its share.
              let lane = geo.size.width - Metrics.pageInset * 2
                  - (hasQueue ? Metrics.panelWidth + Metrics.columnGap : 0)
              let side = artworkSide(lane: lane, height: geo.size.height)

              // The cover and the queue are one object, centred as one. Centring the cover
              // inside the lane instead left a wide empty column between the two, and
              // pinning a short queue card to the top of a full height column stranded it
              // over half a screen of nothing.
              HStack(alignment: .top, spacing: Metrics.columnGap) {
                  hero(track, side: side)

                  if hasQueue {
                      UpNextList(tracks: model.upNext, maxHeight: side)
                          // The slot is exactly as tall as the cover; a short card centres
                          // inside it, so its middle is level with the middle of the art.
                          .frame(width: Metrics.panelWidth, height: side, alignment: .center)
                  }
              }
              .padding(.horizontal, Metrics.pageInset)
              .padding(.top, Metrics.topInset)
              .padding(.bottom, Metrics.bottomInset)
              .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
          }
      }

      private func hero(_ track: Track, side: CGFloat) -> some View {
          VStack(spacing: Theme.gapLarge) {
              ArtworkImage(key: track.artworkKey, side: side,
                           corner: Theme.cornerLarge, wantsFull: true)
                  .kodaShadow(Theme.Elevation.stage)

              VStack(spacing: Theme.gapTight + 1) {
                  Text(track.title)
                      .font(.kodaHero)
                      .foregroundStyle(Theme.textPrimary)
                      .lineLimit(2)
                      .minimumScaleFactor(0.75)
                      .multilineTextAlignment(.center)
                  Text(track.artist)
                      .font(.kodaSubhead)
                      .foregroundStyle(Theme.textSecondary)
                      .lineLimit(1)
                      .truncationMode(.tail)
                  Text(kodaJoin([track.album, track.year.map(String.init)]))
                      .font(.kodaSmall)
                      .foregroundStyle(Theme.textTertiary)
                      .lineLimit(1)
                      .truncationMode(.tail)
                  FormatBadge(track: track)
                      .padding(.top, Theme.gapSmall)
              }
              .frame(width: max(side, 260))
          }
          .frame(width: side)
      }
  ```

  Note the two frame changes that do the work: `hero` is now `.frame(width: side)` instead of `.frame(maxWidth: .infinity)`, and the `HStack` gets `alignment: .center` on its outer frame.

  Put the rest of the file on tokens. `CloseChip`:

  ```swift
              HStack(spacing: Theme.gapTight) {
                  Image(systemName: "chevron.down")
                      .font(.kodaIconSmall)
                  Text("Close")
                      .font(.kodaMedium)
              }
              .foregroundStyle(Theme.textPrimary)
              .padding(.horizontal, Theme.gapMedium)
              .frame(height: 30)
              .background(
                  Capsule()
                      .fill(hover ? Theme.chipHover : Theme.chip)
                      .overlay(Capsule().strokeBorder(Theme.borderSoft,
                                                      lineWidth: Theme.Border.hairlineWidth))
              )
              .contentShape(Capsule())
  ```
  with `.animation(Theme.Motion.animation(for: .hover), value: hover)`.

  `FormatBadge` background:
  ```swift
          .background(
              Capsule()
                  .fill(Theme.control)
                  .overlay(Capsule().strokeBorder(Theme.hairline,
                                                  lineWidth: Theme.Border.hairlineWidth))
          )
  ```

  `UpNextList` background:
  ```swift
          .background(
              RoundedRectangle(cornerRadius: Theme.cornerLarge, style: .continuous)
                  .fill(Theme.panelFill)
                  .overlay(
                      RoundedRectangle(cornerRadius: Theme.cornerLarge, style: .continuous)
                          .strokeBorder(Theme.hairline, lineWidth: Theme.Border.hairlineWidth)
                  )
          )
  ```

  `QueueRow` gets `.truncationMode(.tail)` on both text lines and `artCorner: CGFloat = Theme.cornerTiny`.

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter viewsCarryNoRawValues
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  .build/tools/kodadrive click 60 123
  .build/tools/kodadrive click 250 200
  .build/tools/kodadrive click 431 237
  sleep 1
  .build/tools/kodadrive click 33 809
  sleep 1
  bash tools/shot.sh 11-nowplaying after
  .build/tools/kodapix row docs/design/shots/after/11-nowplaying.png 330 0.03
  .build/tools/kodapix col docs/design/shots/after/11-nowplaying.png 900 0.03
  .build/tools/kodapix col docs/design/shots/after/11-nowplaying.png 400 0.03
  ```
  Expected, all four of these:
  1. `row 330` prints four edges: `212`, `691` or `692`, `748`, `1067` or `1068`. Both columns are crossed by the same scanline, so the 221pt empty column is gone and the gap is 56pt (`748 - 692`), within 2pt.
  2. `col 900` (through the card) prints the card's top and bottom, whose midpoint is within 3pt of the midpoint printed by `col 400` (through the cover). The card is level with the cover.
  3. The distance from the page's left inset to the cover equals the distance from the card to the right inset, within 2pt: `212 - 48 = 164` and `1232 - 1068 = 164`.
  4. Capture a long queue too, to prove nothing regressed at the other extreme: play the Tracks page from the top so `upNext` has more than nine entries, then `bash tools/shot.sh 11-nowplaying-long after`. The card must be exactly as tall as the cover, its own scroller handling the overflow, and the same four x edges must appear on row 330.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "fix(ui): centre the now playing cover and queue as one balanced group"
  ```

---

## Task 12: Scroll edges that fade

**Files:**
- Modify: `Sources/KodaUI/Views/HomeView.swift:32-63`
- Modify: `Sources/KodaUI/Views/AlbumGridView.swift:20-27`
- Modify: `Sources/KodaUI/Views/TrackListView.swift:55-58`
- Modify: `Sources/KodaUI/Views/SearchResultsView.swift:51-78`
- Test: screenshot

**Interfaces:**
- Consumes: `View.kodaTopFade(_:)` from Task 5, `Theme.edgeFade` (18).
- Produces: nothing new. `ArtistGridView` already applies the fade (Task 8).

**The defect being fixed.** Home, Albums, Artists, Tracks and Search all put a sticky page header above a `ScrollView`. When the content scrolls, the scroll view clips it dead against a straight horizontal line, so album covers read as cropped photographs rather than as content passing out of view. Measured on `docs/design/shots/before/c-sticky.png`: the cover tops meet the clip with a step of more than 0.3 per channel across a single pixel row.

**The fix.** An 18pt alpha ramp masked onto the scroll viewport. A mask rather than a painted scrim, because a scrim would have to guess the colour behind it, and on an album page the colour behind it is the ambient wash.

- [ ] **Step 1: Write the failing test**

  ```bash
  .build/tools/kodadrive click 60 93        # Home
  .build/tools/kodadrive scroll 640 400 -120
  bash tools/shot.sh 12-home-scrolled before
  .build/tools/kodapix col docs/design/shots/before/12-home-scrolled.png 300 0.10
  ```
  Expected: a single hard edge at the top of the scroll viewport, around y=88, where a cover is cut off. At threshold 0.10 only a genuine step registers.

- [ ] **Step 2: Run test to verify it fails**

  Run: the command above.
  Expected: FAIL in the sense that the measurement shows the defect: exactly one edge is printed in the range y=80 to y=95, meaning the transition from header to content happens in one pixel row.

- [ ] **Step 3: Write minimal implementation**

  `HomeView.swift`, on the `ScrollView` inside the `GeometryReader`:

  ```swift
                  GeometryReader { geo in
                      ScrollView {
                          VStack(alignment: .leading, spacing: 0) {
                              // ... unchanged ...
                          }
                          .padding(.top, Theme.gapSmall)
                          .padding(.bottom, 28)
                      }
                      .kodaTopFade()
                  }
  ```

  `AlbumGridView.swift`:

  ```swift
                  GeometryReader { geo in
                      ScrollView {
                          AlbumGridContent(albums: model.albums, width: geo.size.width)
                              .padding(.top, Theme.gapSmall)
                              .padding(.bottom, Theme.gapLarge)
                      }
                      .kodaTopFade()
                  }
  ```

  `TrackListView.swift`:

  ```swift
                  TrackListHeader(columns: .full, sortBinding: $sort, ascendingBinding: $ascending)
                  ScrollView {
                      TrackRows(tracks: list, columns: .full)
                          .padding(.bottom, Theme.gapWide)
                  }
                  .kodaTopFade(Theme.gapMedium)
  ```
  A shorter fade here on purpose: a row of text dissolving over 18pt looks like a rendering fault, where 14pt reads as the row leaving.

  `SearchResultsView.swift`, on its `ScrollView`:

  ```swift
                  GeometryReader { geo in
                      ScrollView {
                          // ... unchanged ...
                      }
                      .kodaTopFade()
                  }
  ```

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  .build/tools/kodadrive click 60 93
  .build/tools/kodadrive scroll 640 400 -120
  bash tools/shot.sh 12-home-scrolled after
  .build/tools/kodapix col docs/design/shots/after/12-home-scrolled.png 300 0.10
  .build/tools/kodapix col docs/design/shots/after/12-home-scrolled.png 300 0.02
  ```
  Expected:
  1. At threshold 0.10 there is **no** edge between y=80 and y=95: nothing steps hard any more.
  2. At threshold 0.02 there are several edges spread through that range, which is what a gradient looks like.
  3. Repeat for Albums, Artists, Tracks and a search: `12-albums-scrolled`, `12-artists-scrolled`, `12-tracks-scrolled`, `12-search-scrolled`. Each shows the same result.
  4. Unscrolled pages are unchanged: with the scroll at the top, the fade sits over canvas and is invisible. Compare `bash tools/shot.sh 12-home-top after` with `docs/design/shots/before/01-home.png`: the first cover's top edge is at the same y, within 1pt.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI docs/design/shots
  git commit -m "fix(ui): fade the top edge of every scrolling page instead of clipping it"
  ```

---

## Task 13: Artwork cross-fades when the track changes

**Files:**
- Modify: `Sources/KodaUI/Views/ArtworkImage.swift:14-88`
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove one entry)
- Test: screenshot pair, plus `Tests/KodaTests/DesignTokenLintTests.swift`

**Interfaces:**
- Consumes: `Theme.Motion.animation(for: .artwork)` (0.28s easeInOut, kept under Reduce Motion because a cross-fade does not travel), `Font.kodaPlaceholder(side:)`.
- Produces: `ArtworkImage(key:side:corner:wantsFull:symbol:)` unchanged in signature.

**What is wrong now.** `ArtworkImage` animates on `loadedKey` with a 0.16s ease-out, but there is only ever one image layer: the old cover is replaced by the placeholder while the new one decodes, so a track change in the transport bar flashes an empty well. On the now-playing screen, where the cover is 480pt, that flash is the most visible event in the app.

**The fix.** Keep the outgoing image underneath until the incoming one has faded in over it. Two layers, one state change, 0.28s easeInOut, then the outgoing layer is dropped.

- [ ] **Step 1: Write the failing test**

  Photograph the flash. Play an album, then skip to the next track and capture immediately:
  ```bash
  .build/tools/kodadrive click 702 801      # Next
  bash tools/shot.sh 13-artwork-change before
  .build/tools/kodapix rect docs/design/shots/before/13-artwork-change.png 14 789 40 40
  ```
  Expected: the transport artwork well reads as the flat `Theme.elevated` placeholder, `mean` near `0.086 0.086 0.090` with a low `maxdev`, for at least one frame after the change.

  Then remove `"ArtworkImage.swift"` from `DesignTokenLint.pending`.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter viewsCarryNoRawValues`
  Expected: FAIL listing `ArtworkImage.swift:58 raw font size` and `ArtworkImage.swift:117 raw grey colour`.

  (`ArtworkImage.swift:117` is inside `kodaAverageColour`, which builds a colour from a sampled pixel. That is a legitimate colour construction, so move `kodaAverageColour`, `ArtworkCaching.averageColour`, `AmbientColourCache` and `AmbientBackdrop` out of `ArtworkImage.swift` and into `Identity.swift`, which the lint already exempts. Nothing else changes about them.)

- [ ] **Step 3: Write minimal implementation**

  Move everything below the `// MARK: - Average colour` line of `ArtworkImage.swift` into `Identity.swift` verbatim, adding `import CoreGraphics`, `import AppKit` and `import KodaCore` to `Identity.swift` if they are not already there.

  Then replace `ArtworkImage`:

  ```swift
  /// Async artwork thumbnail.
  ///
  /// Every grid cell, table row and transport bar uses this, so it has three jobs beyond
  /// drawing: never decode on the main thread, never decode twice for the same key, and
  /// never blink. The first is the cache's contract (`thumbnail(for:maxPixel:)` decodes off
  /// main); the second is why the requested pixel size is quantised into buckets and why
  /// `.task(id:)` keys on the bucket rather than the raw layout width, so a window resize of
  /// a few points does not invalidate every cached image; the third is `outgoing`, which
  /// holds the previous cover underneath while the new one fades in over it.
  struct ArtworkImage: View {
      let key: String?
      let side: CGFloat
      var corner: CGFloat = Theme.cornerSmall
      /// Ask the cache for the full-size image rather than a thumbnail. Only the
      /// now-playing view needs this.
      var wantsFull: Bool = false
      var symbol: String = "music.note"

      @EnvironmentObject private var model: AppModel
      @Environment(\.displayScale) private var displayScale

      @State private var image: CGImageRef?
      /// The key `image` actually belongs to, so a recycled cell never shows the previous
      /// album's cover while the new one loads.
      @State private var loadedKey: String?
      /// The cover being replaced. Held only until the incoming one is fully opaque.
      @State private var outgoing: CGImageRef?
      @State private var incomingOpacity: Double = 1

      private struct LoadRequest: Equatable {
          let key: String?
          let bucket: Int
          let full: Bool
      }

      /// Requested pixel size, rounded up to the next 32px step with a 64px floor. The step
      /// keeps a few points of window resize from invalidating every cached image; rounding
      /// *up* means a thumbnail is never asked to stretch past its own pixels.
      private var bucket: Int {
          let raw = Double(side * max(displayScale, 1))
          return max(64, Int((raw / 32).rounded(.up)) * 32)
      }

      private var shown: CGImageRef? { loadedKey == key ? image : nil }

      var body: some View {
          ZStack {
              RoundedRectangle(cornerRadius: corner, style: .continuous)
                  .fill(Theme.elevated)

              if let outgoing {
                  Image(decorative: outgoing, scale: displayScale, orientation: .up)
                      .resizable()
                      .aspectRatio(contentMode: .fill)
              }

              if let shown {
                  Image(decorative: shown, scale: displayScale, orientation: .up)
                      .resizable()
                      .aspectRatio(contentMode: .fill)
                      .opacity(incomingOpacity)
              } else if outgoing == nil {
                  Image(systemName: symbol)
                      .font(.kodaPlaceholder(side: side))
                      .foregroundStyle(Theme.textTertiary.opacity(0.5))
              }
          }
          .frame(width: side, height: side)
          .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
          .overlay(
              RoundedRectangle(cornerRadius: corner, style: .continuous)
                  .strokeBorder(Theme.hairline, lineWidth: Theme.Border.hairlineWidth)
          )
          // Cancelled automatically when the cell leaves the lazy stack.
          .task(id: LoadRequest(key: key, bucket: bucket, full: wantsFull)) {
              await load()
          }
      }

      private func load() async {
          guard let key else {
              outgoing = nil
              image = nil
              loadedKey = nil
              incomingOpacity = 1
              return
          }

          // A different record, not a resize of the same one: hold the old cover so the
          // well never falls back to the placeholder mid-change.
          let isNewRecord = loadedKey != nil && loadedKey != key
          if isNewRecord { outgoing = image }

          let loaded = wantsFull
              ? await model.artwork.full(for: key)
              : await model.artwork.thumbnail(for: key, maxPixel: bucket)
          guard !Task.isCancelled else { return }

          image = loaded
          loadedKey = key

          guard isNewRecord, outgoing != nil else {
              incomingOpacity = 1
              return
          }
          incomingOpacity = 0
          withAnimation(Theme.Motion.animation(for: .artwork)) { incomingOpacity = 1 }
          // Drop the layer underneath once it can no longer be seen. 0.28s is the curve's
          // duration; the extra 50ms covers the frame the animation finishes on.
          try? await Task.sleep(nanoseconds: 330_000_000)
          guard !Task.isCancelled else { return }
          outgoing = nil
      }
  }
  ```

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter viewsCarryNoRawValues
  swift build 2>&1 | grep -cE "error: |warning: "
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  # play an album, open now playing, then skip and capture straight away
  .build/tools/kodadrive click 60 123
  .build/tools/kodadrive click 250 200
  .build/tools/kodadrive click 431 237
  sleep 1
  .build/tools/kodadrive click 33 809
  sleep 1
  .build/tools/kodadrive click 702 801
  bash tools/shot.sh 13-artwork-change after
  .build/tools/kodapix rect docs/design/shots/after/13-artwork-change.png 300 300 80 80
  ```
  Expected: the sampled box is never the flat placeholder. `maxdev` stays above 0.08 (real artwork), and the `mean` sits between the outgoing and incoming covers' means, which is what a cross-fade in flight looks like. Repeat the capture three times: the placeholder colour `0.086 0.086 0.090` must not appear in any of them.

  Then confirm nothing regressed for a first load: `bash tools/reset-library.sh` is not needed; simply scroll the Albums page fast (`.build/tools/kodadrive scroll 640 400 -900`) and capture. Cells that have never held an image still show the placeholder symbol, because `outgoing` is nil, which is correct.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "feat(ui): cross-fade artwork instead of blinking through the placeholder"
  ```

---

## Task 14: Motion, deliberately

**Files:**
- Modify: `Sources/KodaUI/Views/RootView.swift:32-92` (route transition, sheet, drawer, banners)
- Modify: `Sources/KodaUI/Views/Theme.swift` (delete `hoverFade` and `panelMove`)
- Modify: `Sources/KodaUI/Views/Chrome.swift`, `TopBarView.swift`, `AlbumGridView.swift`, `NowPlayingView.swift` (any remaining `Theme.hoverFade`)
- Modify: `Tests/KodaTests/ThemeTests.swift` (add the deprecation guard)
- Test: `Tests/KodaTests/ThemeTests.swift`, plus screenshots with Reduce Motion on and off

**Interfaces:**
- Consumes: `MotionPreference.shared`, `Theme.Motion.animation(for:)`, `Theme.Motion.slide(_:)`.
- Produces: `RootView` injects `MotionPreference.shared` and `WindowChrome.shared` as environment objects, so any view can observe a change to the accessibility setting.

**The motion budget.** Ten roles, no more. Route change 0.14s ease-out opacity only. Now playing in on a 0.42s / 0.90 spring from the bottom, out on a 0.28s / 1.00 spring, deliberately asymmetric because leaving should feel quicker than arriving. Queue drawer 0.34s / 0.88 spring from the trailing edge. Scan and error strips 0.20s ease-out. Hover 0.12s, press 0.10s, scrub chrome 0.12s. Artwork 0.28s. Ambient 0.50s. Nothing else animates, and no view is allowed to invent a curve: the lint already bans literal durations by banning everything raw, and `Theme.Motion` is the only table.

**Reduce Motion.** `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` removes hover, press and scrub-chrome animation entirely, turns every spring into a short ease-out, and replaces every `.move(edge:)` transition with a plain `.opacity`. Cross-fades and the ambient wash survive untouched: they do not travel, and the system guidance is to substitute a fade for movement, not to freeze the interface.

- [ ] **Step 1: Write the failing test**

  Add to `Tests/KodaTests/ThemeTests.swift`:

  ```swift
      @Test func slideTransitionsCollapseToFadesWhenMotionIsReduced() {
          // AnyTransition is not Equatable, so assert on the branch the caller takes by
          // proving both forms are reachable and distinct in description.
          let moving = String(describing: Theme.Motion.slide(.bottom, reduced: false))
          let still = String(describing: Theme.Motion.slide(.bottom, reduced: true))
          #expect(moving != still)
          #expect(still.lowercased().contains("opacity"))
      }

      @Test func deprecatedAnimationTokensAreGone() {
          // Views must reach Theme.Motion, never a loose constant. This test compiles only
          // while the tokens are absent, which is the point.
          let source = try! String(
              contentsOf: DesignTokenLint.root
                  .appendingPathComponent("Sources/KodaUI/Views/Theme.swift"),
              encoding: .utf8
          )
          #expect(!source.contains("static let hoverFade"))
          #expect(!source.contains("static let panelMove"))
      }

      @Test func noViewReferencesADeprecatedAnimationToken() {
          var offenders: [String] = []
          for file in DesignTokenLint.lintedFiles {
              guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
              if text.contains("Theme.hoverFade") || text.contains("Theme.panelMove") {
                  offenders.append(file.lastPathComponent)
              }
          }
          #expect(offenders.isEmpty, "still using a deprecated animation token: \(offenders)")
      }
  ```

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter Theme`
  Expected: FAIL on `deprecatedAnimationTokensAreGone` (`Theme.swift` still declares both) and on `noViewReferencesADeprecatedAnimationToken`, which names `AlbumGridView.swift`, `Chrome.swift`, `NowPlayingView.swift`, `RootView.swift` and `TopBarView.swift` depending on how much of the migration has landed.

- [ ] **Step 3: Write minimal implementation**

  In `RootView.swift`, inject the observables and animate the route:

  ```swift
  public struct RootView: View {
      @EnvironmentObject private var model: AppModel
      @StateObject private var nav = Navigator()
      @ObservedObject private var motion = MotionPreference.shared
      @ObservedObject private var chrome = WindowChrome.shared

      @State private var showNowPlaying = false
      @State private var showQueue = false
      @FocusState private var searchFocused: Bool
  ```

  ```swift
      public var body: some View {
          Group {
              if isFirstRun {
                  EmptyLibraryView()
              } else {
                  shell
              }
          }
          .frame(minWidth: Theme.minWindow.width, minHeight: Theme.minWindow.height)
          .background(Theme.canvas)
          .environmentObject(nav)
          .environmentObject(motion)
          .environmentObject(chrome)
          .background(findShortcut)
          .onReceive(NotificationCenter.default.publisher(for: .kodaFocusSearch)) { _ in
              searchFocused = true
          }
      }
  ```

  ```swift
      private var shell: some View {
          VStack(spacing: 0) {
              ZStack {
                  HStack(spacing: 0) {
                      SidebarView()
                          .background(Theme.sidebar)
                      Hairline(vertical: true)

                      VStack(spacing: 0) {
                          TopBarView(searchFocused: $searchFocused)
                          content
                              // A cross-fade, never a slide: a whole page of covers sliding
                              // sideways is the loudest thing the app could do, and this is
                              // a calm app.
                              .id(routeIdentity)
                              .transition(.opacity)
                              .animation(Theme.Motion.animation(for: .page), value: routeIdentity)
                      }
                      .frame(maxWidth: .infinity, maxHeight: .infinity)
                      .background(alignment: .top) { PageTint(key: pageTintKey) }
                      .background(Theme.canvas)

                      if showQueue {
                          QueuePanel { showQueue = false }
                              .transition(Theme.Motion.slide(.trailing))
                      }
                  }

                  if showNowPlaying {
                      NowPlayingView { showNowPlaying = false }
                          .transition(.asymmetric(
                              insertion: Theme.Motion.slide(.bottom),
                              removal: Theme.Motion.slide(.bottom)
                          ))
                  }
              }
              .animation(Theme.Motion.animation(for: .drawer), value: showQueue)
              .animation(Theme.Motion.animation(
                  for: showNowPlaying ? .sheetIn : .sheetOut), value: showNowPlaying)

              if let progress = model.scanProgress {
                  ScanProgressView(progress: progress)
                      .transition(Theme.Motion.slide(.bottom))
              }

              if let error = model.lastError {
                  ErrorBanner(message: error)
                      .transition(Theme.Motion.slide(.bottom))
              }

              TransportBar(showNowPlaying: $showNowPlaying, showQueue: $showQueue)
          }
          .animation(Theme.Motion.animation(for: .banner), value: model.scanProgress)
          .animation(Theme.Motion.animation(for: .banner), value: model.lastError)
      }

      /// What counts as "a different page" for the cross-fade. Search is one page however
      /// the query changes, otherwise every keystroke would fade the results in and out.
      private var routeIdentity: String {
          model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              ? String(describing: nav.route)
              : "search"
      }
  ```

  Delete these two lines from `Theme.swift`, with the `// MARK: - Deprecated` block around them:

  ```swift
      public static let hoverFade = Animation.easeOut(duration: 0.12)
      public static let panelMove = Animation.spring(response: 0.34, dampingFraction: 0.86)
  ```

  Then fix every remaining reference the compiler reports, replacing `Theme.hoverFade` with `Theme.Motion.animation(for: .hover)` and `Theme.panelMove` with the role the site actually wants.

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter Theme
  swift build 2>&1 | grep -cE "error: |warning: "
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  ```
  Then, motion on:
  ```bash
  .build/tools/kodadrive click 33 809 && bash tools/shot.sh 14-sheet-mid after
  .build/tools/kodadrive key 53 && bash tools/shot.sh 14-sheet-closed after
  ```
  Expected: `14-sheet-mid`, captured within about 150ms of the click, catches the now-playing screen part way up the window: `.build/tools/kodapix col docs/design/shots/after/14-sheet-mid.png 640 0.03` shows the sheet's top edge somewhere between y=100 and y=700, not at y=0.

  Then Reduce Motion:
  ```bash
  defaults write com.apple.universalaccess reduceMotion -bool true
  # the app observes the change live; no relaunch needed
  sleep 1
  .build/tools/kodadrive click 33 809 && bash tools/shot.sh 14-sheet-reduced after
  defaults write com.apple.universalaccess reduceMotion -bool false
  ```
  Expected: `14-sheet-reduced`, captured at the same delay, shows the sheet **already full height** and merely part way through fading in, because the transition is `.opacity` and the spring is a 0.16s ease-out. Confirm with `.build/tools/kodapix col docs/design/shots/after/14-sheet-reduced.png 640 0.03`: no sheet edge appears mid-window.

  Also check that a route change fades rather than slides: `.build/tools/kodadrive click 60 123 && bash tools/shot.sh 14-route after` captured immediately shows content at its final x positions with reduced opacity, never offset sideways.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "feat(ui): add a ten role motion table that honours Reduce Motion"
  ```

---

## Task 15: First run

**Files:**
- Modify: `Sources/KodaUI/Views/EmptyLibraryView.swift:1-61`
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove one entry)
- Test: screenshot after `tools/reset-library.sh`, plus the lint

**Interfaces:**
- Consumes: `Font.kodaIconSplash`, `Theme.Motion.animation(for: .hover)`, `AppModel.chooseFolder()`, `AppModel.addFolders(_:)` (added here).
- Produces: `AppModel.addFolders(_ urls: [URL]) async` — adds folders that arrived by any route other than the open panel, persists their bookmarks and scans them. `chooseFolder()` is refactored to call it.

**What is missing.** The first-run screen states what Koda is and offers one button, which is right, but three things are absent: the window has no way to accept a folder dragged onto it, which is the first thing anyone tries; the button gives no feedback while the open panel is coming up; and an error from a failed scan is shown in `Theme.warning` with no way to retry.

- [ ] **Step 1: Write the failing test**

  ```bash
  bash tools/reset-library.sh
  open -n "$PWD/build/Koda Music.app"      # no seed: this is genuinely first run
  sleep 5
  bash tools/shot.sh 15-first-run before
  ```
  Expected in the shot: the splash, the copy, one button, the format line. Dragging a folder onto it does nothing.

  Then remove `"EmptyLibraryView.swift"` from `DesignTokenLint.pending`.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter viewsCarryNoRawValues`
  Expected: FAIL listing `EmptyLibraryView.swift:14 raw font size`.

- [ ] **Step 3: Write minimal implementation**

  In `AppModel.swift`, split the folder-adding path out of `chooseFolder()` so a drop can use it. Replace the tail of `chooseFolder()` from `let picked = panel.urls` onwards with:

  ```swift
          let picked = panel.urls
          guard !picked.isEmpty else { return }
          await addFolders(picked)
      }

      /// Add folders that arrived by any route: the open panel, a drop on the window, or a
      /// future command line. Folders already in the library are ignored rather than
      /// rescanned, so dropping the same folder twice is harmless.
      public func addFolders(_ urls: [URL]) async {
          let directories = urls.filter { url in
              var isDirectory: ObjCBool = false
              let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
              return exists && isDirectory.boolValue
          }
          guard !directories.isEmpty else {
              lastError = "That is not a folder. Choose a folder of music."
              return
          }

          var folders = libraryFolders
          var added: [URL] = []
          for url in directories where !folders.contains(url) {
            folders.append(url)
            added.append(url)
          }
          guard !added.isEmpty else { return }

          libraryFolders = folders
          persistFolders(folders)
          startWatching()
          await runScan(folders: added)
      }
  ```

  Replace `EmptyLibraryView.swift`:

  ```swift
  import SwiftUI
  import UniformTypeIdentifiers

  /// First run: no folders configured yet. One thing to read, one thing to do, and the
  /// whole window is a drop target because dragging a folder in is what people try first.
  struct EmptyLibraryView: View {
      @EnvironmentObject private var model: AppModel
      @State private var choosing = false
      @State private var dropTargeted = false

      var body: some View {
          VStack(spacing: 0) {
              Spacer(minLength: 0)

              VStack(spacing: Theme.gapWide) {
                  Image(systemName: "waveform")
                      .font(.kodaIconSplash)
                      .foregroundStyle(Theme.accent)

                  VStack(spacing: Theme.gap) {
                      Text("Koda Music")
                          .font(.kodaDisplay)
                          .foregroundStyle(Theme.textPrimary)

                      Text("A local music player for your own files. Point Koda at a folder and it reads the tags, artwork and format of everything inside, then plays it back gaplessly at the original quality.")
                          .font(.kodaBody)
                          .foregroundStyle(Theme.textSecondary)
                          .multilineTextAlignment(.center)
                          .lineSpacing(3)
                          .frame(maxWidth: 460)
                  }

                  PillButton(title: choosing ? "Choosing…" : "Choose folder…",
                             symbol: "folder", prominent: true) {
                      guard !choosing else { return }
                      choosing = true
                      Task {
                          await model.chooseFolder()
                          choosing = false
                      }
                  }
                  .disabled(choosing)
                  .padding(.top, Theme.gapSmall)

                  Text("Or drag a folder anywhere onto this window")
                      .font(.kodaSmall)
                      .foregroundStyle(Theme.textTertiary)

                  Text("FLAC · ALAC · MP3 · AAC · WAV · AIFF")
                      .font(.kodaLabel)
                      .foregroundStyle(Theme.textTertiary)
                      .padding(.top, Theme.gapTight)

                  if let error = model.lastError {
                      VStack(spacing: Theme.gapTight) {
                          Text(error)
                              .font(.kodaSmall)
                              .foregroundStyle(Theme.warning)
                              .multilineTextAlignment(.center)
                              .frame(maxWidth: 460)
                          TextButton("Try again") {
                              Task { await model.chooseFolder() }
                          }
                      }
                      .padding(.top, Theme.gapTight)
                  }
              }

              Spacer(minLength: 0)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(.bottom, 60)
          .background(Theme.canvas)
          .overlay {
              if dropTargeted {
                  RoundedRectangle(cornerRadius: Theme.cornerLarge, style: .continuous)
                      .strokeBorder(Theme.accent, lineWidth: Theme.Border.strongWidth)
                      .padding(Theme.gapLarge)
                      .allowsHitTesting(false)
              }
          }
          .animation(Theme.Motion.animation(for: .hover), value: dropTargeted)
          .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
              Task { await accept(providers) }
              return true
          }
      }

      /// NSItemProvider hands back one URL per provider, asynchronously and out of order,
      /// so they are gathered before anything is added: adding them one at a time would
      /// start a scan per folder.
      private func accept(_ providers: [NSItemProvider]) async {
          var urls: [URL] = []
          for provider in providers {
              guard let url = await withCheckedContinuation({ (continuation: CheckedContinuation<URL?, Never>) in
                  _ = provider.loadObject(ofClass: URL.self) { url, _ in
                      continuation.resume(returning: url)
                  }
              }) else { continue }
              urls.append(url)
          }
          guard !urls.isEmpty else { return }
          await model.addFolders(urls)
      }
  }
  ```

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter viewsCarryNoRawValues
  bash build-app.sh
  bash tools/reset-library.sh
  open -n "$PWD/build/Koda Music.app"
  sleep 5
  bash tools/shot.sh 15-first-run after
  ```
  Expected: the same calm splash plus the line "Or drag a folder anywhere onto this window". Then drag `.fixtures/TestMusic` from Finder onto the window by hand and confirm: the accent border appears while the drag is over the window, the drop starts a scan, and the library appears. Capture the drop state as `15-first-run-drop` while the drag is held.

  Reset once more and confirm the button feedback: click Choose folder and capture within 200ms; the label reads "Choosing…" and the button is disabled.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI Tests docs/design/shots
  git commit -m "feat(ui): accept dropped folders and finish the first run screen"
  ```

---

## Task 16: Scanning with real progress

**Files:**
- Modify: `Sources/KodaCore/Contracts.swift:145-156`
- Modify: `Sources/KodaScanner/LibraryScanner.swift:84-95` and `:374-420`
- Modify: `Sources/KodaUI/Views/ScanProgressView.swift:1-94`
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove one entry)
- Create: test cases in `Tests/KodaTests/ScanProgressTests.swift`
- Test: `Tests/KodaTests/ScanProgressTests.swift`, plus a screenshot

**Interfaces:**
- Consumes: `ScanProgress`.
- Produces:
  - `ScanProgress.filesTotal: Int?` (new, defaults to nil, added as the **last** parameter of `init` so every existing labelled call site still compiles)
  - `ScanProgress.fraction: Double?` — completion 0...1, or nil when there is no usable total
  - `ScanProgress.summary: String` — the line the strip shows

**Why the total is knowable.** The walker streams: it enumerates and imports in one pass, so there is no count up front. But `loadPreviousStamps()` is already read at the top of `runScan`, and its count is exactly how many audio files the last scan saw. For every scan after the first, which is the common case and the one that runs at every launch, that is an accurate total. On a genuine first scan there is no previous table, `filesTotal` stays nil, and the bar stays indeterminate with the counts carrying the detail. No extra pass, no guessing.

- [ ] **Step 1: Write the failing test**

  Create `Tests/KodaTests/ScanProgressTests.swift`:

  ```swift
  import Testing
  @testable import KodaCore

  @Suite("Scan progress")
  struct ScanProgressTests {

      @Test func fractionIsNilWithoutATotal() {
          let progress = ScanProgress(filesSeen: 40, filesImported: 12)
          #expect(progress.filesTotal == nil)
          #expect(progress.fraction == nil)
      }

      @Test func fractionCountsFilesSeenAgainstTheTotal() {
          let progress = ScanProgress(filesSeen: 25, filesImported: 4, filesTotal: 100)
          #expect(progress.fraction == 0.25)
      }

      @Test func aLibraryThatGrewCannotReportMoreThanFinished() {
          // The total comes from the previous scan. Copy in a new album and filesSeen
          // overshoots it; a bar past 100% is worse than an honest indeterminate one.
          let progress = ScanProgress(filesSeen: 140, filesImported: 40, filesTotal: 100)
          #expect(progress.fraction == nil)
      }

      @Test func finishedIsAlwaysComplete() {
          let progress = ScanProgress(filesSeen: 90, filesImported: 90,
                                      finished: true, filesTotal: 100)
          #expect(progress.fraction == 1.0)
      }

      @Test func summaryReadsAsAustralianEnglishSentenceCase() {
          #expect(ScanProgress(filesSeen: 1, filesImported: 0).summary == "1 file found")
          #expect(ScanProgress(filesSeen: 1204, filesImported: 30, filesTotal: 3880).summary
                  == "1,204 of 3,880 files")
          #expect(ScanProgress(filesSeen: 12, filesImported: 3).summary
                  == "12 files found · 3 files imported")
      }
  }
  ```

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter "Scan progress"`
  Expected: FAIL to compile with `extra argument 'filesTotal' in call` and `value of type 'ScanProgress' has no member 'fraction'`.

- [ ] **Step 3: Write minimal implementation**

  In `Sources/KodaCore/Contracts.swift`, replace `ScanProgress`:

  ```swift
  public struct ScanProgress: Sendable, Equatable {
      public var filesSeen: Int
      public var filesImported: Int
      public var currentPath: String?
      public var finished: Bool
      /// How many audio files the previous scan saw, which is what this scan expects to
      /// walk. nil on a first scan, when there is nothing to compare against.
      public var filesTotal: Int?

      public init(filesSeen: Int = 0, filesImported: Int = 0,
                  currentPath: String? = nil, finished: Bool = false,
                  filesTotal: Int? = nil) {
          self.filesSeen = filesSeen; self.filesImported = filesImported
          self.currentPath = currentPath; self.finished = finished
          self.filesTotal = filesTotal
      }

      /// 0...1, or nil when the bar must stay indeterminate. A library that grew since the
      /// last scan overshoots its total, and a bar that reports 140% is worse than one that
      /// admits it does not know.
      public var fraction: Double? {
          if finished { return 1 }
          guard let filesTotal, filesTotal > 0, filesSeen <= filesTotal else { return nil }
          return Double(filesSeen) / Double(filesTotal)
      }

      /// The counts line under the headline.
      public var summary: String {
          if let filesTotal, filesTotal > 0, filesSeen <= filesTotal {
              return "\(filesSeen.formatted()) of \(filesTotal.formatted()) files"
          }
          var parts = ["\(filesSeen.formatted()) \(filesSeen == 1 ? "file" : "files") found"]
          if filesImported > 0 {
              parts.append("\(filesImported.formatted()) \(filesImported == 1 ? "file" : "files") imported")
          }
          return parts.joined(separator: " · ")
      }
  }
  ```

  In `LibraryScanner.swift`, teach the counters the total. In `ScanCounters` add:

  ```swift
      private var total: Int?

      func setTotal(_ value: Int) {
          lock.lock(); total = value > 0 ? value : nil; lock.unlock()
      }
  ```
  and use it in `snapshot(currentPath:)`:

  ```swift
      func snapshot(currentPath: String?) -> ScanProgress {
          lock.lock()
          defer { lock.unlock() }
          return ScanProgress(filesSeen: seen, filesImported: importedCount,
                              currentPath: currentPath, finished: false,
                              filesTotal: total)
      }
  ```

  In `runScan(folders:onProgress:)`, straight after `let previous = loadPreviousStamps()`:

  ```swift
          // The previous scan's stamp table is an exact count of the audio files this scan
          // expects to walk, so every rescan gets a determinate bar for nothing. A first
          // scan has no table and stays indeterminate.
          counts.setTotal(previous.count)
  ```
  Move the `let counts = ScanCounters()` line above `let previous = loadPreviousStamps()` if the compiler complains about ordering.

  Replace `ScanProgressView.swift`:

  ```swift
  import SwiftUI
  import KodaCore

  /// Slim strip above the transport bar, shown only while a scan is running.
  ///
  /// A rescan knows its total from the previous scan's file table, so it draws a real bar.
  /// A first scan has nothing to compare against and stays indeterminate, with the counts
  /// carrying the detail.
  struct ScanProgressView: View {
      let progress: ScanProgress

      private var headline: String {
          progress.finished ? "Library up to date" : "Scanning your library"
      }

      /// Shows the folder and file rather than the whole path, which is usually far too
      /// long for the space and least interesting at the front.
      private var currentName: String? {
          guard let path = progress.currentPath, !path.isEmpty else { return nil }
          return path.split(separator: "/").suffix(2).joined(separator: "/")
      }

      private var percentage: String? {
          guard let fraction = progress.fraction, !progress.finished else { return nil }
          return "\(Int((fraction * 100).rounded()))%"
      }

      var body: some View {
          VStack(spacing: 0) {
              HStack(spacing: Theme.gapMedium) {
                  if progress.finished {
                      Image(systemName: "checkmark.circle.fill")
                          .font(.kodaIcon)
                          .foregroundStyle(Theme.accent)
                          .frame(width: 14, height: 14)
                  } else if progress.fraction == nil {
                      ProgressView()
                          .progressViewStyle(.circular)
                          .controlSize(.small)
                          .scaleEffect(0.6)
                          .frame(width: 14, height: 14)
                  } else {
                      Image(systemName: "arrow.triangle.2.circlepath")
                          .font(.kodaIconMedium)
                          .foregroundStyle(Theme.textSecondary)
                          .frame(width: 14, height: 14)
                  }

                  Text(headline)
                      .font(.kodaMedium)
                      .foregroundStyle(Theme.textPrimary)

                  Text(progress.summary)
                      .font(.kodaSmall)
                      .foregroundStyle(Theme.textTertiary)
                      .monospacedDigit()

                  if let currentName {
                      Text(currentName)
                          .font(.kodaSmall)
                          .foregroundStyle(Theme.textTertiary.opacity(0.8))
                          .lineLimit(1)
                          .truncationMode(.middle)
                  }

                  Spacer(minLength: Theme.gap)

                  if let percentage {
                      Text(percentage)
                          .font(.kodaNumericSmall)
                          .foregroundStyle(Theme.textSecondary)
                  }
              }
              .padding(.horizontal, Theme.gutter)
              .frame(height: 34)

              // Only drawn when the figure is real. An animated indeterminate bar in a calm
              // app is decoration; the spinner already says "working".
              if let fraction = progress.fraction {
                  GeometryReader { geo in
                      ZStack(alignment: .leading) {
                          Rectangle().fill(Theme.groove)
                          Rectangle()
                              .fill(Theme.accent)
                              .frame(width: geo.size.width * fraction)
                      }
                  }
                  .frame(height: 2)
                  .animation(Theme.Motion.animation(for: .banner), value: fraction)
              }
          }
          .frame(maxWidth: .infinity)
          .background(Theme.elevated)
          .overlay(alignment: .top) { Hairline() }
      }
  }

  /// Error strip. `lastError` is owned by the model, so this only reports it.
  struct ErrorBanner: View {
      let message: String
      var action: (title: String, run: () -> Void)?

      var body: some View {
          HStack(spacing: Theme.gap) {
              Image(systemName: "exclamationmark.triangle.fill")
                  .font(.kodaIconMedium)
                  .foregroundStyle(Theme.warning)
              Text(message)
                  .font(.kodaSmall)
                  .foregroundStyle(Theme.textPrimary)
                  .lineLimit(2)
              Spacer(minLength: 0)
              if let action {
                  TextButton(action.title, action: action.run)
              }
          }
          .padding(.horizontal, Theme.gutter)
          .frame(minHeight: 32)
          .frame(maxWidth: .infinity)
          .background(Theme.warning.opacity(0.10))
          .overlay(alignment: .top) { Hairline() }
      }
  }
  ```

  Remove `"ScanProgressView.swift"` from `DesignTokenLint.pending`.

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter "Scan progress"
  swift test --filter viewsCarryNoRawValues
  swift build 2>&1 | grep -cE "error: |warning: "
  bash build-app.sh && pkill -x Koda; sleep 1
  # first scan: indeterminate
  bash tools/reset-library.sh
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 2 && bash tools/shot.sh 16-scan-first after
  sleep 8
  # second scan: determinate, because the stamp table now exists
  pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 2 && bash tools/shot.sh 16-scan-rescan after
  ```
  Expected:
  1. `16-scan-first` shows a spinner and "N files found", no bar and no percentage.
  2. `16-scan-rescan` shows "1,204 of 3,880 files" style copy, a percentage on the right and a 2pt accent bar under the strip. `.build/tools/kodapix row docs/design/shots/after/16-scan-rescan.png 777 0.05` prints one edge, where the bar's filled part ends.
  3. Both strips are 34pt tall plus the 2pt bar, and the transport bar below them has not moved by more than 2pt.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources Tests docs/design/shots
  git commit -m "feat(scanner): report a real total so a rescan shows determinate progress"
  ```

---

## Task 17: A missing file, and a library on a disconnected drive

**Files:**
- Modify: `Sources/KodaScanner/FileStamping.swift:89` (make `kodaVolumeIsMounted` public)
- Modify: `Sources/KodaUI/AppModel.swift` (published state and the two detections)
- Modify: `Sources/KodaUI/Views/TrackListView.swift:153-220` (unavailable row state)
- Modify: `Sources/KodaUI/Views/RootView.swift` (the offline banner)
- Test: `Tests/KodaTests/ScanProgressTests.swift` gains a suite, plus screenshots

**Interfaces:**
- Consumes: `kodaVolumeIsMounted(_:)`, `Theme.warning`, `Font.kodaIconSmall`, `ErrorBanner(message:action:)` from Task 16.
- Produces:
  - `AppModel.unavailableTrackIDs: Set<Int64>` (published, `private(set)`)
  - `AppModel.offlineFolders: [URL]` (published, `private(set)`)
  - `AppModel.checkFolderAvailability()` — refreshes `offlineFolders`; called on bootstrap, before every scan and when the app is reactivated
  - `TrackRow(number:track:columns:isCurrent:isPlaying:isUnavailable:play:)` — one new parameter, defaulting to `false`

**The two states.** A track whose file has vanished currently produces a generic banner, "Could not play X: The file couldn't be opened because it doesn't exist", and the row carries on looking perfectly playable. A library on an unplugged drive is handled correctly underneath, because the scanner refuses to delete anything when the volume is missing, but the interface says nothing at all: the user sees their whole library apparently intact and every track failing.

- [ ] **Step 1: Write the failing test**

  Add to `Tests/KodaTests/ScanProgressTests.swift`:

  ```swift
  import Foundation

  @Suite("Availability")
  struct AvailabilityTests {

      @Test func aMountedPathReportsMounted() {
          #expect(kodaVolumeIsMounted(URL(fileURLWithPath: NSHomeDirectory())))
      }

      @Test func aPathOnNoVolumeReportsUnmounted() {
          // /Volumes/<random> cannot be resolved by statfs, which is exactly the case that
          // must not be mistaken for "the files were deleted".
          let absent = URL(fileURLWithPath: "/Volumes/KodaNoSuchVolume-\(UUID().uuidString)")
          #expect(!kodaVolumeIsMounted(absent))
      }
  }
  ```
  Add `import KodaScanner` at the top of the file.

  Then reproduce the missing-file state by hand:
  ```bash
  cp -R .fixtures/TestMusic .fixtures/Scratch
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/Scratch" "build/Koda Music.app"
  sleep 8
  rm -rf ".fixtures/Scratch/Aviare"
  .build/tools/kodadrive click 60 183      # Tracks
  .build/tools/kodadrive click 400 131     # a track from the deleted album
  sleep 1
  bash tools/shot.sh 17-missing-file before
  ```
  Expected: a warning strip with a system error message, and the row itself unchanged.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter Availability`
  Expected: FAIL to compile with `cannot find 'kodaVolumeIsMounted' in scope`, because it is internal to `KodaScanner`.

- [ ] **Step 3: Write minimal implementation**

  In `Sources/KodaScanner/FileStamping.swift`, make the check public. It is already the app's one answer to "is this disc here", and AppModel must not invent a second one:

  ```swift
  public func kodaVolumeIsMounted(_ url: URL) -> Bool {
  ```

  In `AppModel.swift`, add the published state beside `lastError`:

  ```swift
      /// Tracks whose files could not be opened. Rows draw themselves as unavailable rather
      /// than looking playable and failing again on every click.
      @Published public private(set) var unavailableTrackIDs: Set<Int64> = []
      /// Library folders whose volume is not mounted. The scanner already refuses to delete
      /// anything in this case; this is what tells the user why nothing works.
      @Published public private(set) var offlineFolders: [URL] = []
  ```

  Mark a track unavailable where the load already fails. In `startCurrent(at:)`, inside the `catch`, before `report(error, doing:)`:

  ```swift
          } catch {
              // A missing file and a broken file are different problems with different
              // answers, so they get different words.
              if !FileManager.default.fileExists(atPath: track.url.path) {
                  unavailableTrackIDs.insert(track.id)
                  lastError = kodaVolumeIsMounted(track.url)
                      ? "“\(track.title)” is missing. The file has been moved or deleted."
                      : "“\(track.title)” is on a drive that is not connected."
              } else {
                  report(error, doing: "play “\(track.title)”")
              }
  ```
  and leave the rest of the `catch` body as it is.

  Clear the set whenever the library is reloaded, at the end of the `.success` branch of `reloadLibrary()`:

  ```swift
              unavailableTrackIDs = []
  ```

  Add the availability check and call it from `bootstrap()` (just after `libraryFolders = resolveBookmarkedFolders()`), from the top of `runScan(folders:)`, and on reactivation:

  ```swift
      /// Which library folders are on a volume that is not mounted right now.
      public func checkFolderAvailability() {
          offlineFolders = libraryFolders.filter { !kodaVolumeIsMounted($0) }
      }
  ```
  and in `bootstrap()`, beside the terminate observer:

  ```swift
          NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
              .sink { [weak self] _ in
                  MainActor.assumeIsolated { self?.checkFolderAvailability() }
              }
              .store(in: &cancellables)
  ```

  In `TrackListView.swift`, add the row state. `TrackRows` passes it down:

  ```swift
                  TrackRow(
                      number: numbersFromTags ? (track.trackNumber ?? index + 1) : index + 1,
                      track: track,
                      columns: columns,
                      isCurrent: model.currentTrack?.id == track.id,
                      isPlaying: model.playbackState == .playing,
                      isUnavailable: model.unavailableTrackIDs.contains(track.id)
                  ) {
                      model.play(track, in: tracks)
                  }
  ```
  and `TrackRow` gains the parameter and draws it:

  ```swift
  struct TrackRow: View {
      let number: Int
      let track: Track
      let columns: TrackColumns
      let isCurrent: Bool
      let isPlaying: Bool
      var isUnavailable: Bool = false
      let play: () -> Void

      @State private var hover = false

      private var titleColour: Color {
          if isUnavailable { return Theme.textTertiary }
          return isCurrent ? Theme.accent : Theme.textPrimary
      }
  ```
  with the glyph slot preferring the warning, because a row that cannot play must say so before it says anything else:

  ```swift
                  ZStack {
                      if isUnavailable {
                          Image(systemName: "exclamationmark.triangle.fill")
                              .font(.kodaIconSmall)
                              .foregroundStyle(Theme.warning)
                      } else if hover {
                          Image(systemName: "play.fill")
                              .font(.kodaIconSmall)
                              .foregroundStyle(Theme.textPrimary)
                      } else if isCurrent {
                          Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                              .font(.kodaIconSmall)
                              .foregroundStyle(Theme.accent)
                      }
                  }
                  .frame(width: Theme.glyphSlotWidth, height: Theme.glyphSlotWidth)
  ```
  and the row help text:
  ```swift
          .help(isUnavailable ? "This file is missing" : "")
  ```

  In `RootView.shell`, put the offline banner above the error banner, because it explains the errors:

  ```swift
              if !model.offlineFolders.isEmpty {
                  ErrorBanner(
                      message: model.offlineFolders.count == 1
                          ? "The drive holding \(model.offlineFolders[0].lastPathComponent) is not connected. Your library is unchanged."
                          : "\(model.offlineFolders.count) of your music folders are on drives that are not connected. Your library is unchanged.",
                      action: ("Check again", { model.checkFolderAvailability() })
                  )
                  .transition(Theme.Motion.slide(.bottom))
              }
  ```
  and add `.animation(Theme.Motion.animation(for: .banner), value: model.offlineFolders)` beside the other two.

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test --filter Availability
  swift build 2>&1 | grep -cE "error: |warning: "
  bash build-app.sh && pkill -x Koda; sleep 1
  rm -rf .fixtures/Scratch && cp -R .fixtures/TestMusic .fixtures/Scratch
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/Scratch" "build/Koda Music.app"
  sleep 8
  rm -rf ".fixtures/Scratch/Aviare"
  .build/tools/kodadrive click 60 183
  .build/tools/kodadrive click 400 131
  sleep 1
  bash tools/shot.sh 17-missing-file after
  ```
  Expected: the strip reads `“Nightform” is missing. The file has been moved or deleted.` and the row shows an orange warning triangle in the glyph slot with its title in `textTertiary`. Playback has moved on to the next playable track rather than stopping.

  Then the offline case. Make a disk image so a volume can honestly be ejected:
  ```bash
  hdiutil create -size 200m -fs APFS -volname KodaTest .fixtures/KodaTest.dmg
  hdiutil attach .fixtures/KodaTest.dmg
  cp -R .fixtures/TestMusic/* /Volumes/KodaTest/
  pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="/Volumes/KodaTest" "build/Koda Music.app"
  sleep 10
  hdiutil detach /Volumes/KodaTest
  sleep 2
  # bring the app forward so didBecomeActive fires
  .build/tools/kodadrive click 640 400
  sleep 1
  bash tools/shot.sh 17-offline-volume after
  ```
  Expected: the banner reads `The drive holding KodaTest is not connected. Your library is unchanged.` with a "Check again" action, the album and artist lists are still fully populated, and nothing has been deleted. Reattach the image, click Check again, and the banner goes away.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources Tests docs/design/shots
  git commit -m "feat(ui): say when a file is missing and when a drive is not connected"
  ```

---

## Task 18: Very long titles, everywhere

**Files:**
- Modify: `Sources/KodaUI/Views/AlbumDetailView.swift:110-125` (title and artist)
- Modify: `Sources/KodaUI/Views/ArtistListView.swift:159-173` (artist name)
- Modify: `Sources/KodaUI/Views/TrackListView.swift:187-211` (title and column text)
- Modify: `Sources/KodaUI/Views/TransportBar.swift:77-88` (the corner)
- Modify: `Sources/KodaUI/Views/SidebarView.swift:136-158` (playlist rows)
- Modify: `Sources/KodaUI/Views/Chrome.swift:9-24` (page header)
- Test: screenshots of six views against the edge-case fixture

**Interfaces:**
- Consumes: the edge-case album from `tools/make-test-library.sh --edge-cases`: an 80 character album title, a 62 character artist name and an 88 character track title.
- Produces: nothing new. Every text that can overflow gains `lineLimit`, `truncationMode(.tail)` and, where the type is display sized, `minimumScaleFactor`.

**Why this needs its own task.** Long names do not fail loudly. They push a Spacer out of existence, wrap a heading onto three lines and shove a Play button off the bottom of the header, or silently clip mid-glyph with no ellipsis so the reader cannot tell there is more. The fixture library now contains one album designed to trigger all of it, so this is checked by looking rather than by hoping.

- [ ] **Step 1: Write the failing test**

  ```bash
  bash tools/make-test-library.sh .fixtures/TestMusic --edge-cases
  bash tools/reset-library.sh
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 10
  .build/tools/kodadrive click 60 123
  bash tools/shot.sh 18-albums before
  # open the long album, the long artist, the tracks list and search
  .build/tools/kodadrive click 250 200
  bash tools/shot.sh 18-album-detail before
  .build/tools/kodadrive click 60 153 && .build/tools/kodadrive click 250 200
  bash tools/shot.sh 18-artist-detail before
  .build/tools/kodadrive click 60 183
  bash tools/shot.sh 18-tracks before
  .build/tools/kodadrive click 380 26 && .build/tools/kodadrive type "Somerville"
  bash tools/shot.sh 18-search before
  ```
  Expected: at least one of these shows a heading on three lines, a Play button pushed out of the header, or text clipped without an ellipsis.

- [ ] **Step 2: Run test to verify it fails**

  Run: the captures above, then inspect each PNG.
  Expected: FAIL. Record which views break and how. The known ones from reading the source: `AlbumDetailView` allows the display title two lines with no scale factor, so an 80 character title at 28pt wraps twice and the header grows; `ArtistDetailView` has the same; the page header in `Chrome.swift` gives the title no `lineLimit` at all, so a long search query heading pushes its count off the row.

- [ ] **Step 3: Write minimal implementation**

  `Chrome.swift`, `ContentHeader`:

  ```swift
              Text(title)
                  .font(.kodaHeading)
                  .foregroundStyle(Theme.textPrimary)
                  .lineLimit(1)
                  .truncationMode(.tail)
                  .layoutPriority(1)
              if let subtitle, !subtitle.isEmpty {
                  Text(subtitle)
                      .font(.kodaSmall)
                      .foregroundStyle(Theme.textTertiary)
                      .lineLimit(1)
                      .fixedSize(horizontal: true, vertical: false)
              }
  ```
  The count keeps its intrinsic width and the title gives way, because "Results for a very long query" truncated is still readable, where "3 albu…" is not.

  `AlbumDetailView.swift` header:

  ```swift
                  Text(album.title)
                      .font(.kodaDisplay)
                      .foregroundStyle(Theme.textPrimary)
                      .lineLimit(2)
                      .minimumScaleFactor(0.6)
                      .truncationMode(.tail)
                      .help(album.title)

                  Button { goToArtist() } label: {
                      Text(album.artist)
                          .font(.kodaTitle)
                          .foregroundStyle(Theme.textSecondary)
                          .lineLimit(1)
                          .truncationMode(.tail)
                          .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .help(album.artist)
  ```
  and give the text column a ceiling so it can never crowd the trailing space:
  ```swift
              VStack(alignment: .leading, spacing: Theme.gapSmall + Theme.gapSmall) {
                  // ... unchanged children ...
              }
              .frame(maxWidth: 620, alignment: .leading)
  ```

  `ArtistListView.swift`, `ArtistDetailView.header`:

  ```swift
                  Text(artist.name)
                      .font(.kodaDisplay)
                      .foregroundStyle(Theme.textPrimary)
                      .lineLimit(2)
                      .minimumScaleFactor(0.6)
                      .truncationMode(.tail)
                      .help(artist.name)
  ```
  with the same `.frame(maxWidth: 620, alignment: .leading)` on its `VStack`.

  `TrackListView.swift`, `TrackRow`:

  ```swift
              Text(track.title)
                  .font(.kodaBody)
                  .foregroundStyle(titleColour)
                  .lineLimit(1)
                  .truncationMode(.tail)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .help(track.title)
  ```
  and `.truncationMode(.tail)` on the artist and album columns.

  `TransportBar.swift`, `nowPlayingCorner`:

  ```swift
              VStack(alignment: .leading, spacing: Theme.gapHair) {
                  Text(track?.title ?? "Nothing playing")
                      .font(.kodaMedium)
                      .foregroundStyle(track == nil ? Theme.textTertiary : Theme.textPrimary)
                      .lineLimit(1)
                      .truncationMode(.tail)
                  if let track {
                      Text(track.artist)
                          .font(.kodaSmall)
                          .foregroundStyle(Theme.textSecondary)
                          .lineLimit(1)
                          .truncationMode(.tail)
                  }
              }
              .help(track.map { "\($0.title) · \($0.artist)" } ?? "")
  ```

  `SidebarView.swift`, `PlaylistRow`: add `.truncationMode(.tail)` beside the existing `.lineLimit(1)`.

- [ ] **Step 4: Run test to verify it passes**

  Retake all five shots into `after/` with the same commands, and check each against this list:
  1. **Albums grid**: the long title truncates on one line with a visible ellipsis; the card's caption block is still exactly 34pt, so the second grid row starts at the same y as its neighbours. Confirm with `.build/tools/kodapix col docs/design/shots/after/18-albums.png 250 0.05` against the same scan on x=460.
  2. **Album detail**: the title is at most two lines, the Play and Shuffle buttons are fully inside the window, and the cover is still 196pt at the same x. Confirm the buttons with `.build/tools/kodapix row docs/design/shots/after/18-album-detail.png 237 0.05`, which must show the same button edges as a short-titled album at the same y within 4pt.
  3. **Artist detail**: same, with the 76pt avatar unmoved.
  4. **Tracks**: the long title ends in an ellipsis and the ARTIST, ALBUM and TIME columns are at exactly the same x as on every other row.
  5. **Search**: the heading `Results for “Somerville”` truncates before the count, and the count is fully visible.
  6. **Transport bar**: the long title truncates inside the 260pt corner and the transport controls are still centred in the window, within 2pt of where they were with a short title.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/KodaUI docs/design/shots
  git commit -m "fix(ui): truncate long titles and names in every view that shows one"
  ```

---

## Task 19: Window behaviour

**Files:**
- Modify: `Sources/Koda/KodaApp.swift:20-39`
- Modify: `Sources/Koda/KodaLaunchDelegate.swift:36-46`
- Modify: `Sources/KodaUI/Views/RootView.swift:32-92` (compact layout)
- Modify: `Sources/KodaUI/Views/SidebarView.swift:38-96` (compact mode, full-screen inset)
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (remove the last entry)
- Test: `Tests/KodaTests/ThemeTests.swift` plus screenshots at three window sizes

**Interfaces:**
- Consumes: `Theme.minWindow`, `.defaultWindow`, `.compactThreshold`, `.compactSidebarWidth`, `.compactSidebarRowHeight`, `WindowChrome.shared.topInset`.
- Produces: `SidebarView(playlists:compact:)` with `compact: Bool = false`.

**What is decided.**
- **Minimum size 900 x 620.** Today three different numbers are in force: `RootView` says 900 x 560, `KodaApp` says 960 x 620 and `KodaLaunchDelegate` says 960 x 620. One number, in `Theme.minWindow`, used by all three. At 900pt wide with the compact sidebar the grid still gives four columns of 183pt.
- **Default size 1280 x 840**, unchanged, and only applied on first launch.
- **Narrow: below 1040pt the sidebar collapses to 56pt of icons.** It does not disappear: this app has four destinations and hiding them behind a toggle to save 104pt is a worse trade than shrinking them. Column count stays governed by `Theme.gridColumnCount`, which already clamps to 4...6.
- **Full screen** removes the traffic lights, so the sidebar's 78pt top clearance drops to 20pt. Without that the wordmark floats in the middle of nothing.
- **Frame restore** is SwiftUI's, through the `WindowGroup(id: "main")` autosave name; `setFrameAutosaveName` by hand is overridden and does nothing. What is added is recovery: a frame restored from a screen that is no longer attached is re-centred rather than opening off-screen.

- [ ] **Step 1: Write the failing test**

  Add to `Tests/KodaTests/ThemeTests.swift`:

  ```swift
      @Test func oneMinimumSizeIsDeclaredInOnePlace() {
          // Three files used to carry three different minimums. Prove they all read the
          // token now, by proving none of them writes a size of its own.
          let files = ["Sources/Koda/KodaApp.swift",
                       "Sources/Koda/KodaLaunchDelegate.swift",
                       "Sources/KodaUI/Views/RootView.swift"]
          for file in files {
              let text = try! String(
                  contentsOf: DesignTokenLint.root.appendingPathComponent(file), encoding: .utf8)
              #expect(!text.contains("960"), "\(file) still hard codes a window size")
              #expect(!text.contains("minHeight: 560"), "\(file) still hard codes a window size")
          }
      }
  ```

  And capture the narrow layout as it stands:
  ```bash
  bash tools/shot.sh 19-narrow before 960 620
  ```
  Expected: the 160pt sidebar eats a sixth of the window and the grid is cramped.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter oneMinimumSizeIsDeclaredInOnePlace`
  Expected: FAIL with `Sources/Koda/KodaApp.swift still hard codes a window size`.

  Also run: `swift test --filter viewsCarryNoRawValues` after removing `"KodaLaunchDelegate.swift"` from `DesignTokenLint.pending`.
  Expected: FAIL with `KodaLaunchDelegate.swift:40 raw NSColor`.

- [ ] **Step 3: Write minimal implementation**

  `KodaApp.swift`:

  ```swift
          WindowGroup(id: "main") {
              RootView()
                  .environmentObject(model)
                  .frame(minWidth: Theme.minWindow.width, minHeight: Theme.minWindow.height)
                  // Content has to reach under the hidden title bar or there is a ~28pt
                  // dead strip along the top of the window.
                  .ignoresSafeArea(.container, edges: .top)
                  .preferredColorScheme(.dark)
                  .background(WindowConfigurator(configure: KodaLaunchDelegate.configure))
                  .task {
                      menu.follow(model)
                      PlaybackKeyMonitor.shared.install(model: model)
                      await model.bootstrap()
                  }
          }
          .windowStyle(.hiddenTitleBar)
          .windowResizability(.contentMinSize)
          .defaultSize(width: Theme.defaultWindow.width, height: Theme.defaultWindow.height)
          .commands { KodaCommands(model: model, menu: menu) }
  ```
  Add `import KodaUI` if it is not already imported (it is, at line 5).

  `KodaLaunchDelegate.swift`:

  ```swift
      /// Applied to the main window as soon as SwiftUI has one. Idempotent: it is called
      /// again on every view update.
      static func configure(_ window: NSWindow) {
          window.minSize = NSSize(width: Theme.minWindow.width, height: Theme.minWindow.height)
          window.backgroundColor = NSColor(Theme.canvas)
          window.titlebarAppearsTransparent = true
          window.titleVisibility = .hidden
          window.isMovableByWindowBackground = true
          window.tabbingMode = .disallowed
          if window.title != "Koda Music" { window.title = "Koda Music" }

          // SwiftUI restores the previous frame from the scene's autosave name. If that
          // frame came from a display that is no longer attached, the window opens where
          // nobody can reach it, so anything with almost nothing on screen is re-centred.
          guard let screen = window.screen ?? NSScreen.main else { return }
          let onScreen = window.frame.intersection(screen.visibleFrame)
          if onScreen.width < 200 || onScreen.height < 120 {
              let visible = screen.visibleFrame
              let size = NSSize(width: min(Theme.defaultWindow.width, visible.width),
                                height: min(Theme.defaultWindow.height, visible.height))
              window.setFrame(NSRect(x: visible.midX - size.width / 2,
                                     y: visible.midY - size.height / 2,
                                     width: size.width, height: size.height),
                              display: true)
          }
      }
  ```
  Add `import KodaUI` at the top of the file.

  `SidebarView.swift` gains compact mode:

  ```swift
  struct SidebarView: View {
      @EnvironmentObject private var model: AppModel
      @EnvironmentObject private var nav: Navigator
      @ObservedObject private var chrome = WindowChrome.shared

      var playlists: [SidebarPlaylist] = []
      /// Icons only. Four destinations do not deserve a disclosure toggle, but they do not
      /// need 160pt of a 960pt window either.
      var compact: Bool = false
  ```
  ```swift
      var body: some View {
          VStack(alignment: .leading, spacing: 0) {
              // Clearance for the traffic lights of the hidden title bar. In full screen
              // there are none to clear.
              Color.clear.frame(height: chrome.topInset - (compact ? 12 : 34))

              if compact {
                  Image(systemName: "waveform")
                      .font(.kodaIconLarge)
                      .foregroundStyle(Theme.accent)
                      .frame(width: Theme.compactSidebarWidth, height: 24)
                      .padding(.bottom, Theme.gapMedium)
                      .help("Koda Music")
              } else {
                  Text("Koda")
                      .font(.kodaWordmark)
                      .foregroundStyle(Theme.textPrimary)
                      .padding(.horizontal, 16)
                      .padding(.bottom, Theme.gapMedium)
              }

              ForEach(items, id: \.title) { item in
                  SidebarRow(
                      title: item.title,
                      icon: item.icon,
                      selected: !searching && nav.section == item.route,
                      compact: compact
                  ) {
                      // Choosing a section leaves search, otherwise the row would light up
                      // over a page the user cannot see.
                      model.searchQuery = ""
                      nav.go(item.route)
                  }
              }

              if searching {
                  SidebarRow(title: "Search", icon: "magnifyingglass",
                             selected: true, compact: compact) {
                      NotificationCenter.default.post(name: .kodaFocusSearch, object: nil)
                  }
              }

              if !playlists.isEmpty && !compact {
                  // ... the playlists section, unchanged ...
              }

              Spacer(minLength: Theme.gapWide)

              SidebarFooter(compact: compact)
          }
          .frame(width: compact ? Theme.compactSidebarWidth : Theme.sidebarWidth, alignment: .leading)
          .frame(maxHeight: .infinity)
      }
  ```
  `SidebarRow` gains `var compact: Bool = false` and:

  ```swift
      var body: some View {
          Button(action: action) {
              HStack(spacing: 9) {
                  Image(systemName: icon)
                      .font(.kodaIcon)
                      .frame(width: 16)
                  if !compact {
                      Text(title).font(.kodaMedium)
                      Spacer(minLength: 0)
                  }
              }
              .foregroundStyle(selected || hover ? Theme.textPrimary : Theme.textSecondary)
              .padding(.horizontal, compact ? 0 : 16)
              .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
              .frame(height: compact ? Theme.compactSidebarRowHeight : Theme.sidebarRowHeight)
              .background(alignment: .leading) {
                  if selected {
                      HStack(spacing: 0) {
                          Rectangle().fill(Theme.accent).frame(width: 2)
                          Rectangle().fill(Theme.selectionWash)
                      }
                  } else if hover {
                      Rectangle().fill(Theme.rowHover)
                  }
              }
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .onHover { hover = $0 }
          .help(compact ? title : "")
      }
  ```
  `SidebarFooter` gains `let compact: Bool` and, when compact, drops the "Add folder…" label to a bare `plus` icon button in a `VStack` with the rescan button.

  `RootView.shell` measures the window and passes it down:

  ```swift
      private var shell: some View {
          GeometryReader { geo in
              let compact = geo.size.width < Theme.compactThreshold
              VStack(spacing: 0) {
                  ZStack {
                      HStack(spacing: 0) {
                          SidebarView(compact: compact)
                              .background(Theme.sidebar)
                          Hairline(vertical: true)
                          // ... the content column, queue panel and now playing exactly as
                          // they are after Task 14 ...
                      }
                      // ... unchanged ...
                  }
                  // ... banners and transport bar, unchanged ...
              }
              .frame(width: geo.size.width, height: geo.size.height)
          }
      }
  ```

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test
  swift build 2>&1 | grep -cE "error: |warning: "
  bash build-app.sh && pkill -x Koda; sleep 1
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 6
  bash tools/shot.sh 19-default after 1280 840
  bash tools/shot.sh 19-narrow after 960 620
  bash tools/shot.sh 19-minimum after 900 620
  ```
  Expected:
  1. Every test passes and the build prints `0`.
  2. `19-default`: the sidebar is 160pt with labels. `.build/tools/kodapix row docs/design/shots/after/19-default.png 400 0.02` shows the divider at x=160.
  3. `19-narrow`: the sidebar is 56pt, icons only, centred, with tooltips. The divider is at x=56 and the grid shows four columns.
  4. `19-minimum`: the window resizes to exactly 900x620 and refuses to go smaller. Confirm: `.build/tools/kodawin set 340 90 700 400 && .build/tools/kodawin bounds` prints `340 90 900 620`.
  5. Full screen: press the green button by hand, or `.build/tools/kodadrive click 54 14`, and capture. The sidebar's first row sits about 58pt higher than in a windowed shot, because the traffic-light clearance dropped from 78pt to 20pt.
  6. Frame restore: resize to 1100x700, move the window, quit with ⌘Q, relaunch, and confirm the window returns to the same frame within 2pt (`.build/tools/kodawin bounds` before and after).
  7. Off-screen recovery: `defaults write co.sistercreatives.koda "NSWindow Frame main-AppWindow-1" "8000 8000 1280 840"`, relaunch, and confirm the window opens centred on the main screen instead of nowhere.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources Tests docs/design/shots
  git commit -m "feat(ui): one window minimum, a compact sidebar and off-screen frame recovery"
  ```

---

## Task 20: Close the loop

**Files:**
- Modify: `Tests/KodaTests/DesignTokenLintTests.swift` (assert `pending` is empty)
- Create: `docs/design/design-system.md`
- Test: `swift test`, plus the full screenshot sweep

**Interfaces:**
- Consumes: everything above.
- Produces: `docs/design/design-system.md`, and a complete `docs/design/shots/after/` set matching `before/`.

- [ ] **Step 1: Write the failing test**

  In `Tests/KodaTests/DesignTokenLintTests.swift`, change the third test so the allowlist can never come back:

  ```swift
      @Test func nothingIsPending() {
          #expect(DesignTokenLint.pending.isEmpty,
                  "files still exempt from the design system: \(DesignTokenLint.pending.sorted())")
      }
  ```
  and delete `pendingListShrinksToNothing`.

- [ ] **Step 2: Run test to verify it fails**

  Run: `swift test --filter nothingIsPending`
  Expected: PASS if Tasks 5 through 19 each removed their entry, and FAIL naming exactly which files were skipped if not. If it fails, finish those files before continuing; the point of this step is that the plan cannot be declared done with a hole in it.

- [ ] **Step 3: Write minimal implementation**

  Empty `pending` (it should already be empty) and write `docs/design/design-system.md`:

  ```markdown
  # Koda design system

  Every value below lives in `Sources/KodaUI/Views/Theme.swift`. Nothing in `Views/` or in
  the `Koda` target may write a colour, font size, shadow, corner radius or hex literal of
  its own: `Tests/KodaTests/DesignTokenLintTests.swift` fails the build if it does. The two
  exceptions are `Theme.swift` itself and `Identity.swift`, which derive an artist's colour
  from their name.

  ## Surfaces
  | Token | Value | Used for |
  |---|---|---|
  | `canvas` | #0A0A0A | window ground, content area, sidebar, transport bar |
  | `elevated` | #161617 | artwork wells, chips, the scan strip |
  | `elevatedHigh` | #1D1D1F | panels floating over content |
  | `hairline` | white 7% | every rule and border |
  | `rowHover` | white 4.5% | a row under the pointer |
  | `control` / `controlHover` | white 7% / 12% | secondary buttons and fields |
  | `scrim` | black 38% | over artwork that has a glyph on it |

  ## Text
  `textPrimary` white 96%, `textSecondary` white 60%, `textTertiary` white 42%,
  `textOnPrimaryFill` black.

  ## Accent
  One: `accent` #59DEFA. `accentSoft` is the same at 16%. `warning` #FA8C6B is the only
  other hue, and it appears in exactly two places: the error strip and an unavailable row.

  ## Space
  2, 4, 6, 10, 14, 18, 24, 34. Page gutter 20. Nothing between the steps.

  ## Type
  | Role | Size / weight | Used for |
  |---|---|---|
  | `kodaLabel` | 10 semibold | all-caps section labels |
  | `kodaCaption` | 10 regular | counts under a card |
  | `kodaSmall` | 11 regular | secondary text |
  | `kodaBody` | 12 regular | row text |
  | `kodaMedium` | 12 medium | emphasised rows, buttons |
  | `kodaTitle` | 13 semibold | panel titles |
  | `kodaSubhead` | 15 semibold | section headings |
  | `kodaHeading` | 20 bold | page titles |
  | `kodaHero` | 24 bold | now playing track title |
  | `kodaDisplay` | 28 bold | album and artist names |
  | `kodaWordmark` | 17 bold | the sidebar mark |

  Icons run 9, 10, 11, 12, 13, 26, 40. The floor is 9pt: below that an SF Symbol beside
  11pt text renders as a smudge, which is what the 8pt track glyph did.

  ## Elevation
  | Token | Colour / radius / y | Used for |
  |---|---|---|
  | `knob` | black 45% / 2 / 1 | scrubber and volume knobs |
  | `card` | black 45% / 8 / 3 | the play glyph over a cover |
  | `raised` | black 45% / 14 / 6 | the artist page avatar |
  | `hero` | black 50% / 22 / 10 | the album page cover |
  | `stage` | black 55% / 44 / 20 | the now playing cover |

  ## Motion
  | Role | Normal | Reduce Motion |
  |---|---|---|
  | hover | ease-out 0.12 | none |
  | press | ease-out 0.10 | none |
  | scrub chrome | ease-out 0.12 | none |
  | artwork | ease-in-out 0.28 | unchanged |
  | page | ease-out 0.14 | unchanged |
  | sheet in | spring 0.42 / 0.90 | ease-out 0.16 |
  | sheet out | spring 0.28 / 1.00 | ease-out 0.12 |
  | drawer | spring 0.34 / 0.88 | ease-out 0.14 |
  | banner | ease-out 0.20 | unchanged |
  | ambient | ease-in-out 0.50 | unchanged |

  Under Reduce Motion every `.move(edge:)` transition becomes `.opacity`. Cross-fades and
  the ambient wash are left alone: they do not travel.

  The playhead is never animated. `fraction` arrives from the engine clock ten times a
  second, and easing it makes the scrubber lag the sound.

  ## Window
  Minimum 900 x 620, default 1280 x 840, sidebar 160pt collapsing to 56pt of icons below
  1040pt. Full screen drops the traffic-light clearance from 78pt to 20pt. The frame is
  restored by SwiftUI from the scene's autosave name, and re-centred if it lands off-screen.
  ```

- [ ] **Step 4: Run test to verify it passes**

  ```bash
  swift test
  swift build 2>&1 | grep -cE "error: |warning: "
  bash build-app.sh && pkill -x Koda; sleep 1
  bash tools/reset-library.sh
  open -n --env KODA_LIBRARY_FOLDER="$PWD/.fixtures/TestMusic" "build/Koda Music.app"
  sleep 12
  ```
  Then retake the full set so `after/` matches `before/` name for name:
  ```bash
  .build/tools/kodadrive click 60 93   && bash tools/shot.sh 01-home after
  .build/tools/kodadrive click 60 123  && bash tools/shot.sh 04-albums after
  .build/tools/kodadrive click 250 200 && bash tools/shot.sh 02-albumdetail after
  .build/tools/kodadrive click 60 153  && bash tools/shot.sh 05-artists after
  .build/tools/kodadrive click 60 183  && bash tools/shot.sh 06-tracks after
  .build/tools/kodadrive click 380 26  && .build/tools/kodadrive type "vale"
  bash tools/shot.sh 07-search after
  ```
  Expected: `swift test` green, the build prints `0`, and every pair in
  `docs/design/shots/{before,after}/` can be opened side by side. Walk the eight defects
  from the top of this plan and confirm each is closed:
  1. Now playing with a short queue: cover and card 56pt apart, card level with the cover.
  2. Sticky headers fade rather than clip.
  3. The volume knob is visible at rest.
  4. The track glyph is 10pt in a fixed slot and the numbers do not move.
  5. Artists are lettered marks on distinct hues, in a grid.
  6. The Artists page fills its viewport.
  7. No artist name repeated under their own covers.
  8. The album hero tint has no top or bottom seam.

- [ ] **Step 5: Commit**

  ```bash
  git add Tests docs
  git commit -m "docs: record the design system and the before and after evidence"
  ```
