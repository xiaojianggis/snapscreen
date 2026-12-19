import AppKit
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var overlay: SelectionOverlay?
    private var lastImage: CGImage?
    private var autoSaveItem: NSMenuItem!
    private var saveLastItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenuBar()

        // ⌘⇧D starts a capture from anywhere.
        hotKey = HotKey(keyCode: kVK_ANSI_D, modifiers: cmdKey | shiftKey) { [weak self] in
            self?.startCapture()
        }

        // Ask for Screen Recording permission up front (macOS shows its own prompt once).
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
    }

    // MARK: - Menu bar

    private func setUpMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "SnapScreen")
        }

        let menu = NSMenu()
        let capture = NSMenuItem(title: "Take Screenshot", action: #selector(startCapture), keyEquivalent: "d")
        capture.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(capture)

        saveLastItem = NSMenuItem(title: "Save Last Screenshot…", action: #selector(saveLast), keyEquivalent: "")
        menu.addItem(saveLastItem)

        menu.addItem(.separator())

        autoSaveItem = NSMenuItem(title: "Also Save Every Screenshot to Folder",
                                  action: #selector(toggleAutoSave), keyEquivalent: "")
        menu.addItem(autoSaveItem)
        menu.addItem(NSMenuItem(title: "Choose Save Folder…", action: #selector(chooseFolder), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Save Folder", action: #selector(openFolder), keyEquivalent: ""))

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit SnapScreen", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        menu.items.forEach { if $0.action != #selector(NSApplication.terminate(_:)) { $0.target = self } }
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        refreshMenu()
    }

    private func refreshMenu() {
        autoSaveItem.state = Settings.autoSave ? .on : .off
        autoSaveItem.toolTip = "Folder: \(Settings.saveFolder.path)"
        saveLastItem.isEnabled = lastImage != nil
    }

    // MARK: - Capture flow

    @objc func startCapture() {
        guard overlay == nil else { return } // already selecting
        let overlay = SelectionOverlay { [weak self] selection in
            self?.overlay = nil
            guard let selection else { return } // cancelled
            self?.capture(selection)
        }
        self.overlay = overlay
        overlay.show()
    }

    private func capture(_ selection: Selection) {
        Task {
            // Give the window server a moment to remove the overlay before capturing.
            try? await Task.sleep(nanoseconds: 80_000_000)
            do {
                let image = try await Capturer.capture(selection)
                await MainActor.run { self.handleCaptured(image) }
            } catch {
                await MainActor.run { ScreenshotOutput.showError(error) }
            }
        }
    }

    private func handleCaptured(_ image: CGImage) {
        lastImage = image

        // 1. Always put it on the clipboard so it can be pasted right away.
        ScreenshotOutput.copyToClipboard(image)

        // 2. Optionally also write it to disk.
        var savedURL: URL?
        if Settings.autoSave {
            do { savedURL = try ScreenshotOutput.saveToFolder(image) } catch { ScreenshotOutput.showError(error) }
        }

        NSSound(named: "Tink")?.play()
        PreviewPanel.show(image: image, autoSavedTo: savedURL)
        refreshMenu()
    }

    // MARK: - Menu actions

    @objc private func saveLast() {
        guard let lastImage else { return }
        ScreenshotOutput.saveWithDialog(lastImage)
    }

    @objc private func toggleAutoSave() {
        Settings.autoSave.toggle()
        refreshMenu()
    }

    @objc private func chooseFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = Settings.saveFolder
        panel.prompt = "Use This Folder"
        if panel.runModal() == .OK, let url = panel.url {
            Settings.saveFolder = url
            refreshMenu()
        }
    }

    @objc private func openFolder() {
        let folder = Settings.saveFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) { refreshMenu() }
}
