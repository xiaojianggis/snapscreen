import AppKit

/// Small floating card shown in the bottom-right corner after each capture.
/// It confirms the image is on the clipboard and offers Save / Save As.
/// Closes by itself after a few seconds unless the mouse is over it.
final class PreviewPanel: NSPanel {
    private let image: CGImage
    private var savedURL: URL?
    private var closeTimer: Timer?
    private let statusLabel = NSTextField(labelWithString: "")
    private var hovering = false

    private static var current: PreviewPanel?

    static func show(image: CGImage, autoSavedTo url: URL?) {
        current?.close()
        let panel = PreviewPanel(image: image, savedURL: url)
        current = panel
        panel.orderFrontRegardless()
        panel.scheduleClose()
    }

    private init(image: CGImage, savedURL: URL?) {
        self.image = image
        self.savedURL = savedURL

        let width: CGFloat = 300
        let thumbMax = NSSize(width: width - 24, height: 170)
        let aspect = CGFloat(image.width) / max(CGFloat(image.height), 1)
        var thumbSize = NSSize(width: thumbMax.width, height: thumbMax.width / aspect)
        if thumbSize.height > thumbMax.height {
            thumbSize = NSSize(width: thumbMax.height * aspect, height: thumbMax.height)
        }
        let height = thumbSize.height + 92

        let screen = NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let frame = NSRect(x: visible.maxX - width - 20, y: visible.minY + 20, width: width, height: height)

        super.init(contentRect: frame,
                   styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        level = .floating
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let content = HoverView(frame: NSRect(origin: .zero, size: frame.size))
        content.onHoverChange = { [weak self] inside in
            self?.hovering = inside
            if !inside { self?.scheduleClose() }
        }
        contentView = content

        // Thumbnail (draggable into other apps as a file is a later improvement)
        let imageView = NSImageView(frame: NSRect(x: (width - thumbSize.width) / 2, y: 80,
                                                  width: thumbSize.width, height: thumbSize.height))
        imageView.image = NSImage(cgImage: image, size: .zero)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        content.addSubview(imageView)

        statusLabel.frame = NSRect(x: 12, y: 50, width: width - 24, height: 20)
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingMiddle
        content.addSubview(statusLabel)
        updateStatus()

        let saveButton = NSButton(title: "Save", target: self, action: #selector(saveToFolder))
        saveButton.keyEquivalent = "s"
        saveButton.keyEquivalentModifierMask = .command
        saveButton.toolTip = "Save to \(Settings.saveFolder.path) (⌘S)"
        let saveAsButton = NSButton(title: "Save As…", target: self, action: #selector(saveAs))
        let closeButton = NSButton(title: "Close", target: self, action: #selector(closeNow))
        closeButton.keyEquivalent = "\u{1b}"

        let buttons = NSStackView(views: [saveButton, saveAsButton, closeButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.frame = NSRect(x: 12, y: 12, width: width - 24, height: 30)
        buttons.distribution = .fillEqually
        content.addSubview(buttons)
    }

    override var canBecomeKey: Bool { true }

    private func updateStatus() {
        if let savedURL {
            statusLabel.stringValue = "✓ Copied to clipboard · Saved as \(savedURL.lastPathComponent)"
        } else {
            statusLabel.stringValue = "✓ Copied to clipboard. Press ⌘V to paste."
        }
    }

    private func scheduleClose(after seconds: TimeInterval = 6) {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self, !self.hovering, self.attachedSheet == nil else { return }
            self.closeNow()
        }
    }

    @objc private func saveToFolder() {
        do {
            savedURL = try ScreenshotOutput.saveToFolder(image)
            updateStatus()
            scheduleClose(after: 3)
        } catch {
            ScreenshotOutput.showError(error)
        }
    }

    @objc private func saveAs() {
        closeTimer?.invalidate()
        ScreenshotOutput.saveWithDialog(image) { [weak self] url in
            guard let self else { return }
            if let url { self.savedURL = url; self.updateStatus() }
            self.scheduleClose(after: 3)
        }
    }

    @objc private func closeNow() {
        closeTimer?.invalidate()
        orderOut(nil)
        if PreviewPanel.current === self { PreviewPanel.current = nil }
    }
}

/// Reports when the mouse enters/leaves, so the preview stays open while you're using it.
private final class HoverView: NSVisualEffectView {
    var onHoverChange: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHoverChange?(true) }
    override func mouseExited(with event: NSEvent) { onHoverChange?(false) }
}
