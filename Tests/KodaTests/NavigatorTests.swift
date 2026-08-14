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

    @Test func openingAnAlbumFromHomeKeepsHomeLit() {
        let nav = Navigator()
        #expect(nav.section == .home)

        nav.go(.album("marion vale\u{1F}late night"))
        #expect(nav.route == .album("marion vale\u{1F}late night"))
        #expect(nav.section == .home, "an album opened from Home must not light Albums")
    }

    @Test func openingAnAlbumFromAlbumsKeepsAlbumsLit() {
        let nav = Navigator()
        nav.go(.albums)
        nav.go(.album("marion vale\u{1F}late night"))
        #expect(nav.section == .albums)
    }

    @Test func historyRestoresTheSectionItWasPushedWith() {
        let nav = Navigator()
        nav.go(.albums)
        nav.go(.album("a"))
        nav.go(.home)
        nav.go(.album("b"))
        #expect(nav.section == .home)

        nav.goBack()                 // back to .home
        #expect(nav.section == .home)
        nav.goBack()                 // back to .album("a"), reached from Albums
        #expect(nav.route == .album("a"))
        #expect(nav.section == .albums)

        nav.goForward()
        #expect(nav.route == .home)
        #expect(nav.section == .home)
    }

    @Test func openingAnArtistFromHomeKeepsHomeLit() {
        let nav = Navigator()
        nav.go(.artist("aviare"))
        #expect(nav.route == .artist("aviare"))
        #expect(nav.section == .home, "an artist opened from Home must not light Artists")
    }

    @Test func aPlaylistIsItsOwnSection() {
        let nav = Navigator()
        nav.go(.playlist(7))
        #expect(nav.section == .playlist(7))
        nav.go(.album("a"))
        #expect(nav.section == .playlist(7))
    }
}
