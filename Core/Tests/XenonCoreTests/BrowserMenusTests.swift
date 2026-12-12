import Testing
import XenonCore

@Suite("Browser menus")
struct BrowserMenusTests {
    /// Twelve 44pt rows and their section gaps stand above the address of the smallest supported phone at the
    /// default text size, so its everyday actions and Settings show without scrolling the menu.
    @Test func pageMenuTopLevelFitsAPhoneWithEveryItemStillOffered() {
        #expect(PageMenuItem.topLevelRows(hiding: []) <= 12)
        let offered = PageMenuItem.sections.flatMap { $0.items + $0.more }
        #expect(offered.count == PageMenuItem.allCases.count)
        #expect(Set(offered) == Set(PageMenuItem.allCases))
    }

    @Test func hiddenPageMenuItemsKeepTheirStoredNames() {
        let stored = "darkPage,history,readingListOpen,unknown"
        let hidden = PageMenuItem.hidden(stored)
        #expect(hidden == [.darkPage, .history, .readingListOpen])
        #expect(PageMenuItem.store(hidden: hidden) == "darkPage,history,readingListOpen")
        // A submenu whose items are all hidden takes no row.
        let library = PageMenuItem.sections[1]
        #expect(library.shown(hiding: Set(library.more)).more.isEmpty)
        #expect(PageMenuItem.topLevelRows(hiding: Set(library.more)) == PageMenuItem.topLevelRows(hiding: []) - 1)
    }
}
