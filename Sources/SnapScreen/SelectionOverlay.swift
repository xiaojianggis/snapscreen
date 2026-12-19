import AppKit

/// Full-screen, see-through overlay shown on every display while the user picks what to capture.
///
/// - Move the mouse: the window under the cursor is highlighted (automatic window detection).
/// - Click: capture the highlighted window (or the whole display if there is no window there).
/// - Drag: capture a custom rectangle.
/// - Esc or right-click: cancel.
final class SelectionOverlay {
    private var overlayWindows: [OverlayWindow] = []
    private let candidates: [DetectedWindow]
    private var completion: ((Selection?) -> Void)?

    // Shared state across all displays, in CoreGraphics global coordinates.
    fileprivate var hoveredWindow: DetectedWindow?
    fileprivate var dragStart: CGPoint?
    fileprivate var dragCurrent: CGPoint?
    fileprivate var isDragging = false

    init(completion: @escaping (Selection?) -> Void) {
        self.candidates = WindowDetector.visibleWindows()
        self.completion = completion
    }

    func show() {
        for screen in NSScreen.screens {
            let window = OverlayWindow(screen: screen, owner: self)
            overlayWindows.append(window)
            window.orderFrontRegardless()
        }
        NSApp.activate(ignoringOtherApps: true)
        // Make the window under the cursor key so it gets Esc presses.
        let mouse = NSEvent.mouseLocation
        let keyWindow = overlayWindows.first { $0.frame.contains(mouse) } ?? overlayWindows.first
        keyWindow?.makeKey()
        updateHover(at: mouse)
        NSCursor.crosshair.push()
    }

    // MARK: - Event handling (points are AppKit global coordinates)

    fileprivate func updateHover(at appKitPoint: NSPoint) {
        let p = Geometry.cgPoint(fromAppKit: appKitPoint)
        hoveredWindow = candidates.first { $0.frame.contains(p) }
        redrawAll()
    }

    fileprivate func mouseDown(at appKitPoint: NSPoint) {
        dragStart = Geometry.cgPoint(fromAppKit: appKitPoint)
        dragCurrent = dragStart
        isDragging = false
    }

    fileprivate func mouseDragged(to appKitPoint: NSPoint) {
        guard let start = dragStart else { return }
        let p = Geometry.cgPoint(fromAppKit: appKitPoint)
        dragCurrent = p
        if !isDragging, hypot(p.x - start.x, p.y - start.y) > 4 {
            isDragging = true
        }
        redrawAll()
    }

    fileprivate func mouseUp(at appKitPoint: NSPoint) {
        if isDragging, let rect = dragRect, rect.width >= 4, rect.height >= 4 {
            finish(.region(rect.integral))
            return
        }
        if let window = hoveredWindow {
            finish(.window(window))
        } else if let screen = NSScreen.screens.first(where: { $0.frame.contains(appKitPoint) }),
                  let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            finish(.display(CGDirectDisplayID(number.uint32Value)))
        } else {
            finish(nil)
        }
    }

    fileprivate func cancel() { finish(nil) }

    /// Current drag rectangle in CoreGraphics global coordinates.
    fileprivate var dragRect: CGRect? {
        guard isDragging, let a = dragStart, let b = dragCurrent else { return nil }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// The rectangle to highlight, in CoreGraphics global coordinates.
    fileprivate var highlightRect: CGRect? {
        dragRect ?? hoveredWindow?.frame
    }

    private func redrawAll() {
        overlayWindows.forEach { $0.contentView?.needsDisplay = true }
    }

    private func finish(_ selection: Selection?) {
        guard let completion else { return }
        self.completion = nil
        NSCursor.pop()
        overlayWindows.forEach { $0.orderOut(nil) }
        overlayWindows.removeAll()
        completion(selection)
    }
}

// MARK: - Window and view

private final class OverlayWindow: NSWindow {
    init(screen: NSScreen, owner: SelectionOverlay) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = OverlayView(owner: owner)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class OverlayView: NSView {
    private weak var owner: SelectionOverlay?

    init(owner: SelectionOverlay) {
        self.owner = owner
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    private func globalPoint(_ event: NSEvent) -> NSPoint {
        guard let window else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }

    override func mouseEntered(with event: NSEvent) { window?.makeKey() }
    override func mouseMoved(with event: NSEvent) { owner?.updateHover(at: globalPoint(event)) }
    override func mouseDown(with event: NSEvent) { owner?.mouseDown(at: globalPoint(event)) }
    override func mouseDragged(with event: NSEvent) { owner?.mouseDragged(to: globalPoint(event)) }
    override func mouseUp(with event: NSEvent) { owner?.mouseUp(at: globalPoint(event)) }
    override func rightMouseDown(with event: NSEvent) { owner?.cancel() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            owner?.cancel()
        } else {
            super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let window else { return }

        // Dim everything.
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()

        guard let owner, let cgRect = owner.highlightRect else { return }

        // Convert the highlight from CG global -> AppKit global -> this view.
        let appKitGlobal = Geometry.appKitRect(fromCG: cgRect)
        let local = appKitGlobal.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        guard local.intersects(bounds) else { return }

        // Punch a clear hole so the selected window shows at full brightness.
        NSColor.clear.setFill()
        local.fill(using: .copy)
        NSColor.systemBlue.withAlphaComponent(0.10).setFill()
        local.fill(using: .sourceOver)

        let border = NSBezierPath(rect: local.insetBy(dx: 1.5, dy: 1.5))
        border.lineWidth = 3
        NSColor.systemBlue.setStroke()
        border.stroke()

        drawLabel(for: cgRect, in: local, owner: owner)
    }

    private func drawLabel(for cgRect: CGRect, in local: NSRect, owner: SelectionOverlay) {
        var text = "\(Int(cgRect.width)) × \(Int(cgRect.height))"
        if !owner.isDragging, let w = owner.hoveredWindow {
            let name = w.title.isEmpty ? w.ownerName : "\(w.ownerName) — \(w.title)"
            if !name.isEmpty { text = "\(name)   \(text)" }
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var origin = NSPoint(x: local.minX + 6, y: local.maxY - size.height - 10)
        origin.x = max(4, min(origin.x, bounds.maxX - size.width - 14))
        origin.y = max(4, min(origin.y, bounds.maxY - size.height - 10))
        let bg = NSRect(x: origin.x - 6, y: origin.y - 3, width: size.width + 12, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(at: origin, withAttributes: attrs)
    }
}
