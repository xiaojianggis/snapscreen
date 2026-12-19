import AppKit

/// Shows the screenshot scaled to fit and lets the user draw on it.
/// Annotations are kept in image pixel coordinates; this view converts mouse points.
final class EditorCanvasView: NSView, NSTextFieldDelegate {
    let image: CGImage
    let pixelsPerPoint: CGFloat
    private var blurred: CGImage?

    private(set) var annotations: [Annotation] = [] { didSet { needsDisplay = true } }
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []

    var tool: EditorTool = .rectangle {
        didSet {
            guard tool != oldValue else { return }
            endTextEditing(commit: true)
            if tool != .select { selectedID = nil }
            window?.invalidateCursorRects(for: self)
            onToolChanged?(tool)
        }
    }

    /// Current color. Also recolors the selected mark, if any.
    var color: NSColor = .systemRed {
        didSet {
            textField?.textColor = color
            updateSelected { $0.color = self.color }
        }
    }

    /// Line width in points (S / M / L). Also applies to the selected mark.
    var strokeWidth: CGFloat = 4 {
        didSet {
            updateSelected { a in
                if a.kind == .text { a.fontSize = self.fontSize } else { a.lineWidth = self.strokeWidth * self.pixelsPerPoint }
            }
        }
    }

    /// Text size in image pixels, tied to the width setting.
    private var fontSize: CGFloat {
        let points: CGFloat = strokeWidth <= 2 ? 16 : (strokeWidth <= 4 ? 24 : 36)
        return points * pixelsPerPoint
    }

    var onToolChanged: ((EditorTool) -> Void)?
    var onDone: (() -> Void)?
    var onCopy: (() -> Void)?

    private var selectedID: UUID? { didSet { needsDisplay = true } }
    private var drafting: Annotation?
    private var dragStart: CGPoint?
    private var moveSnapshot: [Annotation]?
    private var didMove = false

    private var textField: NSTextField?
    private var editingTextID: UUID?
    private var textOrigin: CGPoint = .zero
    private var textFontSize: CGFloat = 0

