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
}
