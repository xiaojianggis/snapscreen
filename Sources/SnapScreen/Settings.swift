import Foundation

/// User preferences, stored in UserDefaults.
enum Settings {
    private static let defaults = UserDefaults.standard
    private static let autoSaveKey = "autoSaveToFolder"
    private static let saveFolderKey = "saveFolderPath"
    private static let openEditorKey = "openEditorAfterCapture"

    /// When on (the default), the annotation editor opens after every capture.
    static var openEditorAfterCapture: Bool {
        get { defaults.object(forKey: openEditorKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: openEditorKey) }
    }

    /// When on, every screenshot is also written to `saveFolder` automatically
    /// (it is always copied to the clipboard either way).
    static var autoSave: Bool {
        get { defaults.bool(forKey: autoSaveKey) }
        set { defaults.set(newValue, forKey: autoSaveKey) }
    }

    /// Folder used by auto-save and the "Save" button. Defaults to ~/Desktop, like macOS screenshots.
    static var saveFolder: URL {
        get {
            if let path = defaults.string(forKey: saveFolderKey) {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop")
        }
        set { defaults.set(newValue.path, forKey: saveFolderKey) }
    }
}
