import SwiftUI
import KodaCore

/// Every artist in the library, one per row.
struct ArtistListView: View {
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
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.artists) { artist in
                            ArtistRowWithMenu(artist: artist) { nav.go(.artist(artist.id)) }
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
        }
    }
}

/// An artist row with the standard track commands attached. Used wherever artists are
/// listed, so the menu does not have to be repeated at each call site.
struct ArtistRowWithMenu: View {
    @EnvironmentObject private var model: AppModel
    let artist: Artist
    let open: () -> Void

    private var tracks: [Track] {
        model.tracks.filter { $0.albumArtist == artist.name || $0.artist == artist.name }
    }

    var body: some View {
        ArtistRow(artist: artist, open: open)
            .contextMenu { TrackContextMenu(tracks: tracks) }
    }
}

struct ArtistRow: View {
    let artist: Artist
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            ArtistAvatar(artist: artist, side: 30)
            Text(artist.name)
                .font(.kodaMedium)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: Theme.gap)
            Text(kodaJoin([
                kodaCount(artist.albumCount, "album", "albums"),
                kodaCount(artist.trackCount, "track", "tracks")
            ]))
            .font(.kodaSmall)
            .foregroundStyle(Theme.textTertiary)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(hover ? Theme.textSecondary : Theme.textTertiary.opacity(0.5))
        }
        .padding(.horizontal, Theme.gutter)
        .frame(height: 46)
        .background(hover ? Theme.rowHover : Color.clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: open)
    }
}

/// What an artist looks like. Local libraries have no artist photographs, but they
/// do have that artist's covers, so a round crop of one of their albums stands in.
/// The monogram is kept for the artists whose files carry no art at all.
struct ArtistAvatar: View {
    @EnvironmentObject private var model: AppModel

    let artist: Artist
    var side: CGFloat = 30

    private var artworkKey: String? {
        model.albums.first { $0.artist == artist.name && $0.artworkKey != nil }?.artworkKey
    }

    var body: some View {
        if let artworkKey {
            ArtworkImage(key: artworkKey, side: side, corner: side / 2, symbol: "music.mic")
        } else {
            Monogram(name: artist.name, side: side)
        }
    }
}

/// Circular initial, standing in for an artist image the library does not have.
struct Monogram: View {
    let name: String
    var side: CGFloat = 30

    private var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "?" : String(trimmed.prefix(1)).uppercased()
    }

    var body: some View {
        Circle()
            .fill(Theme.elevated)
            .overlay(
                Text(initial)
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            )
            .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.5))
            .frame(width: side, height: side)
    }
}

/// One artist: their albums as a grid, then everything else they appear on.
struct ArtistDetailView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator

    let artist: Artist

    private var albums: [Album] {
        model.albums.filter { $0.artist == artist.name }
    }

    private var tracks: [Track] {
        model.tracks.filter { $0.albumArtist == artist.name || $0.artist == artist.name }
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header

                    if albums.isEmpty {
                        EmptyStateView(
                            symbol: "square.grid.2x2",
                            title: "No albums for this artist",
                            message: "Their tracks may be filed under a different album artist."
                        )
                        .frame(height: 180)
                    } else {
                        SectionHeader(title: "Albums")
                        AlbumGridContent(albums: albums, width: geo.size.width)
                    }

                    if !tracks.isEmpty {
                        SectionHeader(title: "Tracks")
                            .padding(.top, Theme.sectionGap)
                        TrackListHeader(columns: .onArtist)
                        TrackRows(tracks: tracks, columns: .onArtist)
                            .padding(.bottom, 28)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.gapWide) {
            ArtistAvatar(artist: artist, side: 76)
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            VStack(alignment: .leading, spacing: 6) {
                Text("ARTIST")
                    .font(.kodaLabel)
                    .foregroundStyle(Theme.textTertiary)
                Text(artist.name)
                    .font(.kodaDisplay)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Text(kodaJoin([
                    kodaCount(artist.albumCount, "album", "albums"),
                    kodaCount(artist.trackCount, "track", "tracks")
                ]))
                .font(.kodaSmall)
                .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
            if !tracks.isEmpty {
                PillButton(title: "Play", symbol: "play.fill", prominent: true) {
                    if let first = tracks.first { model.play(first, in: tracks) }
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 4)
        .padding(.bottom, 26)
    }
}
