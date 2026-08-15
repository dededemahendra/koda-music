import SwiftUI
import KodaCore

/// Full page of album artwork: heading plus a scrolling responsive grid.
struct AlbumGridView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ContentHeader("Albums", subtitle: kodaCount(model.albums.count, "album", "albums"))

            if model.albums.isEmpty {
                EmptyStateView(
                    symbol: "square.grid.2x2",
                    title: "No albums yet",
                    message: "Add a folder of music and Koda will build your library from it."
                )
            } else {
                GeometryReader { geo in
                    ScrollView {
                        AlbumGridContent(albums: model.albums, width: geo.size.width)
                            .padding(.top, 4)
                            .padding(.bottom, 24)
                    }
                }
            }
        }
    }
}

/// The grid itself, without a scroll view, so pages can stack several sections in
/// one scroller. 4 to 6 columns depending on the width available.
///
/// Columns are fixed rather than flexible so a card is exactly `Theme.gridCellSide`
/// wide wherever it appears: Home, Albums, an artist page and search results all
/// size their cards from the same two functions.
struct AlbumGridContent: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator

    let albums: [Album]
    let width: CGFloat
    var limit: Int?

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
                AlbumCard(album: album, side: side) {
                    nav.go(.album(album.id))
                } play: {
                    model.playAlbum(album)
                }
                .contextMenu {
                    TrackContextMenu(tracks: model.tracks(inAlbum: album.id))
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A horizontal strip of the same card at a smaller size, for the short lists that
/// do not deserve a grid, e.g. "more by this artist".
struct AlbumStrip: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator

    let albums: [Album]
    var side: CGFloat = Theme.gridCellSideCompact

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Theme.gridSpacing) {
                ForEach(albums) { album in
                    AlbumCard(album: album, side: side) {
                        nav.go(.album(album.id))
                    } play: {
                        model.playAlbum(album)
                    }
                    .contextMenu {
                        TrackContextMenu(tracks: model.tracks(inAlbum: album.id))
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
        }
        .scrollIndicators(.never)
    }
}

/// One cover with its title and artist.
///
/// The two things a cover can do are kept apart on purpose: the cover opens the
/// album, and the play button — parked in the bottom corner, white on a dark
/// gradient, appearing on hover — plays it. Nothing plays from the middle of a
/// cover, which is where a pointer lands when someone means to open it.
struct AlbumCard: View {
    let album: Album
    let side: CGFloat
    let open: () -> Void
    let play: () -> Void

    @State private var hover = false

    /// Big enough to be an obvious target, never so big it swamps a small cover.
    private var playDiameter: CGFloat { min(42, max(28, side * 0.22)) }
    private var playInset: CGFloat { side < 150 ? 8 : 10 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                ArtworkImage(key: album.artworkKey, side: side)
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.cornerSmall, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.55)],
                                    startPoint: .center, endPoint: .bottom
                                )
                            )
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

            VStack(alignment: .leading, spacing: 2) {
                Text(album.title)
                    .font(.kodaMedium)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(album.artist)
                    .font(.kodaSmall)
                    .foregroundStyle(hover ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: side, alignment: .leading)
        }
        .frame(width: side, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hover = $0 }
        .animation(Theme.hoverFade, value: hover)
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
                    .fill(.white)
                    .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                Image(systemName: "play.fill")
                    .font(.system(size: diameter * 0.36, weight: .bold))
                    .foregroundStyle(.black)
                    .offset(x: diameter * 0.03)
            }
            .frame(width: diameter, height: diameter)
            .scaleEffect(hover ? 1.06 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(Theme.hoverFade, value: hover)
    }
}
