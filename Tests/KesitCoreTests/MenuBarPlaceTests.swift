import CoreGraphics
import Testing
@testable import KesitCore

/// Measured on a 14-inch MacBook Pro: the notch leaves 663 points on the left and 664 on the right.
@Suite struct MenuBarPlaceTests {
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let left = CGRect(x: 0, y: 950, width: 663, height: 32), right = CGRect(x: 848, y: 950, width: 664, height: 32)
    let tall = CGRect(x: -1200, y: -504, width: 1200, height: 1920)

    private func hidden(_ icon: CGRect, on screen: CGRect) -> Bool {
        MenuBarPlace.isUnderNotch(icon: icon, iconScreen: screen, screen: laptop, left: left, right: right)
    }

    @Test func halfUnderTheNotchCounts() {
        #expect(hidden(CGRect(x: 828, y: 949, width: 34, height: 33), on: laptop))
        #expect(!hidden(CGRect(x: 848, y: 949, width: 34, height: 33), on: laptop))
        #expect(!hidden(CGRect(x: 1225, y: 949, width: 34, height: 33), on: laptop))
    }

    @Test func knownFromAnotherScreensMenuBar() {
        // macOS gives the icon's place on the screen in use; 684 points from the right edge is under the laptop's notch.
        #expect(hidden(CGRect(x: -684, y: 1386, width: 32, height: 30), on: tall))
        #expect(!hidden(CGRect(x: -287, y: 1386, width: 32, height: 30), on: tall))
        #expect(MenuBarPlace.onScreen(icon: CGRect(x: -287, y: 1386, width: 32, height: 30), iconScreen: tall, screen: laptop) == CGRect(x: 1225, y: 952, width: 32, height: 30))
    }

    @Test func screensWithoutANotchHideNothing() {
        #expect(!MenuBarPlace.isUnderNotch(icon: CGRect(x: -684, y: 1386, width: 32, height: 30), iconScreen: tall, screen: tall, left: .zero, right: .zero))
    }
}
