import SwiftUI
import KodaCore

/// Where the content area is pointed. Detail routes carry an id rather than the
/// model object so a route stays cheap, hashable and valid across a rescan.
enum Route: Hashable {
    case home
    case albums
    case artists
    case tracks
    case album(String)    // Album.id
    case artist(String)   // Artist.id
    case playlist(Int64)  // Playlist.id

    /// True for the routes the sidebar has a row for. An album and an artist are reached
    /// *from* a section and never become one — which is why opening an album from Home
    /// must leave Home lit.
    var isSidebarSection: Bool {
        switch self {
        case .home, .albums, .artists, .tracks, .playlist: return true
        case .album, .artist: return false
        }
    }
}

/// Back/forward history for the content area. Deliberately not a NavigationStack:
/// the design has one persistent chrome and a browser-style pair of chevrons, which
/// is a plain history stack, not a pushed-view hierarchy.
@MainActor
final class Navigator: ObservableObject {

    /// A route together with the sidebar section the user was in when they took it.
    /// Stored as a pair so back and forward restore both at once; deriving the section
    /// from the route alone is what lit a page nobody had visited.
    struct Entry: Hashable {
        var route: Route
        var section: Route
    }

    @Published private(set) var route: Route = .home
    @Published private(set) var section: Route = .home
    @Published private(set) var backStack: [Entry] = []
    @Published private(set) var forwardStack: [Entry] = []

    /// Bumped whenever something outside the search field wants the field to give the
    /// keyboard back. RootView watches this and drops focus.
    ///
    /// A counter rather than a Bool: the same request can arrive twice in a row (choosing
    /// the section you are already on), and a Bool would publish no change the second time.
    @Published private(set) var searchDismissals = 0

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func dismissSearch() { searchDismissals &+= 1 }

    func go(_ next: Route) {
        // Before the guard: re-choosing the current section is exactly the path that
        // leaves a blank query holding the keyboard.
        dismissSearch()
        guard next != route else { return }
        backStack.append(Entry(route: route, section: section))
        forwardStack.removeAll()
        route = next
        if next.isSidebarSection { section = next }
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(Entry(route: route, section: section))
        route = previous.route
        section = previous.section
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(Entry(route: route, section: section))
        route = next.route
        section = next.section
    }

    /// A playlist that has just been deleted must not leave the content area pointing at it.
    func leaveIfShowing(playlist id: Int64) {
        backStack.removeAll { $0.route == .playlist(id) || $0.section == .playlist(id) }
        forwardStack.removeAll { $0.route == .playlist(id) || $0.section == .playlist(id) }
        if section == .playlist(id) { section = .home }
        if route == .playlist(id) { route = .home }
    }
}

extension Notification.Name {
    /// Posted by the app's Find command; RootView moves focus to the search field.
    public static let kodaFocusSearch = Notification.Name("koda.focusSearch")
}
