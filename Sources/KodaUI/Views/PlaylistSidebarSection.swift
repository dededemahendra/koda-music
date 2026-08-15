import SwiftUI
import KodaCore

/// The sidebar's playlists: heading, add button, and one row per playlist.
///
/// Rows are both a drag source (reordering the sidebar) and a drop target (adding
/// tracks). The two are told apart by the payload prefix, because both arrive as
/// plain text — see TrackDrag for why a custom UTType is not an option.
struct PlaylistSidebarSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator

    @State private var renaming: Playlist?
    @State private var renameText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text("PLAYLISTS")
                    .font(.kodaLabel)
                    .foregroundStyle(Theme.textTertiary)
                Spacer(minLength: 0)
                IconButton(symbol: "plus", size: 10, help: "New playlist") {
                    Task {
                        if let id = await model.createPlaylist(named: "New playlist") {
                            nav.go(.playlist(id))
                            // Straight into rename: a list called "New playlist" is
                            // never what anyone wanted.
                            if let made = model.playlists.first(where: { $0.id == id }) {
                                renameText = made.name
                                renaming = made
                            }
                        }
                    }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.top, Theme.gapWide)
            .padding(.bottom, Theme.gapTight)

            if model.playlists.isEmpty {
                Text("Drag tracks here to start one.")
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, Theme.gapTight)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.playlists) { playlist in
                            PlaylistRow(
                                playlist: playlist,
                                selected: nav.section == .playlist(playlist.id),
                                open: { nav.go(.playlist(playlist.id)) },
                                rename: {
                                    renameText = playlist.name
                                    renaming = playlist
                                },
                                delete: {
                                    Task {
                                        nav.leaveIfShowing(playlist: playlist.id)
                                        await model.deletePlaylist(id: playlist.id)
                                    }
                                },
                                drop: { payload in handleDrop(payload, onto: playlist) }
                            )
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: 220)
            }
        }
        .alert("Rename playlist", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                if let renaming {
                    let id = renaming.id
                    let name = renameText
                    Task { await model.renamePlaylist(id: id, to: name) }
                }
                renaming = nil
            }
        }
    }

    /// One drop handler for both payloads: a playlist id means reorder, a list of track
    /// ids means add.
    private func handleDrop(_ payload: String, onto playlist: Playlist) -> Bool {
        if let dragged = TrackDrag.decodePlaylist(payload) {
            guard dragged != playlist.id,
                  let from = model.playlists.firstIndex(where: { $0.id == dragged }),
                  let to = model.playlists.firstIndex(where: { $0.id == playlist.id })
            else { return false }
            let ids = kodaMoved(model.playlists.map(\.id),
                                from: IndexSet(integer: from),
                                to: to > from ? to + 1 : to)
            Task { await model.reorderPlaylists(ids) }
            return true
        }
        if let trackIDs = TrackDrag.decodeTracks(payload) {
            Task { await model.addTracks(trackIDs, toPlaylist: playlist.id) }
            return true
        }
        return false
    }
}

struct PlaylistRow: View {
    let playlist: Playlist
    let selected: Bool
    let open: () -> Void
    let rename: () -> Void
    let delete: () -> Void
    let drop: (String) -> Bool

    @State private var hover = false
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 8) {
            Text(playlist.name).font(.kodaBody).lineLimit(1)
            Spacer(minLength: 0)
            if playlist.trackCount > 0 {
                Text("\(playlist.trackCount)")
                    .font(.kodaNumericSmall)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .foregroundStyle(selected || hover || targeted ? Theme.textPrimary : Theme.textSecondary)
        .padding(.horizontal, 16)
        .frame(height: 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .leading) {
            if targeted {
                Rectangle().fill(Theme.accentSoft)
            } else if selected {
                HStack(spacing: 0) {
                    Rectangle().fill(Theme.accent).frame(width: 2)
                    Rectangle().fill(Color.white.opacity(0.06))
                }
            } else if hover {
                Rectangle().fill(Theme.rowHover)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: open)
        .draggable(TrackDrag.encode(playlist: playlist.id))
        .dropDestination(for: String.self) { payloads, _ in
            payloads.contains { drop($0) }
        } isTargeted: { targeted = $0 }
        .contextMenu {
            Button("Rename\u{2026}", action: rename)
            Button("Delete", role: .destructive, action: delete)
        }
        .help(playlist.name)
    }
}
