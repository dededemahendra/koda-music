import SwiftUI
import AppKit
import KodaCore

/// The art-forward screen. Opened from the transport bar artwork, dismissed with the
/// Close button, Escape, or by clicking the artwork again.
///
/// The background is a heavy blur of the cover's own average colour, so a bright
/// record warms the room and a dark one stays near-black.
struct NowPlayingView: View {
    @EnvironmentObject private var model: AppModel
    let dismiss: () -> Void

    /// The one screen that is allowed to be theatrical, so its metrics live here
    /// rather than in the shared spacing scale.
    private enum Metrics {
        static let pageInset: CGFloat = 48
        static let topInset: CGFloat = 64
        static let bottomInset: CGFloat = 48
        static let columnGap: CGFloat = 56
        static let panelWidth: CGFloat = 320
        static let maxArtwork: CGFloat = 480
        static let minArtwork: CGFloat = 200
        /// Room reserved under the cover for title, artist, album and badge.
        static let captionBlock: CGFloat = 152
    }

    private var track: Track? { model.currentTrack }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            AmbientBackdrop(key: track?.artworkKey)
                .ignoresSafeArea()

            if let track {
                content(track)
            } else {
                EmptyStateView(
                    symbol: "waveform",
                    title: "Nothing playing",
                    message: "Choose a track and it will appear here."
                )
            }

