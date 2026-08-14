import SwiftUI
import KodaCore

/// One album: big cover on a wash of its own colour, then the tracklist.
struct AlbumDetailView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator

    let album: Album

    @State private var tracks: [Track] = []

    private static let coverSide: CGFloat = 196

    private var subtitle: String {
        kodaJoin([
            album.year.map(String.init),
            kodaCount(album.trackCount, "track", "tracks"),
            kodaLongDuration(album.duration)
        ])
    }

    /// What the files themselves are, which is the one thing the header does not say.
    private var qualityLine: String {
        guard let first = tracks.first else { return "" }
        let codecs = Set(tracks.map { $0.codec.displayName }).sorted()
        let format = codecs.count == 1 ? first.formatBadge : codecs.joined(separator: " · ")
        return kodaJoin([format, kodaLongDuration(album.duration)])
    }

    private var moreByArtist: [Album] {
        model.albums.filter { $0.artist == album.artist && $0.id != album.id }
    }

    /// For the many artists with a single album, the page would otherwise end on a
    /// short list and half a window of nothing. Somewhere to go next is better.
    private var elsewhereInLibrary: [Album] {
        Array(model.albums.filter { $0.artist != album.artist }.prefix(8))
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if tracks.isEmpty {
                        EmptyStateView(
                            symbol: "music.note",
                            title: "No tracks in this album",
                            message: "The files may have been moved or removed since the last scan."
                        )
                        .frame(height: 200)
                    } else {
                        TrackListHeader(columns: .onAlbum)
                            .padding(.top, 8)
                        TrackRows(tracks: tracks, columns: .onAlbum, numbersFromTags: true)
                        footer
                    }
                }
                .frame(width: geo.size.width, alignment: .leading)
            }
        }
        .task(id: album.id) { load() }
        .onChange(of: model.tracks.count) { _, _ in load() }
    }

    /// Under a short running order there is a lot of window left. Rather than leave it
    /// blank, the page closes with what the album is made of and the rest of the
    /// artist's work.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
                .padding(.horizontal, Theme.gutter)

            HStack(alignment: .firstTextBaseline, spacing: Theme.gap) {
                Text(qualityLine)
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textTertiary)
                Spacer(minLength: Theme.gap)
                if artist != nil {
                    TextButton("All by \(album.artist)", action: goToArtist)
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 12)

            if !moreByArtist.isEmpty {
                SectionHeader(title: "More by \(album.artist)")
                    .padding(.top, Theme.sectionGap)
                AlbumStrip(albums: moreByArtist)
            } else if !elsewhereInLibrary.isEmpty {
                SectionHeader(title: "More from your library")
                    .padding(.top, Theme.sectionGap)
                AlbumStrip(albums: elsewhereInLibrary)
            }
        }
        .padding(.bottom, 28)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: Theme.gapWide) {
            ArtworkImage(key: album.artworkKey, side: Self.coverSide, corner: Theme.cornerMedium)
                .shadow(color: .black.opacity(0.5), radius: 22, y: 10)

            VStack(alignment: .leading, spacing: 8) {
                Text("ALBUM")
                    .font(.kodaLabel)
                    .foregroundStyle(Theme.textTertiary)

                Text(album.title)
                    .font(.kodaDisplay)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)

                Button { goToArtist() } label: {
                    Text(album.artist)
                        .font(.kodaTitle)
                        .foregroundStyle(Theme.textSecondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Text(subtitle)
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textTertiary)

                HStack(spacing: Theme.gap) {
                    PillButton(title: "Play", symbol: "play.fill", prominent: true) {
                        model.playAlbum(album)
                    }
                    PillButton(title: "Shuffle", symbol: "shuffle") {
                        if !model.shuffleEnabled { model.toggleShuffle() }
                        model.playAlbum(album)
                    }
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 4)
        .padding(.bottom, 26)
        .background(alignment: .top) {
            AmbientBackdrop(key: album.artworkKey, intensity: 0.7)
                .frame(height: Self.coverSide + 120)
                .mask(
                    LinearGradient(colors: [.black, .black.opacity(0.35), .clear],
                                   startPoint: .top, endPoint: .bottom)
                )
        }
    }

    private var artist: Artist? {
        model.artists.first { $0.name == album.artist }
    }

    private func goToArtist() {
        if let artist { nav.go(.artist(artist.id)) }
    }

    private func load() {
        tracks = model.tracks(inAlbum: album.id)
    }
}
