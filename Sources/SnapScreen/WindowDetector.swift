import AppKit
import CoreGraphics

/// A normal app window that is visible on screen, in CoreGraphics global coordinates.
struct DetectedWindow {
    let id: CGWindowID
    let frame: CGRect
    let ownerName: String
    let title: String
}

enum WindowDetector {
    /// Returns on-screen app windows ordered front-to-back (topmost first).
    static func visibleWindows() -> [DetectedWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let myPID = ProcessInfo.processInfo.processIdentifier

        return info.compactMap { entry in
            guard
                let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid != myPID,
                let number = entry[kCGWindowNumber as String] as? CGWindowID,
                let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }

            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1
            guard alpha > 0.01, bounds.width >= 40, bounds.height >= 40 else { return nil }

            return DetectedWindow(
                id: number,
                frame: bounds,
                ownerName: entry[kCGWindowOwnerName as String] as? String ?? "",
                title: entry[kCGWindowName as String] as? String ?? ""
            )
        }
    }
}
