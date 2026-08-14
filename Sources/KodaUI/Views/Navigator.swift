import SwiftUI
import KodaCore

/// Where the content area is pointed. Detail routes carry an id rather than the
/// model object so a route stays cheap, hashable and valid across a rescan.
enum Route: Hashable {
    case home
    case albums
    case artists
    case tracks
    case album(String)   // Album.id
    case artist(String)  // Artist.id
}

/// Back/forward history for the content area. Deliberately not a NavigationStack:
/// the design has one persistent chrome and a browser-style pair of chevrons, which
/// is a plain history stack, not a pushed-view hierarchy.
@MainActor
final class Navigator: ObservableObject {
    @Published private(set) var route: Route = .home
    @Published private(set) var backStack: [Route] = []
    @Published private(set) var forwardStack: [Route] = []

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    /// The top-level section a route belongs to, so the sidebar stays lit while
    /// the user is deep in an album or an artist.
    var section: Route {
        switch route {
        case .album: return .albums
        case .artist: return .artists
        default: return route
        }
    }

    /// Bumped whenever something outside the search field wants the field to give the
    /// keyboard back. RootView watches this and drops focus.
    ///
    /// A counter rather than a Bool: the same request can arrive twice in a row (choosing
    /// the section you are already on), and a Bool would publish no change the second time.
    @Published private(set) var searchDismissals = 0

    func dismissSearch() { searchDismissals &+= 1 }

    func go(_ next: Route) {
        // Before the guard: re-choosing the current section is exactly the path that
        // leaves a blank query holding the keyboard.
        dismissSearch()
        guard next != route else { return }
        backStack.append(route)
        forwardStack.removeAll()
        route = next
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(route)
        route = previous
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(route)
        route = next
    }
}

extension Notification.Name {
    /// Posted by the app's Find command; RootView moves focus to the search field.
    public static let kodaFocusSearch = Notification.Name("koda.focusSearch")
}
