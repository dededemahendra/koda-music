import SwiftUI

/// Every colour, metric and type token in the app. Views reference these and never
/// literal values, so the whole look can be retuned from one file.
///
/// The palette is dark-only and deliberately narrow: a near-black canvas, three
/// levels of white text, one accent. Contrast does the work that borders usually do.
public enum Theme {

    // MARK: Surfaces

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

    // MARK: Text

    public static let textPrimary = Color(white: 0.96)
    public static let textSecondary = Color(white: 0.60)
    public static let textTertiary = Color(white: 0.42)

    // MARK: Accent

    /// The single accent. Used for the active nav marker, the scrubber under the
    /// pointer, active transport toggles and the now-playing track.
    public static let accent = Color(red: 0.35, green: 0.87, blue: 0.98)
    public static let accentSoft = Color(red: 0.35, green: 0.87, blue: 0.98).opacity(0.16)
    public static let warning = Color(red: 0.98, green: 0.55, blue: 0.42)

    // MARK: Structure

    public static let sidebarWidth: CGFloat = 160
    public static let transportHeight: CGFloat = 62
    public static let topBarHeight: CGFloat = 52
    /// Vertical clearance so sidebar content clears the traffic lights of a
    /// hidden-title-bar window.
    public static let trafficLightInset: CGFloat = 78
    public static let queueWidth: CGFloat = 300
    /// Row size for the Up Next card on the now-playing screen. The transport's queue
    /// drawer intentionally stays smaller (`QueueRow`'s own 30pt/42pt defaults): it is a
    /// narrow sidebar showing the whole queue, not a wide card showing a handful of
    /// tracks, so it doesn't call out to these tokens.
    public static let queueRowHeight: CGFloat = 56
    public static let queueArtSide: CGFloat = 44
    /// How much of the Up Next card's bottom row the scroll fade covers, expressed as a
    /// fraction of one row. `1` fades the whole trailing row from opaque to transparent;
    /// the fade's start point is derived from this and the number of visible rows so it
    /// always covers about one row's worth of height, not a fixed fraction of the card.
    public static let queueFadeRows: CGFloat = 1

    // MARK: Spacing

    /// Horizontal page gutter. Everything in the content area lines up on this.
    public static let gutter: CGFloat = 20
    public static let gapTight: CGFloat = 6
    public static let gap: CGFloat = 10
    public static let gapWide: CGFloat = 18
    public static let sectionGap: CGFloat = 34

    public static let rowHeight: CGFloat = 30
    public static let sidebarRowHeight: CGFloat = 30
    public static let headerHeight: CGFloat = 28
    /// Width of the leading "#" column in every track list. Wide enough to hold a
    /// three digit number and the playing glyph beside it, so the number never has
    /// to be given up to say what is playing.
    public static let trackNumberWidth: CGFloat = 36

    // MARK: Corners

    public static let cornerSmall: CGFloat = 4
    public static let cornerMedium: CGFloat = 6
    public static let cornerLarge: CGFloat = 10

    // MARK: Grid

    /// Target cell pitch. Widths between these bounds give 4 to 6 columns.
    public static let gridCellPitch: CGFloat = 210
    public static let gridMinColumns = 4
    public static let gridMaxColumns = 6
    public static let gridSpacing: CGFloat = 18
    public static let gridRowSpacing: CGFloat = 22
    /// Width always held back for the scroller. Reserved on every grid page whether
    /// or not that page happens to overflow, so a card is the same size on Home, on
    /// Albums, on an artist and in search results.
    public static let scrollerReserve: CGFloat = 16
    /// Cover size for the small horizontal strips, e.g. "more by this artist".
    public static let gridCellSideCompact: CGFloat = 132

    /// The space a grid of album cards may use inside a content area of `width`.
    public static func gridUsableWidth(for width: CGFloat) -> CGFloat {
        max(width - gutter * 2 - scrollerReserve, gridCellPitch)
    }

    /// Number of columns for a content area of `width`, clamped to 4...6.
    public static func gridColumnCount(for width: CGFloat) -> Int {
        let raw = Int(gridUsableWidth(for: width) / gridCellPitch)
        return min(gridMaxColumns, max(gridMinColumns, raw))
    }

    /// Side length of a square cell once gutters, the scroller and inter-column
    /// spacing are removed. Whole points, so the same width always gives the same card.
    public static func gridCellSide(for width: CGFloat, columns: Int) -> CGFloat {
        let usable = gridUsableWidth(for: width) - CGFloat(columns - 1) * gridSpacing
        return max(60, (usable / CGFloat(columns)).rounded(.down))
    }

    // MARK: Motion

    public static let hoverFade = Animation.easeOut(duration: 0.12)
    public static let panelMove = Animation.spring(response: 0.34, dampingFraction: 0.86)
}

// MARK: - Type scale

public extension Font {
    /// All-caps section labels: PLAYLISTS, TITLE, ARTIST.
    static let kodaLabel: Font = .system(size: 10, weight: .semibold)
    static let kodaSmall: Font = .system(size: 11, weight: .regular)
    static let kodaBody: Font = .system(size: 12, weight: .regular)
    static let kodaMedium: Font = .system(size: 12, weight: .medium)
    static let kodaTitle: Font = .system(size: 13, weight: .semibold)
    static let kodaSubhead: Font = .system(size: 15, weight: .semibold)
    static let kodaHeading: Font = .system(size: 20, weight: .bold)
    static let kodaDisplay: Font = .system(size: 28, weight: .bold)
    static let kodaWordmark: Font = .system(size: 17, weight: .bold)
    /// Digits that must not jitter as they count: times, track numbers.
    static let kodaNumeric: Font = .system(size: 11, weight: .regular).monospacedDigit()
    static let kodaNumericSmall: Font = .system(size: 10, weight: .regular).monospacedDigit()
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