    init(image: CGImage, pixelsPerPoint: CGFloat) {
        self.image = image
        self.pixelsPerPoint = pixelsPerPoint
        super.init(frame: .zero)

        // Blur once in the background; blur areas show gray until it is ready.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let blurred = AnnotationRenderer.makeBlurred(image, pixelsPerPoint: pixelsPerPoint)
            DispatchQueue.main.async {
                self?.blurred = blurred
                self?.needsDisplay = true
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Geometry

    /// View points per image pixel. Never enlarges past the screenshot's real size.
    private var scale: CGFloat {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let available = bounds.insetBy(dx: 12, dy: 12)
        return max(0.01, min(available.width / w, available.height / h, 1 / pixelsPerPoint))
    }

    private var imageRect: NSRect {
        let s = scale
        let size = NSSize(width: CGFloat(image.width) * s, height: CGFloat(image.height) * s)
        return NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func toImage(_ p: NSPoint) -> CGPoint {
        let r = imageRect, s = scale
        return CGPoint(x: (p.x - r.minX) / s, y: (p.y - r.minY) / s)
    }

    private func toView(_ p: CGPoint) -> NSPoint {
        let r = imageRect, s = scale
        return NSPoint(x: r.minX + p.x * s, y: r.minY + p.y * s)
    }

    private func clampToImage(_ p: CGPoint) -> CGPoint {
        CGPoint(x: max(0, min(CGFloat(image.width), p.x)), y: max(0, min(CGFloat(image.height), p.y)))
    }

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        toImage(convert(event.locationInWindow, from: nil))
    }

    override func setFrameSize(_ newSize: NSSize) {
        endTextEditing(commit: true) // the text box would no longer line up
        super.setFrameSize(newSize)
    }

    override func resetCursorRects() {
        let cursor: NSCursor
        switch tool {
        case .select: cursor = .arrow
        case .text: cursor = .iBeam
        default: cursor = .crosshair
        }
        addCursorRect(imageRect, cursor: cursor)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.16, alpha: 1).setFill()
        bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let r = imageRect, s = scale
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(r)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: s, y: s)
        ctx.interpolationQuality = .high

        var visible = annotations
        if let editingTextID { visible.removeAll { $0.id == editingTextID } }
        if let drafting { visible.append(drafting) }
        AnnotationRenderer.draw(base: image, blurred: blurred, annotations: visible, in: ctx)

        if let selected = annotations.first(where: { $0.id == selectedID }) {
            let box = selected.bounds.insetBy(dx: -(selected.lineWidth / 2 + 4 / s), dy: -(selected.lineWidth / 2 + 4 / s))
            ctx.setLineWidth(1.5 / s)
            ctx.setLineDash(phase: 0, lengths: [5 / s, 4 / s])
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.stroke(box)
            ctx.setLineDash(phase: 4.5 / s, lengths: [5 / s, 4 / s])
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.stroke(box)
        }
        ctx.restoreGState()
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        let wasEditingText = textField != nil
        endTextEditing(commit: true)
        window?.makeFirstResponder(self)
        let p = imagePoint(event)
        let tolerance = 6 / scale

        switch tool {
        case .select:
            if let hit = topmostAnnotation(at: p, tolerance: tolerance) {
                if event.clickCount == 2, hit.kind == .text {
                    beginTextEditing(existing: hit)
                    return
                }
                selectedID = hit.id
                dragStart = p
                moveSnapshot = annotations
                didMove = false
            } else {
                selectedID = nil
            }

        case .text:
            guard !wasEditingText else { return } // that click just finished the text
            if let hit = topmostAnnotation(at: p, tolerance: tolerance), hit.kind == .text {
                beginTextEditing(existing: hit)
            } else {
                beginTextEditing(at: clampToImage(p))
            }

        default:
            guard let kind = tool.dragKind else { return }
            let start = clampToImage(p)
            dragStart = start
            drafting = Annotation(kind: kind, color: color,
                                  lineWidth: strokeWidth * pixelsPerPoint,
                                  points: kind == .pen ? [start] : [start, start])
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = clampToImage(imagePoint(event))

        if tool == .select, let id = selectedID, let start = dragStart, let snapshot = moveSnapshot {
            let dx = p.x - start.x, dy = p.y - start.y
            didMove = didMove || abs(dx) > 0 || abs(dy) > 0
            annotations = snapshot.map { $0.id == id ? $0.offsetBy(dx: dx, dy: dy) : $0 }
            return
        }

        guard var d = drafting, let start = dragStart else { return }
        if d.kind == .pen {
            d.points.append(p)
        } else if event.modifierFlags.contains(.shift) {
            d.points[1] = constrained(from: start, to: p, kind: d.kind)
        } else {
            d.points[1] = p
        }
        drafting = d
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if tool == .select, let snapshot = moveSnapshot {
            if didMove { recordUndo(snapshot) }
            moveSnapshot = nil
            dragStart = nil
            return
        }
        if let d = drafting {
            drafting = nil
            dragStart = nil
            if !d.isTooSmall {
                change { $0.append(d) }
            } else {
                needsDisplay = true
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        // Right-click a mark to select it, then Delete removes it.
        let p = imagePoint(event)
        if let hit = topmostAnnotation(at: p, tolerance: 6 / scale) {
            tool = .select
            selectedID = hit.id
        }
    }

    /// Shift: square / circle for shapes, 45° steps for arrows.
    private func constrained(from a: CGPoint, to b: CGPoint, kind: Annotation.Kind) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        switch kind {
        case .rectangle, .ellipse, .blur:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: a.x + (dx < 0 ? -side : side), y: a.y + (dy < 0 ? -side : side))
        case .arrow:
            let step = CGFloat.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            let length = hypot(dx, dy)
            return CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length)
        default:
            return b
        }
    }

