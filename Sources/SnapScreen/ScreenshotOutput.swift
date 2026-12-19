import AppKit
import UniformTypeIdentifiers

/// Where a finished screenshot goes: the clipboard (always) and, optionally, a file.
enum ScreenshotOutput {
    // MARK: Clipboard

    /// Puts the image on the clipboard as PNG and TIFF, so Cmd+V works in
    /// Slack, Mail, Messages, Notes, Preview, Google Docs, Word, etc.
    static func copyToClipboard(_ image: CGImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let item = NSPasteboardItem()
        if let png = pngData(image) { item.setData(png, forType: .png) }
        let bitmap = NSBitmapImageRep(cgImage: image)
        if let tiff = bitmap.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        pasteboard.writeObjects([item])
    }

    // MARK: Saving

    static func pngData(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// File name in the same style as macOS screenshots, e.g. "SnapScreen 2026-12-19 at 09.51.03.png".
    static func defaultFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "SnapScreen \(formatter.string(from: date)).png"
    }

    /// Saves straight into the chosen save folder (no dialog). Returns the file URL.
    @discardableResult
    static func saveToFolder(_ image: CGImage, folder: URL = Settings.saveFolder) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent(defaultFileName())
        // Avoid overwriting if two shots land in the same second.
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(defaultFileName().replacingOccurrences(of: ".png", with: " (\(n)).png"))
            n += 1
        }
        try write(image, to: url)
        return url
    }

    /// Shows a Save dialog. Calls back with the saved URL, or nil if the user cancelled.
    static func saveWithDialog(_ image: CGImage, completion: ((URL?) -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = defaultFileName()
        panel.directoryURL = Settings.saveFolder
        panel.canCreateDirectories = true
        panel.level = .modalPanel
        panel.begin { response in
            guard response == .OK, let url = panel.url else { completion?(nil); return }
            do {
                try write(image, to: url)
                completion?(url)
            } catch {
                showError(error)
                completion?(nil)
            }
        }
    }

    static func write(_ image: CGImage, to url: URL) throws {
        let bitmap = NSBitmapImageRep(cgImage: image)
        let isJPEG = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        let data = isJPEG
            ? bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
            : bitmap.representation(using: .png, properties: [:])
        guard let data else {
            throw NSError(domain: "SnapScreen", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Could not encode the image."])
        }
        try data.write(to: url, options: .atomic)
    }

    static func showError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert(error: error)
        alert.runModal()
    }
}