            // Opposite corner from the traffic lights: this is the only way back to
            // the library, so it is labelled rather than a bare glyph.
            CloseChip(action: dismiss)
                .padding(.trailing, 24)
                .padding(.top, 16)
        }
        .background(Theme.canvas)
        .onExitCommand(perform: dismiss)
        .modifier(EscapeToDismiss(action: dismiss))
    }

    @ViewBuilder
    private func content(_ track: Track) -> some View {
        GeometryReader { geo in
            let hasQueue = !model.upNext.isEmpty
            // The cover is centred in the width the queue column leaves behind, so the
            // page stays balanced instead of drifting left.
            let lane = geo.size.width - Metrics.pageInset * 2
                - (hasQueue ? Metrics.panelWidth + Metrics.columnGap : 0)
            let side = artworkSide(lane: lane, height: geo.size.height)

            // Top-aligned so the card's head line lines up with the top of the cover.
            HStack(alignment: .top, spacing: Metrics.columnGap) {
                hero(track, side: side)
                    .frame(maxWidth: .infinity)

                if hasQueue {
                    UpNextList(tracks: model.upNext, maxHeight: side)
                        .frame(width: Metrics.panelWidth)
                }
            }
            .padding(.horizontal, Metrics.pageInset)
            .padding(.top, Metrics.topInset)
            .padding(.bottom, Metrics.bottomInset)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func artworkSide(lane: CGFloat, height: CGFloat) -> CGFloat {
        let vertical = height - Metrics.topInset - Metrics.bottomInset - Metrics.captionBlock
        return max(Metrics.minArtwork, min(min(lane, vertical), Metrics.maxArtwork))
    }

    private func hero(_ track: Track, side: CGFloat) -> some View {
        VStack(spacing: 24) {
            ArtworkImage(key: track.artworkKey, side: side,
                         corner: Theme.cornerLarge, wantsFull: true)
                .shadow(color: .black.opacity(0.55), radius: 44, y: 20)

            VStack(spacing: 7) {
                Text(track.title)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(track.artist)
                    .font(.kodaSubhead)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Text(kodaJoin([track.album, track.year.map(String.init)]))
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                FormatBadge(track: track)
                    .padding(.top, 5)
            }
            .frame(maxWidth: max(side, 260))
        }
    }
}

/// Escape leaves the screen. `onExitCommand` alone is not enough: it only fires while
/// this view holds key focus, and the transport bar underneath usually owns the
/// responder chain, so the key is watched directly for as long as the screen is up.
private struct EscapeToDismiss: ViewModifier {
    let action: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.keyCode == 53 else { return event }
                    action()
                    return nil
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

/// The exit from the now-playing screen. Sized and labelled so it cannot be mistaken
/// for decoration.
private struct CloseChip: View {
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                Text("Close")
                    .font(.kodaMedium)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(
                Capsule()
                    .fill(Color.white.opacity(hover ? 0.18 : 0.11))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(Theme.hoverFade, value: hover)
        .help("Close now playing (Escape)")
        .accessibilityLabel("Close now playing")
    }
}

/// "FLAC 24/96" and, when the file carries one, its ReplayGain figure.
struct FormatBadge: View {
    let track: Track

    var body: some View {
        HStack(spacing: 6) {
            Text(track.formatBadge)
                .font(.kodaLabel)
                .foregroundStyle(track.codec.isLossless ? Theme.accent : Theme.textSecondary)
            if let gain = track.replayGainTrackGain {
                Text("·").foregroundStyle(Theme.textTertiary)
                Text(String(format: "%+.2f dB", gain))
                    .font(.kodaLabel)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 20)
        .background(
            Capsule()
                .fill(Theme.control)
                .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
        )
    }
}

/// What follows the current track, straight from the player's queue.
///
/// The panel is sized to its rows, not to the window: two tracks give a two-row card, and
/// a long queue grows only as far as a whole number of rows fits inside `maxHeight`.
/// Clamping to the raw height instead sliced the last row through the middle.
struct UpNextList: View {
    @EnvironmentObject private var model: AppModel
    let tracks: [Track]
    /// Ceiling for the card, normally the height of the cover beside it.
    var maxHeight: CGFloat = .infinity

    /// Vertical padding, header line and the gap under it.
    static let chrome: CGFloat = 14 + 14 + Theme.gapTight + 14

    private var shown: [Track] { Array(tracks.prefix(50)) }

    /// How many whole rows fit under `maxHeight`. Never fewer than one: a header over a
    /// sliver of a row is worse than a card that overflows a very short window.
    static func wholeRowCount(maxHeight: CGFloat, rowHeight: CGFloat, chrome: CGFloat) -> Int {
        guard maxHeight.isFinite, rowHeight > 0 else { return .max }
        return max(1, Int(((maxHeight - chrome) / rowHeight).rounded(.down)))
    }

    static func panelHeight(rowCount: Int, visibleRows: Int,
                            rowHeight: CGFloat, chrome: CGFloat) -> CGFloat {
        chrome + CGFloat(min(rowCount, visibleRows)) * rowHeight
    }

    private var visibleRows: Int {
        Self.wholeRowCount(maxHeight: maxHeight,
                           rowHeight: Theme.queueRowHeight,
                           chrome: Self.chrome)
    }

    private var scrolls: Bool { shown.count > visibleRows }

    /// Where the bottom fade starts, as a fraction of the ScrollView's rendered height
    /// (which is exactly `visibleRows * rowHeight`, since the header and padding around
    /// it are fixed chrome outside the ScrollView). A fixed fraction like 0.86 only fades
    /// one row's worth at 7 visible rows; at 2 or 3 rows (the common case once `maxHeight`
    /// is clamped near `Metrics.minArtwork`) it would fade only a sliver. Deriving it from
    /// `visibleRows` keeps the fade covering `fadeRows` rows at any size.
    static func fadeStart(visibleRows: Int, fadeRows: CGFloat) -> CGFloat {
        guard visibleRows > 0 else { return 1 }
        return max(0, 1 - fadeRows / CGFloat(visibleRows))
    }

    private var fadeStart: CGFloat {
        Self.fadeStart(visibleRows: visibleRows, fadeRows: Theme.queueFadeRows)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.gapTight) {
                Text("UP NEXT")
                    .font(.kodaLabel)
                    .foregroundStyle(Theme.textTertiary)
                Spacer(minLength: 0)
                // The count is stated because the card no longer shows the whole list.
                Text("\(shown.count)")
                    .font(.kodaNumericSmall)
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(height: 14)
            .padding(.horizontal, 14)
            .padding(.bottom, Theme.gapTight)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { track in
                        QueueRow(track: track, isCurrent: false) {
                            model.play(track, in: model.queue.isEmpty ? tracks : model.queue)
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            // The hint that there is more: the last visible row fades out instead of
            // being cut through.
            .mask(
                LinearGradient(
                    stops: scrolls
                        ? [.init(color: .black, location: 0),
                           .init(color: .black, location: fadeStart),
                           .init(color: .black.opacity(0), location: 1)]
                        : [.init(color: .black, location: 0), .init(color: .black, location: 1)],
                    startPoint: .top, endPoint: .bottom
                )
            )
        }
        .padding(.vertical, 14)
        .frame(height: Self.panelHeight(rowCount: shown.count, visibleRows: visibleRows,
                                        rowHeight: Theme.queueRowHeight, chrome: Self.chrome))
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerLarge, style: .continuous)
                .fill(Color.black.opacity(0.28))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.cornerLarge, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )
        )
    }
}

/// One size everywhere: this view draws straight from the Theme tokens rather than
/// taking overridable size parameters, so the Up Next card and the transport's queue
/// drawer cannot drift apart. A caller cannot pass a different size — there is no
/// initialiser parameter to pass it through.
struct QueueRow: View {
    let track: Track
    let isCurrent: Bool
    let play: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: Theme.gap) {
            ArtworkImage(key: track.artworkKey, side: Theme.queueArtSide, corner: Theme.cornerMedium)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                    .font(.kodaBody)
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.textPrimary)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: Theme.gapTight)
            Text(track.duration.asTimecode)
                .font(.kodaNumericSmall)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 14)
        .frame(height: Theme.queueRowHeight)
        .background(hover ? Theme.rowHover : Color.clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: play)
    }
}

/// Right-hand drawer listing the whole queue. Toggled from the transport bar.
struct QueuePanel: View {
    @EnvironmentObject private var model: AppModel
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Queue")
                    .font(.kodaTitle)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                IconButton(symbol: "xmark", size: 10, help: "Close queue", action: dismiss)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 44)

            Hairline()

            if model.queue.isEmpty {
                EmptyStateView(
                    symbol: "list.bullet",
                    title: "The queue is empty",
                    message: "Play an album or a track and it will fill up here."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.queue) { track in
                            QueueRow(track: track,
                                     isCurrent: model.currentTrack?.id == track.id) {
                                model.play(track, in: model.queue)
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(width: Theme.queueWidth)
        .frame(maxHeight: .infinity)
        .background(Theme.elevated)
        .overlay(alignment: .leading) { Hairline(vertical: true) }
    }
}
