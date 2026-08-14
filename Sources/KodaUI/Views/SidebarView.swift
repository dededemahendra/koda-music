import SwiftUI

/// A user playlist as the sidebar needs it. Playlists are not part of this slice;
/// the section renders only when this list has content, so the design is ready
/// without showing an empty heading.
struct SidebarPlaylist: Identifiable, Hashable {
    let id: Int64
    let name: String
    let trackCount: Int
}

/// Fixed-width navigation column.
///
/// Hand-rolled rather than a NavigationSplitView: the split view injects its own
/// divider, lets the user drag the width away from the fixed 160pt, adds a
/// "Toggle Sidebar" item to the Help menu, and needs five extra modifiers before it
/// will even reach #0A0A0A.
struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator

    var playlists: [SidebarPlaylist] = []

    private let items: [(route: Route, title: String, icon: String)] = [
        (.home, "Home", "house.fill"),
        (.albums, "Albums", "square.grid.2x2.fill"),
        (.artists, "Artists", "music.mic"),
        (.tracks, "Tracks", "music.note.list")
    ]

    /// Search replaces the content area wherever the user happens to be, so while it
    /// has text no library section is the truth. The section rows go dark and search
    /// takes the marker instead.
    private var searching: Bool {
        !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Clearance for the traffic lights of the hidden title bar, and the left half
            // of the window's only drag handle.
            WindowDragArea()
                .frame(height: Theme.trafficLightInset - 34)
                .frame(maxWidth: .infinity)

            Text("Koda")
                .font(.kodaWordmark)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)

            ForEach(items, id: \.title) { item in
                SidebarRow(
                    title: item.title,
                    icon: item.icon,
                    selected: !searching && nav.section == item.route
                ) {
                    // Choosing a section leaves search, otherwise the row would light
                    // up over a page the user cannot see.
                    model.searchQuery = ""
                    nav.go(item.route)
                }
            }

            if searching {
                SidebarRow(
                    title: "Search",
                    icon: "magnifyingglass",
                    selected: true
                ) {
                    NotificationCenter.default.post(name: .kodaFocusSearch, object: nil)
                }
            }

            if !playlists.isEmpty {
                Text("PLAYLISTS")
                    .font(.kodaLabel)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 16)
                    .padding(.top, Theme.gapWide)
                    .padding(.bottom, Theme.gapTight)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(playlists) { playlist in
                            PlaylistRow(playlist: playlist)
                        }
                    }
                }
                .scrollIndicators(.never)
            }

            Spacer(minLength: Theme.gapWide)

            SidebarFooter()
        }
        .frame(width: Theme.sidebarWidth, alignment: .leading)
        .frame(maxHeight: .infinity)
    }
}

struct SidebarRow: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .frame(width: 16)
                Text(title).font(.kodaMedium)
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected || hover ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 16)
            .frame(height: Theme.sidebarRowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                if selected {
                    HStack(spacing: 0) {
                        Rectangle().fill(Theme.accent).frame(width: 2)
                        Rectangle().fill(Color.white.opacity(0.06))
                    }
                } else if hover {
                    Rectangle().fill(Theme.rowHover)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct PlaylistRow: View {
    let playlist: SidebarPlaylist
    @State private var hover = false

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
        .foregroundStyle(hover ? Theme.textPrimary : Theme.textSecondary)
        .padding(.horizontal, 16)
        .frame(height: 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { if hover { Rectangle().fill(Theme.rowHover) } }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

/// Library controls, parked at the bottom out of the way of navigation.
private struct SidebarFooter: View {
    @EnvironmentObject private var model: AppModel
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            HStack(spacing: 4) {
                Button {
                    Task { await model.chooseFolder() }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                        Text("Add folder…").font(.kodaSmall).lineLimit(1)
                    }
                    .foregroundStyle(hover ? Theme.textPrimary : Theme.textTertiary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 }

                Spacer(minLength: 0)

                IconButton(symbol: "arrow.clockwise", size: 10,
                           enabled: !model.libraryFolders.isEmpty && model.scanProgress == nil,
                           help: "Rescan library") {
                    Task { await model.rescan() }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(height: 36)
        }
    }
}
