import SwiftUI
import KodaCore

/// The persistent bottom bar: what is playing, the controls, and the outputs.
/// Full width, 62pt, always present regardless of the page above it.
struct TransportBar: View {
    @EnvironmentObject private var model: AppModel

    @Binding var showNowPlaying: Bool
    @Binding var showQueue: Bool

    /// Position held while the user drags, so the labels and fill follow the pointer
    /// instead of the engine's clock. Cleared once the seek has been committed.
    @State private var scrubFraction: Double?
    @State private var artHover = false

    private var track: Track? { model.currentTrack }
    private var duration: Double { max(track?.duration ?? 0, 0) }

    private var fraction: Double {
        if let scrubFraction { return scrubFraction }
        guard duration > 0 else { return 0 }
        return min(max(model.currentTime / duration, 0), 1)
    }

    private var elapsed: Double { fraction * duration }

    private var volume: Binding<Double> {
        Binding(get: { Double(model.volume) }, set: { model.volume = Float($0) })
    }

    var body: some View {
        HStack(spacing: 0) {
            nowPlayingCorner
            Spacer(minLength: 12)
            controls
            Spacer(minLength: 12)
            outputs
        }
        .frame(height: Theme.transportHeight)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                Theme.canvas
                Hairline()
            }
        }
    }

    // MARK: Left

    private var nowPlayingCorner: some View {
        HStack(spacing: Theme.gap) {
            Button { showNowPlaying = true } label: {
                ZStack {
                    ArtworkImage(key: track?.artworkKey, side: 40, corner: 3)
                    if track != nil {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Theme.scrim)
                            .overlay(
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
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
            .animation(Theme.hoverFade, value: artHover)
            .help("Now playing")

            VStack(alignment: .leading, spacing: 2) {
                Text(track?.title ?? "Nothing playing")
                    .font(.kodaMedium)
                    .foregroundStyle(track == nil ? Theme.textTertiary : Theme.textPrimary)
                    .lineLimit(1)
                if let track {
                    Text(track.artist)
                        .font(.kodaSmall)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 260, alignment: .leading)
        .padding(.leading, 14)
    }

    // MARK: Centre

    private var controls: some View {
        VStack(spacing: 3) {
            HStack(spacing: Theme.gapWide) {
                IconButton(symbol: "shuffle", size: 12,
                           active: model.shuffleEnabled, help: "Shuffle") {
                    model.toggleShuffle()
                }
                IconButton(symbol: "backward.fill", size: 13,
                           enabled: track != nil, help: "Previous") {
                    model.previous()
                }
                playButton
                IconButton(symbol: "forward.fill", size: 13,
                           enabled: track != nil, help: "Next") {
                    model.next()
                }
                IconButton(symbol: model.repeatMode == .one ? "repeat.1" : "repeat", size: 12,
                           active: model.repeatMode != .off, help: "Repeat") {
                    model.cycleRepeat()
                }
            }

            HStack(spacing: 8) {
                Text(track == nil ? "0:00" : elapsed.asTimecode)
                    .font(.kodaNumericSmall)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 38, alignment: .trailing)

                Scrubber(
                    fraction: fraction,
                    enabled: track != nil && duration > 0,
                    onScrub: { scrubFraction = $0 },
                    onCommit: { position in
                        scrubFraction = position
                        model.seek(to: position * duration)
                        // Hold the dragged position briefly so the bar does not snap
                        // back to a stale clock before the engine reports the seek.
                        Task {
                            try? await Task.sleep(nanoseconds: 300_000_000)
                            scrubFraction = nil
                        }
                    }
                )

                Text(track == nil ? "0:00" : "-" + max(duration - elapsed, 0).asTimecode)
                    .font(.kodaNumericSmall)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 38, alignment: .leading)
            }
        }
        .frame(maxWidth: 560)
    }

    private var playButton: some View {
        Button { model.togglePlayPause() } label: {
            ZStack {
                Circle()
                    .fill(track == nil ? Color.white.opacity(0.35) : .white)
                    .frame(width: 30, height: 30)
                Image(systemName: model.playbackState == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.black)
                    .offset(x: model.playbackState == .playing ? 0 : 1)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(track == nil)
        .help(model.playbackState == .playing ? "Pause" : "Play")
    }

    // MARK: Right

    private var outputs: some View {
        HStack(spacing: 12) {
            OutputDeviceMenu()
            IconButton(symbol: "list.bullet", size: 12,
                       active: showQueue, help: "Queue") {
                showQueue.toggle()
            }
            HStack(spacing: Theme.gap) {
                Image(systemName: volumeSymbol)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 14, alignment: .leading)
                VolumeControl(value: volume)
            }
        }
        .frame(width: 250, alignment: .trailing)
        .padding(.trailing, 22)
    }

    private var volumeSymbol: String {
        let v = model.volume
        if v < 0.01 { return "speaker.slash.fill" }
        if v < 0.5 { return "speaker.wave.1.fill" }
        return "speaker.wave.2.fill"
    }
}

/// Volume.
///
/// The knob travels between the ends of the track rather than along its full width,
/// so at 100% it sits inside the control instead of hanging off the end against the
/// window edge, and the whole 24pt height is draggable rather than the 3pt line.
struct VolumeControl: View {
    @Binding var value: Double
    var width: CGFloat = 84
    var knob: CGFloat = 11
    /// Comfortable pointer target, well above the height of what is drawn.
    var hitHeight: CGFloat = 24

    @State private var hovering = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let travel = max(w - knob, 1)
            let pct = min(max(value, 0), 1)
            let lit = hovering || dragging

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .frame(height: 3)
                Capsule()
                    .fill(lit ? Theme.accent : Color.white.opacity(0.8))
                    .frame(width: knob / 2 + travel * pct, height: 3)
                Circle()
                    .fill(.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                    .offset(x: travel * pct)
                    .opacity(lit ? 1 : 0)
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        value = VolumeControl.fraction(atX: g.location.x, width: w, knob: knob)
                    }
                    .onEnded { g in
                        dragging = false
                        value = VolumeControl.fraction(atX: g.location.x, width: w, knob: knob)
                    }
            )
            .onHover { hovering = $0 }
            .animation(Theme.hoverFade, value: lit)
        }
        .frame(width: width, height: hitHeight)
        .help("Volume")
    }

    /// Pointer position to 0...1, measured from the centre of the knob at each end.
    static func fraction(atX x: CGFloat, width: CGFloat, knob: CGFloat) -> Double {
        let travel = max(width - knob, 1)
        return Double(min(max((x - knob / 2) / travel, 0), 1))
    }
}
