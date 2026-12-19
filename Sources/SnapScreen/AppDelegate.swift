import AppKit
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var overlay: SelectionOverlay?
    private var lastImage: CGImage?
    private var autoSaveItem: NSMenuItem!
    private var saveLastItem: NSMenuItem!
    private var editLastItem: NSMenuItem!
    private var openEditorItem: NSMenuItem!
    private var lastPixelsPerPoint: CGFloat = 2

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenuBar()
        setUpMainMenu()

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

        editLastItem = NSMenuItem(title: "Edit Last Screenshot…", action: #selector(editLast), keyEquivalent: "")
        menu.addItem(editLastItem)
        saveLastItem = NSMenuItem(title: "Save Last Screenshot…", action: #selector(saveLast), keyEquivalent: "")
        menu.addItem(saveLastItem)

        menu.addItem(.separator())

        openEditorItem = NSMenuItem(title: "Open Editor After Capture",
                                    action: #selector(toggleOpenEditor), keyEquivalent: "")
        menu.addItem(openEditorItem)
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
        editLastItem.isEnabled = lastImage != nil
        openEditorItem.state = Settings.openEditorAfterCapture ? .on : .off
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
                let scale = Self.pixelsPerPoint(of: image, for: selection)
                await MainActor.run { self.handleCaptured(image, pixelsPerPoint: scale) }
            } catch {
                await MainActor.run { ScreenshotOutput.showError(error) }
            }
        }
    }

    private func handleCaptured(_ image: CGImage, pixelsPerPoint: CGFloat) {
        lastImage = image
        lastPixelsPerPoint = pixelsPerPoint
        NSSound(named: "Tink")?.play()

        // Always put it on the clipboard right away, so it can be pasted even before editing.
        ScreenshotOutput.copyToClipboard(image)
        refreshMenu()

        if Settings.openEditorAfterCapture {
            openEditor(image, pixelsPerPoint: pixelsPerPoint)
        } else {
            finishScreenshot(image)
        }
    }

    /// Opens the annotation editor. When it closes, the edited image replaces the clipboard.
    private func openEditor(_ image: CGImage, pixelsPerPoint: CGFloat) {
        EditorWindow.open(image: image, pixelsPerPoint: pixelsPerPoint) { [weak self] edited in
            self?.finishScreenshot(edited)
        }
    }

    /// Final step for every screenshot: clipboard, optional auto-save, and the preview card.
    private func finishScreenshot(_ image: CGImage) {
        lastImage = image

        // 1. Always put it on the clipboard so it can be pasted right away.
        ScreenshotOutput.copyToClipboard(image)

        // 2. Optionally also write it to disk.
        var savedURL: URL?
        if Settings.autoSave {
            do { savedURL = try ScreenshotOutput.saveToFolder(image) } catch { ScreenshotOutput.showError(error) }
        }

        PreviewPanel.show(image: image, autoSavedTo: savedURL)
        refreshMenu()
    }

    /// 2 for Retina captures, 1 for standard displays.
    private static func pixelsPerPoint(of image: CGImage, for selection: Selection) -> CGFloat {
        let pointWidth: CGFloat
        switch selection {
        case .window(let window): pointWidth = window.frame.width
        case .region(let rect): pointWidth = rect.width
        case .display(let id): pointWidth = CGDisplayBounds(id).width
        }
        guard pointWidth > 0 else { return 2 }
        return max(1, min(3, (CGFloat(image.width) / pointWidth).rounded()))
    }

    // MARK: - Menu actions

    @objc private func saveLast() {
        guard let lastImage else { return }
        ScreenshotOutput.saveWithDialog(lastImage)
    }

    @objc private func editLast() {
        guard let lastImage else { return }
        openEditor(lastImage, pixelsPerPoint: lastPixelsPerPoint)
    }

    @objc private func toggleOpenEditor() {
        Settings.openEditorAfterCapture.toggle()
        refreshMenu()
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

// MARK: - Main menu

extension AppDelegate {
    /// SnapScreen has no menu bar of its own (it lives in the status bar), but a main menu is still
    /// needed so ⌘Z, ⌘C, ⌘V, ⌘S and ⌘W work in the editor and its text boxes.
    fileprivate func setUpMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit SnapScreen", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        main.addItem(submenuItem(appMenu, title: "SnapScreen"))

        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(NSMenuItem(title: "Save", action: #selector(EditorWindow.saveDocument(_:)), keyEquivalent: "s"))
        let saveAs = NSMenuItem(title: "Save As…", action: #selector(EditorWindow.saveDocumentAs(_:)), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(saveAs)
        fileMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        main.addItem(submenuItem(fileMenu, title: "File"))

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: #selector(EditorCanvasView.undo(_:)), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: #selector(EditorCanvasView.redo(_:)), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        main.addItem(submenuItem(editMenu, title: "Edit"))

        NSApp.mainMenu = main
    }

    private func submenuItem(_ menu: NSMenu, title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) { refreshMenu() }
}
