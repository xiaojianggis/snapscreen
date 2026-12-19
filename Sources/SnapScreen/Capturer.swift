import AppKit
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case windowNotFound
    case displayNotFound

    var errorDescription: String? {
        switch self {
        case .windowNotFound: return "That window is no longer available to capture."
        case .displayNotFound: return "Could not find the display to capture."
        }
    }
}

/// Takes the actual screenshot with ScreenCaptureKit (macOS 14+).
enum Capturer {
    static func capture(_ selection: Selection) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }

        switch selection {
        case .window(let detected):
            guard let window = content.windows.first(where: { $0.windowID == detected.id }) else {
                throw CaptureError.windowNotFound
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            config.width = Int(filter.contentRect.width * scale)
            config.height = Int(filter.contentRect.height * scale)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

        case .region(let rect):
            // Use the display that holds most of the selected rectangle.
            let display = content.displays.max { a, b in
                area(a.frame.intersection(rect)) < area(b.frame.intersection(rect))
            }
            guard let display, display.frame.intersects(rect) else { throw CaptureError.displayNotFound }
            let clipped = rect.intersection(display.frame)
            return try await captureDisplay(display, excluding: me,
                                            sourceRect: clipped.offsetBy(dx: -display.frame.minX,
                                                                         dy: -display.frame.minY))

        case .display(let displayID):
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw CaptureError.displayNotFound
            }
            return try await captureDisplay(display, excluding: me, sourceRect: nil)
        }
    }

    private static func captureDisplay(_ display: SCDisplay,
                                       excluding apps: [SCRunningApplication],
                                       sourceRect: CGRect?) async throws -> CGImage {
        let filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        let size = sourceRect?.size ?? CGSize(width: display.width, height: display.height)
        if let sourceRect { config.sourceRect = sourceRect }
        config.width = Int(size.width * scale)
        config.height = Int(size.height * scale)
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private static func area(_ r: CGRect) -> CGFloat {
        r.isNull ? 0 : r.width * r.height
    }
}
