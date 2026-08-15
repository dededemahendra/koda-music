import SwiftUI
import KodaCore

/// The commands every track row offers, wherever it is shown.
///
/// Takes the tracks it should act on rather than one track, because a right-click on a
/// selected row acts on the whole selection — the same rule a drag follows. Callers
/// build that list with AppModel.tracksForCommand(startingAt:shownIn:).
struct TrackContextMenu: View {
    @EnvironmentObject private var model: AppModel
    let tracks: [Track]

    private var label: String {
        tracks.count == 1 ? "track" : "\(tracks.count) tracks"
    }

    var body: some View {
        Button("Play") {
            if let first = tracks.first { model.play(first, in: tracks) }
        }
        Button("Play next") { model.playNext(tracks) }
        Button("Add to queue") { model.addToQueue(tracks) }

        Divider()

        Menu("Add to playlist") {
            ForEach(model.playlists) { playlist in
                Button(playlist.name) {
                    let ids = tracks.map(\.id)
                    Task { await model.addTracks(ids, toPlaylist: playlist.id) }
                }
            }
            if !model.playlists.isEmpty { Divider() }
            Button("New playlist\u{2026}") {
                let ids = tracks.map(\.id)
                Task {
                    if let id = await model.createPlaylist(named: "New playlist") {
                        await model.addTracks(ids, toPlaylist: id)
                    }
                }
            }
        }
        .help("Add the selected \(label) to a playlist")
    }
}
