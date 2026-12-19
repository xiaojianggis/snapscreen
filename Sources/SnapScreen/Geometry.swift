import AppKit

/// Two coordinate systems are in play on macOS:
/// - Quartz / CoreGraphics "global" coordinates (used by CGWindowList and ScreenCaptureKit):
///   origin at the top-left of the main display, y grows downward.
/// - AppKit coordinates (used by NSScreen / NSWindow / NSEvent.mouseLocation):
///   origin at the bottom-left of the main display, y grows upward.
enum Geometry {
    /// Height of the main (menu bar) display, which anchors both coordinate systems.
    static var mainDisplayHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    static func cgRect(fromAppKit r: NSRect) -> CGRect {
        CGRect(x: r.minX, y: mainDisplayHeight - r.maxY, width: r.width, height: r.height)
    }

    static func appKitRect(fromCG r: CGRect) -> NSRect {
        NSRect(x: r.minX, y: mainDisplayHeight - r.maxY, width: r.width, height: r.height)
    }

    static func cgPoint(fromAppKit p: NSPoint) -> CGPoint {
        CGPoint(x: p.x, y: mainDisplayHeight - p.y)
    }
}
