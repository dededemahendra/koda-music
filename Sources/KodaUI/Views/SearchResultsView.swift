import SwiftUI
import KodaCore

/// Shown in place of the current page whenever the search field has text.
/// Albums and artists are matched locally against the already-loaded lists; tracks
/// come from `model.searchResults`, which the store produces.
struct SearchResultsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator

    private var query: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var folded: String { kodaSortKey(query) }

    private func matches(_ value: String) -> Bool {
        kodaSortKey(value).contains(folded) || value.lowercased().contains(query.lowercased())
    }

    private var albums: [Album] {
        model.albums.filter { matches($0.title) || matches($0.artist) }
    }

    private var artists: [Artist] {
        model.artists.filter { matches($0.name) }
    }

    private var tracks: [Track] { model.searchResults }

    private var isEmpty: Bool { albums.isEmpty && artists.isEmpty && tracks.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ContentHeader(
                "Results for \u{201C}\(query)\u{201D}",
                subtitle: isEmpty ? nil : kodaJoin([
                    albums.isEmpty ? nil : kodaCount(albums.count, "album", "albums"),
                    artists.isEmpty ? nil : kodaCount(artists.count, "artist", "artists"),
                    tracks.isEmpty ? nil : kodaCount(tracks.count, "track", "tracks")
                ])
            )

            if isEmpty {
                EmptyStateView(
                    symbol: "magnifyingglass",
                    title: "Nothing found",
                    message: "No albums, artists or tracks match \u{201C}\(query)\u{201D}."
                )
            } else {
                GeometryReader { geo in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if !albums.isEmpty {
                                SectionHeader(title: "Albums")
                                AlbumGridContent(albums: albums, width: geo.size.width, limit: 12)
                            }

                            if !artists.isEmpty {
                                SectionHeader(title: "Artists")
                                    .padding(.top, albums.isEmpty ? 0 : Theme.sectionGap)
                                LazyVStack(spacing: 0) {
                                    ForEach(artists.prefix(6)) { artist in
                                        ArtistRowWithMenu(artist: artist) { nav.go(.artist(artist.id)) }
                                    }
                                }
                            }

                            if !tracks.isEmpty {
                                SectionHeader(title: "Tracks")
                                    .padding(.top, Theme.sectionGap)
                                TrackListHeader(columns: .full)
                                TrackRows(tracks: tracks, columns: .full)
                            }
                        }
                        .padding(.bottom, 28)
                    }
                }
            }
        }
    }
}
