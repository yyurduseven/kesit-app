import CoreGraphics

/// Whether a MacBook's notch covers the menu bar icon. macOS puts icons from the right edge inwards and doesn't stop at
/// the notch, so on a full menu bar one can end up under it, where it can be neither seen nor clicked.
public enum MenuBarPlace {
    /// `icon` and `iconScreen` are where macOS says the icon is now; the other screens show it as far from their right edge.
    /// `left` and `right` are the free parts of the menu bar on both sides of the notch.
    public static func isUnderNotch(icon: CGRect, iconScreen: CGRect, screen: CGRect, left: CGRect, right: CGRect) -> Bool {
        guard left.width > 0, right.width > 0 else { return false }
        let place = onScreen(icon: icon, iconScreen: iconScreen, screen: screen)
        return place.maxX > left.maxX && place.minX < right.minX
    }

    /// The icon's place on another screen's menu bar.
    public static func onScreen(icon: CGRect, iconScreen: CGRect, screen: CGRect) -> CGRect {
        CGRect(x: screen.maxX - (iconScreen.maxX - icon.minX), y: screen.maxY - (iconScreen.maxY - icon.minY), width: icon.width, height: icon.height)
    }
}
