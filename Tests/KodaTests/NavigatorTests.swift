import Testing
@testable import KodaUI

@Suite("Navigator")
@MainActor
struct NavigatorTests {

    @Test func goPushesHistory() {
        let nav = Navigator()
        #expect(nav.route == .home)
        #expect(!nav.canGoBack)

        nav.go(.albums)
        #expect(nav.route == .albums)
        #expect(nav.canGoBack)

        nav.goBack()
        #expect(nav.route == .home)
        #expect(nav.canGoForward)
    }

    @Test func navigatingAnywhereAsksSearchToGiveUpTheKeyboard() {
        let nav = Navigator()
        let before = nav.searchDismissals

        nav.go(.albums)
        #expect(nav.searchDismissals == before + 1)

        // Choosing the section you are already on still has to release the field:
        // that is the exact path that leaves an empty query holding the keyboard.
        nav.go(.albums)
        #expect(nav.searchDismissals == before + 2)

        nav.dismissSearch()
        #expect(nav.searchDismissals == before + 3)
    }
}
