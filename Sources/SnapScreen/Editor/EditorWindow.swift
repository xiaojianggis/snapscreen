import AppKit

/// The annotation editor that opens after a capture.
///
/// Top bar: tools, colors, line width. Bottom bar: undo/redo, Copy, Save, Save As, Done.
/// However the window is closed (Done, Return, Esc, ⌘W or the close button), the edited image
/// is handed to `onFinish`, so edits are never lost.
final class EditorWindow: NSWindow, NSWindowDelegate {
    private static var openEditors: [EditorWindow] = []

    private let canvas: EditorCanvasView
    private let onFinish: (CGImage) -> Void
    private var finished = false

    private let toolControl = NSSegmentedControl()
    private let widthControl = NSSegmentedControl(labels: ["S", "M", "L"], trackingMode: .selectOne,
                                                  target: nil, action: nil)
    private var swatches: [ColorSwatch] = []
    private let colorWell = NSColorWell(style: .minimal)
    private let statusLabel = NSTextField(labelWithString: "")
    private var statusTimer: Timer?

    private static let palette: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .black, .white,
    ]
    private static let widths: [CGFloat] = [2, 4, 8]

    /// Opens an editor for `image`. `pixelsPerPoint` is 2 for Retina captures, 1 otherwise.
    @discardableResult
    static func open(image: CGImage, pixelsPerPoint: CGFloat, onFinish: @escaping (CGImage) -> Void) -> EditorWindow {
        let editor = EditorWindow(image: image, pixelsPerPoint: pixelsPerPoint, onFinish: onFinish)
        openEditors.append(editor)
        NSApp.activate(ignoringOtherApps: true)
        editor.makeKeyAndOrderFront(nil)
        editor.makeFirstResponder(editor.canvas)
        return editor
    }

    private init(image: CGImage, pixelsPerPoint: CGFloat, onFinish: @escaping (CGImage) -> Void) {
        self.canvas = EditorCanvasView(image: image, pixelsPerPoint: pixelsPerPoint)
        self.onFinish = onFinish

        // Size the window to the screenshot's real size, within 90% of the screen.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let barsHeight: CGFloat = 96
        let imageSize = NSSize(width: CGFloat(image.width) / pixelsPerPoint + 24,
                               height: CGFloat(image.height) / pixelsPerPoint + 24)
        let width = min(max(imageSize.width, 640), visible.width * 0.9)
        let height = min(max(imageSize.height + barsHeight, 360), visible.height * 0.9)
        let frame = NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)

        super.init(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                   backing: .buffered, defer: false)
        title = "SnapScreen – \(image.width / Int(max(pixelsPerPoint, 1))) × \(image.height / Int(max(pixelsPerPoint, 1)))"
        isReleasedWhenClosed = false
        minSize = NSSize(width: 640, height: 320)
        delegate = self
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]

        buildUI()

        canvas.onToolChanged = { [weak self] tool in self?.toolControl.selectedSegment = tool.rawValue }
        canvas.onDone = { [weak self] in self?.done() }
        canvas.onCopy = { [weak self] in self?.copyImage() }
        selectColor(Self.palette[0])
        widthControl.selectedSegment = 1
        canvas.strokeWidth = Self.widths[1]
        toolControl.selectedSegment = canvas.tool.rawValue
        showStatus("Copied to clipboard. Draw on it, then press Return when you're done.", sticky: true)
    }

    // MARK: - Layout

    private func buildUI() {
        guard let content = contentView else { return }

        // Tools
        toolControl.segmentCount = EditorTool.allCases.count
        toolControl.trackingMode = .selectOne
        for tool in EditorTool.allCases {
            if let image = NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.title) {
                toolControl.setImage(image, forSegment: tool.rawValue)
            } else {
                toolControl.setLabel(String(tool.title.prefix(4)), forSegment: tool.rawValue)
            }
            toolControl.setToolTip("\(tool.title) (\(tool.shortcut.uppercased()))", forSegment: tool.rawValue)
            toolControl.setWidth(34, forSegment: tool.rawValue)
        }
        toolControl.target = self
        toolControl.action = #selector(toolChanged)

        // Colors
        swatches = Self.palette.map { color in
            let swatch = ColorSwatch(color: color)
            swatch.onClick = { [weak self] in self?.selectColor(color) }
            return swatch
        }
        colorWell.target = self
        colorWell.action = #selector(customColorChanged)
        colorWell.toolTip = "Pick any color"
        colorWell.translatesAutoresizingMaskIntoConstraints = false
        colorWell.widthAnchor.constraint(equalToConstant: 38).isActive = true

        // Width
        widthControl.target = self
        widthControl.action = #selector(widthChanged)
        widthControl.setToolTip("Thin lines, small text", forSegment: 0)
        widthControl.setToolTip("Medium", forSegment: 1)
        widthControl.setToolTip("Thick lines, large text", forSegment: 2)

        let colorStack = NSStackView(views: (swatches as [NSView]) + [colorWell])
        colorStack.spacing = 2
        let topBar = NSStackView(views: [toolControl, separator(), colorStack, separator(), widthControl])
        topBar.orientation = .horizontal
        topBar.spacing = 12
        topBar.alignment = .centerY

        // Bottom bar
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let undoButton = iconButton("arrow.uturn.backward", "Undo (⌘Z)", #selector(undoClicked))
        let redoButton = iconButton("arrow.uturn.forward", "Redo (⇧⌘Z)", #selector(redoClicked))
        let copyButton = NSButton(title: "Copy", target: self, action: #selector(copyImage))
        copyButton.toolTip = "Copy the edited screenshot (⌘C)"
        let saveButton = NSButton(title: "Save", target: self, action: #selector(saveDocument(_:)))
        saveButton.toolTip = "Save to \(Settings.saveFolder.path) (⌘S)"
        let saveAsButton = NSButton(title: "Save As…", target: self, action: #selector(saveDocumentAs(_:)))
        saveAsButton.toolTip = "Choose a name and folder (⇧⌘S)"
        let doneButton = NSButton(title: "Done", target: self, action: #selector(done))
        doneButton.bezelColor = .controlAccentColor
        doneButton.toolTip = "Copy the edited screenshot and close (Return)"

        let bottomBar = NSStackView(views: [undoButton, redoButton, statusLabel, NSView(),
                                            copyButton, saveButton, saveAsButton, doneButton])
        bottomBar.orientation = .horizontal
        bottomBar.spacing = 8
        bottomBar.alignment = .centerY

        for view in [topBar, canvas, bottomBar] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            topBar.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            topBar.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 12),
            topBar.heightAnchor.constraint(equalToConstant: 28),

            canvas.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -10),

            bottomBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            bottomBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            bottomBar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            bottomBar.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    private func separator() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return line
    }

    private func iconButton(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage()
        let button = NSButton(image: image, target: self, action: action)
        button.toolTip = tip
        button.bezelStyle = .texturedRounded
        return button
    }

    // MARK: - Controls

    @objc private func toolChanged() {
        guard let tool = EditorTool(rawValue: toolControl.selectedSegment) else { return }
        canvas.tool = tool
        makeFirstResponder(canvas)
    }

    private func selectColor(_ color: NSColor) {
        canvas.color = color
        swatches.forEach { $0.isSelected = $0.color == color }
        colorWell.color = color
        makeFirstResponder(canvas)
    }

    @objc private func customColorChanged() {
        canvas.color = colorWell.color
        swatches.forEach { $0.isSelected = false }
    }

    @objc private func widthChanged() {
        canvas.strokeWidth = Self.widths[max(0, widthControl.selectedSegment)]
        makeFirstResponder(canvas)
    }

    @objc private func undoClicked() { canvas.undo(nil) }
    @objc private func redoClicked() { canvas.redo(nil) }

    private func showStatus(_ text: String, sticky: Bool = false) {
        statusLabel.stringValue = text
        statusTimer?.invalidate()
        guard !sticky else { return }
        statusTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            self?.statusLabel.stringValue = ""
        }
    }

    // MARK: - Output (also reachable from the File and Edit menus)

    @objc func copyImage() {
        ScreenshotOutput.copyToClipboard(canvas.renderedImage())
        showStatus("✓ Copied to clipboard. Press ⌘V to paste.")
    }

    @objc func saveDocument(_ sender: Any?) {
        do {
            let url = try ScreenshotOutput.saveToFolder(canvas.renderedImage())
            showStatus("✓ Saved as \(url.lastPathComponent)")
        } catch {
            ScreenshotOutput.showError(error)
        }
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        ScreenshotOutput.saveWithDialog(canvas.renderedImage()) { [weak self] url in
            if let url { self?.showStatus("✓ Saved as \(url.lastPathComponent)") }
        }
    }

    @objc func done() {
        performClose(nil)
    }

    // MARK: - Closing

    func windowWillClose(_ notification: Notification) {
        guard !finished else { return }
        finished = true
        let result = canvas.renderedImage()
        NSColorPanel.shared.close()
        Self.openEditors.removeAll { $0 === self }
        onFinish(result)
    }
}

/// A round color button in the editor's toolbar.
private final class ColorSwatch: NSView {
    let color: NSColor
    var onClick: (() -> Void)?
    var isSelected = false { didSet { needsDisplay = true } }

    init(color: NSColor) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 22).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: 22, height: 22) }

    override func draw(_ dirtyRect: NSRect) {
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4))
        color.setFill()
        dot.fill()
        NSColor.separatorColor.setStroke()
        dot.lineWidth = 1
        dot.stroke()
        if isSelected {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 2
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