    private func topmostAnnotation(at p: CGPoint, tolerance: CGFloat) -> Annotation? {
        // Non-blur marks are drawn above blur areas, so check them first.
        annotations.reversed().first { $0.kind != .blur && $0.hitTest(p, tolerance: tolerance) }
            ?? annotations.reversed().first { $0.kind == .blur && $0.hitTest(p, tolerance: tolerance) }
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control])
        switch event.keyCode {
        case 51, 117: // Delete, Forward Delete
            deleteSelected()
        case 53: // Esc
            if selectedID != nil { selectedID = nil } else { window?.performClose(nil) }
        case 36, 76: // Return, Enter
            onDone?()
        default:
            if flags.isEmpty, let key = event.charactersIgnoringModifiers?.lowercased(),
               let newTool = EditorTool.allCases.first(where: { $0.shortcut == key }) {
                tool = newTool
            } else {
                super.keyDown(with: event)
            }
        }
    }

    private func deleteSelected() {
        guard let id = selectedID else { NSSound.beep(); return }
        selectedID = nil
        change { $0.removeAll { $0.id == id } }
    }

    // MARK: - Undo

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasEdits: Bool { !annotations.isEmpty }

    private func change(_ body: (inout [Annotation]) -> Void) {
        let before = annotations
        body(&annotations)
        recordUndo(before)
    }

    private func recordUndo(_ previous: [Annotation]) {
        undoStack.append(previous)
        redoStack.removeAll()
    }

    private func updateSelected(_ body: @escaping (inout Annotation) -> Void) {
        guard let id = selectedID, annotations.contains(where: { $0.id == id }) else { return }
        change { list in
            if let i = list.firstIndex(where: { $0.id == id }) { body(&list[i]) }
        }
    }

    @objc func undo(_ sender: Any?) {
        if textField != nil { endTextEditing(commit: false); return }
        guard let previous = undoStack.popLast() else { NSSound.beep(); return }
        redoStack.append(annotations)
        annotations = previous
        selectedID = nil
    }

    @objc func redo(_ sender: Any?) {
        guard let next = redoStack.popLast() else { NSSound.beep(); return }
        undoStack.append(annotations)
        annotations = next
        selectedID = nil
    }

    @objc func copy(_ sender: Any?) { onCopy?() }

    // MARK: - Text

    private func beginTextEditing(at point: CGPoint) {
        textFontSize = fontSize
        // Center the first line of text vertically on the click.
        let lineHeight = NSFont.systemFont(ofSize: textFontSize, weight: .semibold).boundingRectForFont.height
        textOrigin = CGPoint(x: point.x, y: point.y - lineHeight / 2)
        editingTextID = nil
        showTextField(text: "", color: color)
    }

    private func beginTextEditing(existing a: Annotation) {
        guard let origin = a.points.first else { return }
        tool = .text
        selectedID = nil
        textFontSize = a.fontSize
        textOrigin = origin
        editingTextID = a.id
        color = a.color
        showTextField(text: a.text, color: a.color)
        needsDisplay = true
    }

    private func showTextField(text: String, color: NSColor) {
        let field = NSTextField(string: text)
        field.font = NSFont.systemFont(ofSize: textFontSize * scale, weight: .semibold)
        field.textColor = color
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .exterior
        field.placeholderString = "Type, then press Return"
        field.delegate = self
        field.cell?.isScrollable = true
        addSubview(field)
        textField = field
        layoutTextField()
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
    }

    private func layoutTextField() {
        guard let field = textField else { return }
        field.sizeToFit()
        let origin = toView(textOrigin)
        // Borderless text fields inset their text by about 2 points.
        field.frame = NSRect(x: origin.x - 2, y: origin.y,
                             width: max(field.frame.width + 12, 60), height: field.frame.height)
    }

    func controlTextDidChange(_ obj: Notification) { layoutTextField() }

    func controlTextDidEndEditing(_ obj: Notification) { endTextEditing(commit: true) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            endTextEditing(commit: false)
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            endTextEditing(commit: true)
            return true
        }
        return false
    }

    /// Finishes the text box, if one is open. Safe to call at any time.
    func endTextEditing(commit: Bool) {
        guard let field = textField else { return }
        textField = nil
        field.delegate = nil
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let editingID = editingTextID
        editingTextID = nil
        window?.makeFirstResponder(self)
        field.removeFromSuperview()
        needsDisplay = true
        guard commit else { return }

        if let editingID, let existing = annotations.first(where: { $0.id == editingID }) {
            if text.isEmpty {
                change { $0.removeAll { $0.id == editingID } }
            } else if text != existing.text || !existing.color.isEqual(color) {
                change { list in
                    if let i = list.firstIndex(where: { $0.id == editingID }) {
                        list[i].text = text
                        list[i].color = self.color
                    }
                }
            }
        } else if !text.isEmpty {
            let a = Annotation(kind: .text, color: color, lineWidth: 0, points: [textOrigin],
                               text: text, fontSize: textFontSize)
            change { $0.append(a) }
        }
    }

    // MARK: - Output

    /// The screenshot with every mark flattened into it.
    func renderedImage() -> CGImage {
        endTextEditing(commit: true)
        let blurredForExport = blurred
            ?? (annotations.contains { $0.kind == .blur }
                ? AnnotationRenderer.makeBlurred(image, pixelsPerPoint: pixelsPerPoint) : nil)
        return AnnotationRenderer.render(base: image, blurred: blurredForExport, annotations: annotations) ?? image
    }
}
