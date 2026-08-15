import SwiftUI
import KodaCore

/// The landing page: a slice of the library rather than all of it, so opening the
/// app is a picture of your music instead of a wall of it.
struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator

    private static let albumPreview = 12
    private static let artistPreview = 6

    private var subtitle: String {
        kodaJoin([
            kodaCount(model.albums.count, "album", "albums"),
            kodaCount(model.artists.count, "artist", "artists"),
            kodaCount(model.tracks.count, "track", "tracks")
        ])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ContentHeader("Home", subtitle: subtitle)

            if model.albums.isEmpty && model.tracks.isEmpty {
                EmptyStateView(
                    symbol: "waveform",
                    title: "Your library is empty",
                    message: "Add a folder of music and Koda will build your library from it."
                )
            } else {
                GeometryReader { geo in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if !model.albums.isEmpty {
                                SectionHeader(
                                    title: "Albums",
                                    actionLabel: model.albums.count > Self.albumPreview ? "See all" : nil,
                                    action: model.albums.count > Self.albumPreview ? { nav.go(.albums) } : nil
                                )
                                AlbumGridContent(albums: model.albums,
                                                 width: geo.size.width,
                                                 limit: Self.albumPreview)
                            }

                            if !model.artists.isEmpty {
                                SectionHeader(
                                    title: "Artists",
                                    actionLabel: model.artists.count > Self.artistPreview ? "See all" : nil,
                                    action: model.artists.count > Self.artistPreview ? { nav.go(.artists) } : nil
                                )
                                .padding(.top, Theme.sectionGap)

                                LazyVStack(spacing: 0) {
                                    ForEach(model.artists.prefix(Self.artistPreview)) { artist in
                                        ArtistRowWithMenu(artist: artist) { nav.go(.artist(artist.id)) }
                                    }
                                }
                            }
                        }
                        .padding(.bottom, 28)
                    }
                }
            }
        }
    }
}
