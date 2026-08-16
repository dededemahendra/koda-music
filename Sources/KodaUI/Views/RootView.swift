import Foundation
import SwiftUI
import KodaCore

/// The window: fixed sidebar, content column, and the transport bar under both.
///
/// The sidebar is a plain HStack child rather than a NavigationSplitView. The split
/// view could not be dressed down to this design — it injects its own divider, lets
/// the user drag the fixed 160pt width around, and adds a "Toggle Sidebar" item to
/// the Help menu that was never asked for.
public struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var nav = Navigator()

    @State private var showNowPlaying = false
    @State private var showQueue = false
    @State private var dropTargeted = false
    @FocusState private var searchFocused: Bool

    public init() {
        // Development affordance: NSOpenPanel isn't the only thing that can't be driven
        // headlessly — nor can the sidebar. KODA_INITIAL_VIEW picks the opening view for
        // screenshot and other headless runs; unset or unrecognised, it's Home as usual.
        let initial = Route.parseInitialView(ProcessInfo.processInfo.environment["KODA_INITIAL_VIEW"]) ?? .home
        _nav = StateObject(wrappedValue: Navigator(initialRoute: initial))
    }

    /// Seam for screenshot and preview harnesses that need to drive the route from
    /// outside. Production code uses `init()`.
    init(navigator: Navigator) {
        _nav = StateObject(wrappedValue: navigator)
    }

    private var isFirstRun: Bool {
        model.libraryFolders.isEmpty && model.tracks.isEmpty
    }

    public var body: some View {
        Group {
            if isFirstRun {
                EmptyLibraryView()
            } else {
                shell
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .background(Theme.canvas)
        // Dropping music on the window adds it, on the first-run screen and in the app
        // proper alike — which is why this sits on the Group rather than inside `shell`.
        // The library is folder-based, so a dropped track stands for the folder it is in;
        // kodaFoldersForDrop decides, and is tested.
        .dropDestination(for: URL.self) { urls, _ in
            Task { await model.addDroppedItems(urls) }
            return true
        } isTargeted: { dropTargeted = $0 }
        .overlay { if dropTargeted { dropInvitation } }
        .environmentObject(nav)
        .onReceive(NotificationCenter.default.publisher(for: .kodaFocusSearch)) { _ in
            searchFocused = true
        }
        .onChange(of: nav.searchDismissals) { _, _ in
            searchFocused = false
        }
        // The user reaching for a different track means the pointer has left the search
        // field. If the field kept the keyboard, the next Space would be typed into it
        // rather than pausing. Deliberately keyed off `userDidStartTrack`, not
        // `currentTrack`: the engine's own auto-advance also changes `currentTrack` and
        // must not steal focus out from under someone still typing a query.
        .onChange(of: model.userDidStartTrack) { _, _ in
            searchFocused = false
        }
        // Now Playing is an opaque full-screen overlay (see `shell`'s outer ZStack): it
        // covers the search field without ever moving focus off it, so the field is left
        // invisibly holding the keyboard unless something releases it here.
        .onChange(of: showNowPlaying) { _, opened in
            if opened { searchFocused = false }
        }
    }

    /// Shown only while something is held over the window. Never hit-testable: it must
    /// not become the thing the drop lands on.
    private var dropInvitation: some View {
        ZStack {
            Theme.accentSoft
            VStack(spacing: Theme.gap) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 32, weight: .ultraLight))
                    .foregroundStyle(Theme.accent)
                Text("Add to your library")
                    .font(.kodaSubhead)
                    .foregroundStyle(Theme.textPrimary)
                Text("A folder is added as it is. A track adds the folder it sits in.")
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .overlay {
            Rectangle().strokeBorder(Theme.accent, lineWidth: 2)
        }
        .allowsHitTesting(false)
    }

    private var shell: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 0) {
                    SidebarView()
                        .background(Theme.sidebar)
                    Hairline(vertical: true)

                    VStack(spacing: 0) {
                        TopBarView(searchFocused: $searchFocused)
                        content
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.canvas)

                    if showQueue {
                        QueuePanel { showQueue = false }
                            .transition(.move(edge: .trailing))
                    }
                }

                if showNowPlaying {
                    NowPlayingView { showNowPlaying = false }
                        .transition(.move(edge: .bottom))
                }
            }
            .animation(Theme.panelMove, value: showQueue)
            .animation(Theme.panelMove, value: showNowPlaying)

            if let progress = model.scanProgress {
                ScanProgressView(progress: progress)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let error = model.lastError {
                ErrorBanner(message: error)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            TransportBar(showNowPlaying: $showNowPlaying, showQueue: $showQueue)
        }
        .animation(.easeOut(duration: 0.2), value: model.scanProgress)
        .animation(.easeOut(duration: 0.2), value: model.lastError)
    }

    @ViewBuilder
    private var content: some View {
        if !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            SearchResultsView()
        } else {
            switch nav.route {
            case .home:
                HomeView()
            case .albums:
                AlbumGridView()
            case .artists:
                ArtistListView()
            case .tracks:
                TrackListView()
            case .album(let id):
                if let album = model.albums.first(where: { $0.id == id }) {
                    AlbumDetailView(album: album)
                } else {
                    missing("This album is no longer in your library.")
                }
            case .artist(let id):
                if let artist = model.artists.first(where: { $0.id == id }) {
                    ArtistDetailView(artist: artist)
                } else {
                    missing("This artist is no longer in your library.")
                }
            case .playlist(let id):
                if let playlist = model.playlists.first(where: { $0.id == id }) {
                    PlaylistDetailView(playlist: playlist)
                } else {
                    missing("This playlist is no longer in your library.")
                }
            }
        }
    }

    private func missing(_ message: String) -> some View {
        EmptyStateView(
            symbol: "questionmark.circle",
            title: "Not found",
            message: message,
            actionTitle: "Back to Home",
            action: { nav.go(.home) }
        )
    }

}
