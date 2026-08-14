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
    @FocusState private var searchFocused: Bool

    public init() {
        _nav = StateObject(wrappedValue: Navigator())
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
        .environmentObject(nav)
        .background(findShortcut)
        .onReceive(NotificationCenter.default.publisher(for: .kodaFocusSearch)) { _ in
            searchFocused = true
        }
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

    /// ⌘F focuses the search field. Carried by a zero-size button so the shortcut
    /// works whether or not the app installs a Find menu command.
    private var findShortcut: some View {
        Button("Find") { searchFocused = true }
            .keyboardShortcut("f", modifiers: .command)
            .buttonStyle(.plain)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
}
