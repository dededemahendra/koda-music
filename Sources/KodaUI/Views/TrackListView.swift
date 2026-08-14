import SwiftUI
import KodaCore

/// Which columns a track row shows. Album pages already state the artist and album,
/// so they drop those columns and let the titles breathe.
struct TrackColumns {
    var artist = true
    var album = true

    static let full = TrackColumns()
    static let onAlbum = TrackColumns(artist: false, album: false)
    static let onArtist = TrackColumns(artist: false, album: true)
}

enum TrackSort: String, CaseIterable {
    case title, artist, album, duration
}

/// The whole library as a dense list.
///
/// A LazyVStack, not a `Table`: the AppKit table's header (#1E1E1E) and zebra
/// striping (#2C2C2C/#1E1E1E) survive `.alternatingRowBackgrounds(.disabled)` and
/// `.scrollContentBackground(.hidden)`, so it can never reach this design.
struct TrackListView: View {
    @EnvironmentObject private var model: AppModel

    @State private var sort: TrackSort?
    @State private var ascending = true

    private var tracks: [Track] {
        guard let sort else { return model.tracks }
        let sorted: [Track]
        switch sort {
        case .title:    sorted = model.tracks.sorted { kodaSortKey($0.title) < kodaSortKey($1.title) }
        case .artist:   sorted = model.tracks.sorted { kodaSortKey($0.artist) < kodaSortKey($1.artist) }
        case .album:    sorted = model.tracks.sorted { kodaSortKey($0.album) < kodaSortKey($1.album) }
        case .duration: sorted = model.tracks.sorted { $0.duration < $1.duration }
        }
        return ascending ? sorted : sorted.reversed()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ContentHeader("Tracks", subtitle: kodaCount(model.tracks.count, "track", "tracks"))

            if model.tracks.isEmpty {
                EmptyStateView(
                    symbol: "music.note.list",
                    title: "No tracks yet",
                    message: "Add a folder of music and Koda will build your library from it."
                )
            } else {
                let list = tracks
                TrackListHeader(columns: .full, sortBinding: $sort, ascendingBinding: $ascending)
                ScrollView {
                    TrackRows(tracks: list, columns: .full)
                        .padding(.bottom, 20)
                }
            }
        }
    }
}

/// Column headings. When sort bindings are supplied, clicking a heading sorts by it
/// and clicking again reverses; without them the headings are plain labels, which is
/// what an album page wants — its running order is the point.
struct TrackListHeader: View {
    let columns: TrackColumns
    var sortBinding: Binding<TrackSort?>?
    var ascendingBinding: Binding<Bool>?

    private var sort: TrackSort? { sortBinding?.wrappedValue }
    private var ascending: Bool { ascendingBinding?.wrappedValue ?? true }

    var body: some View {
        HStack(spacing: Theme.gap) {
            Text("#")
                .frame(width: Theme.trackNumberWidth, alignment: .trailing)
            column("TITLE", .title, width: nil)
            if columns.artist { column("ARTIST", .artist, width: 150) }
            if columns.album { column("ALBUM", .album, width: 150) }
            column("TIME", .duration, width: 44, trailing: true)
        }
        .font(.kodaLabel)
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, Theme.gutter)
        .frame(height: Theme.headerHeight)
        .overlay(alignment: .bottom) { Hairline() }
    }

    @ViewBuilder
    private func column(_ label: String, _ key: TrackSort,
                        width: CGFloat?, trailing: Bool = false) -> some View {
        let button = Button {
            guard let sortBinding, let ascendingBinding else { return }
            if sortBinding.wrappedValue == key {
                ascendingBinding.wrappedValue.toggle()
            } else {
                sortBinding.wrappedValue = key
                ascendingBinding.wrappedValue = true
            }
        } label: {
            HStack(spacing: 3) {
                if trailing { Spacer(minLength: 0) }
                Text(label)
                if sort == key {
                    Image(systemName: ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                }
                if !trailing { Spacer(minLength: 0) }
            }
            .foregroundStyle(sort == key ? Theme.textPrimary : Theme.textTertiary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sortBinding == nil)

        // Widths mirror TrackRow exactly so headings sit over their columns.
        if let width {
            button.frame(width: width, alignment: trailing ? .trailing : .leading)
        } else {
            button.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Rows without a scroll view, so a page can put them under other content.
struct TrackRows: View {
    @EnvironmentObject private var model: AppModel

    let tracks: [Track]
    var columns: TrackColumns = .full
    /// Numbering: the row's position in the list, or the track's own tag number.
    var numbersFromTags = false

    private var context: [Int64] { tracks.map(\.id) }

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                TrackRow(
                    number: numbersFromTags ? (track.trackNumber ?? index + 1) : index + 1,
                    track: track,
                    columns: columns,
                    isCurrent: model.currentTrack?.id == track.id,
                    isPlaying: model.playbackState == .playing,
                    isSelected: model.selection.contains(track.id),
                    select: { modifier in
                        model.selectTrack(track.id, in: context, modifier: modifier)
                    },
                    play: { model.play(track, in: tracks) }
                )
                .draggable(TrackDrag.payload(for: track.id, selection: model.selection))
                // TODO(Task 18): TrackContextMenu does not exist yet. Restore this
                // modifier when that view lands.
                // .contextMenu {
                //     TrackContextMenu(tracks: model.tracksForCommand(startingAt: track,
                //                                                     shownIn: tracks))
                // }
            }
        }
    }
}

struct TrackRow: View {
    let number: Int
    let track: Track
    let columns: TrackColumns
    let isCurrent: Bool
    let isPlaying: Bool
    let isSelected: Bool
    let select: (AppModel.SelectionModifier) -> Void
    let play: () -> Void

    @State private var hover = false

    private var titleColour: Color { isCurrent ? Theme.accent : Theme.textPrimary }

    var body: some View {
        HStack(spacing: Theme.gap) {
            // The number is never given up: a list that reads 14, speaker, 16 has
            // lost its index. The glyph sits beside it and the number takes the
            // accent instead. On hover the glyph becomes the play button, so the row
            // itself is free to mean "select", the same rule the album grid follows.
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                if hover {
                    Button(action: play) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.textPrimary)
                            .frame(width: 12, height: 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Play \(track.title)")
                } else if isCurrent {
                    Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.accent)
                }
                Text("\(number)")
                    .font(.kodaNumeric)
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.textTertiary)
            }
            .frame(width: Theme.trackNumberWidth, alignment: .trailing)

            Text(track.title)
                .font(.kodaBody)
                .foregroundStyle(titleColour)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            if columns.artist {
                Text(track.artist)
                    .font(.kodaBody)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .frame(width: 150, alignment: .leading)
            }
            if columns.album {
                Text(track.album)
                    .font(.kodaBody)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .frame(width: 150, alignment: .leading)
            }

            Text(track.duration.asTimecode)
                .font(.kodaNumeric)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, Theme.gutter)
        .frame(height: Theme.rowHeight)
        .background(isSelected ? Theme.rowSelected : (hover ? Theme.rowHover : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        // Order matters: the count-2 gesture has to be declared before the count-1
        // one or SwiftUI resolves the single tap first and a double click never fires.
        .onTapGesture(count: 2, perform: play)
        .simultaneousGesture(
            TapGesture().modifiers(.command).onEnded { select(.toggle) }
        )
        .simultaneousGesture(
            TapGesture().modifiers(.shift).onEnded { select(.extend) }
        )
        .onTapGesture { select(.replace) }
    }
}
