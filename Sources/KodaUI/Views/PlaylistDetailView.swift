import SwiftUI
import KodaCore

/// One playlist: what is in it, in the order the user put it in.
///
/// Rows are their own drop targets rather than using `List`'s `onMove`, because the
/// design uses a LazyVStack throughout and `onMove` exists only on `List`. Dropping on
/// a row inserts before it; dropping on the tail area appends.
struct PlaylistDetailView: View {
    @EnvironmentObject private var model: AppModel

    let playlist: Playlist

    @State private var dropTargetIndex: Int?

    private var tracks: [Track] { model.tracks(inPlaylist: playlist.id) }

    private var subtitle: String {
        kodaJoin([
            kodaCount(playlist.trackCount, "track", "tracks"),
            kodaLongDuration(playlist.duration)
        ])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ContentHeader(playlist.name, subtitle: subtitle) {
                if !tracks.isEmpty {
                    HStack(spacing: Theme.gap) {
                        PillButton(title: "Play", symbol: "play.fill", prominent: true) {
                            if let first = tracks.first { model.play(first, in: tracks) }
                        }
                        PillButton(title: "Shuffle", symbol: "shuffle") {
                            if !model.shuffleEnabled { model.toggleShuffle() }
                            if let first = tracks.first { model.play(first, in: tracks) }
                        }
                    }
                }
            }

            if tracks.isEmpty {
                EmptyStateView(
                    symbol: "music.note.list",
                    title: "This playlist is empty",
                    message: "Drag tracks onto it in the sidebar, or use Add to playlist from a track."
                )
            } else {
                TrackListHeader(columns: .full)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                            TrackRow(
                                number: index + 1,
                                track: track,
                                columns: .full,
                                isCurrent: model.currentTrack?.id == track.id,
                                isPlaying: model.playbackState == .playing,
                                isSelected: model.selection.contains(track.id),
                                select: { modifier in
                                    model.selectTrack(track.id, in: tracks.map(\.id),
                                                      modifier: modifier)
                                },
                                play: { model.play(track, in: tracks) }
                            )
                            .overlay(alignment: .top) {
                                if dropTargetIndex == index {
                                    Rectangle().fill(Theme.accent).frame(height: 2)
                                }
                            }
                            .draggable(TrackDrag.payload(for: track.id,
                                                         selection: model.selection))
                            .dropDestination(for: String.self) { payloads, _ in
                                dropTargetIndex = nil
                                return payloads.contains { insert($0, before: index) }
                            } isTargeted: { targeted in
                                dropTargetIndex = targeted ? index : nil
                            }
                            .contextMenu {
                                TrackContextMenu(
                                    tracks: model.tracksForCommand(startingAt: track,
                                                                   shownIn: tracks))
                                Divider()
                                Button("Remove from playlist", role: .destructive) {
                                    remove(at: index)
                                }
                            }
                        }

                        // A tail target, so a track can be dropped after the last row.
                        Color.clear
                            .frame(height: 40)
                            .dropDestination(for: String.self) { payloads, _ in
                                payloads.contains { insert($0, before: tracks.count) }
                            }
                    }
                    .padding(.bottom, 20)
                }
            }
        }
        .task(id: playlist.id) { await model.loadPlaylistTracks(id: playlist.id) }
    }

    /// Both cases go through setPlaylistTracks: the caller computes the list it wants.
    private func insert(_ payload: String, before index: Int) -> Bool {
        guard let dragged = TrackDrag.decodeTracks(payload) else { return false }
        let existing = tracks.map(\.id)
        let positions = IndexSet(dragged.compactMap { existing.firstIndex(of: $0) })

        let updated: [Int64]
        if positions.count == dragged.count {
            // Every dragged track is already here: this is a reorder, not an add.
            updated = kodaMoved(existing, from: positions, to: index)
        } else {
            var next = existing
            next.insert(contentsOf: dragged, at: min(max(index, 0), next.count))
            updated = next
        }
        let id = playlist.id
        Task { await model.setPlaylistTracks(updated, playlist: id) }
        return true
    }

    private func remove(at index: Int) {
        var ids = tracks.map(\.id)
        guard index >= 0, index < ids.count else { return }
        ids.remove(at: index)
        let id = playlist.id
        Task { await model.setPlaylistTracks(ids, playlist: id) }
    }
}
