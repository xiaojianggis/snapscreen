import AppKit
import CoreImage

/// The tools in the editor's toolbar.
enum EditorTool: Int, CaseIterable {
    case select, rectangle, ellipse, arrow, pen, text, blur

    var title: String {
        switch self {
        case .select: return "Select and move"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Circle / ellipse"
        case .arrow: return "Arrow"
        case .pen: return "Pen (freehand line)"
        case .text: return "Text"
        case .blur: return "Blur an area"
        }
    }

    var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "scribble"
        case .text: return "textformat"
        case .blur: return "eye.slash"
        }
    }

    /// Single-key shortcut in the editor.
    var shortcut: String {
        switch self {
        case .select: return "v"
        case .rectangle: return "r"
        case .ellipse: return "o"
        case .arrow: return "a"
        case .pen: return "p"
        case .text: return "t"
        case .blur: return "b"
        }
    }

    /// The kind of annotation this tool draws by dragging (nil for select and text).
    var dragKind: Annotation.Kind? {
        switch self {
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .arrow: return .arrow
        case .pen: return .pen
        case .blur: return .blur
        case .select, .text: return nil
        }
    }
}

/// One mark on the screenshot. All geometry is in image pixel coordinates,
/// origin at the bottom-left (CoreGraphics convention).
struct Annotation {
    enum Kind { case rectangle, ellipse, arrow, pen, text, blur }

    var id = UUID()
    var kind: Kind
    var color: NSColor
    var lineWidth: CGFloat
    /// rectangle / ellipse / blur: two opposite corners. arrow: start, end.
    /// pen: every point of the stroke. text: the bottom-left of the text.
    var points: [CGPoint]
    var text: String = ""
    var fontSize: CGFloat = 0

    /// Rectangle spanned by the first and last point.
    var rect: CGRect {
        guard let a = points.first, let b = points.last else { return .null }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    var bounds: CGRect {
        switch kind {
        case .rectangle, .ellipse, .blur:
            return rect
        case .text:
            guard let origin = points.first else { return .null }
            let size = (text as NSString).size(withAttributes: AnnotationRenderer.textAttributes(color: color, fontSize: fontSize))
            return CGRect(origin: origin, size: size)
        case .arrow, .pen:
            guard let first = points.first else { return .null }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
    }

    /// Too small to keep (e.g. a click without a drag).
    var isTooSmall: Bool {
        switch kind {
        case .rectangle, .ellipse, .blur: return rect.width < 3 || rect.height < 3
        case .arrow: return bounds.width < 4 && bounds.height < 4
        case .pen: return points.count < 2
        case .text: return text.isEmpty
        }
    }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> Annotation {
        var copy = self
        copy.points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        return copy
    }

    func hitTest(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        switch kind {
        case .rectangle, .ellipse, .blur, .text:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .arrow, .pen:
            let reach = tolerance + lineWidth / 2
            if points.count == 1 { return hypot(points[0].x - p.x, points[0].y - p.y) <= reach }
            for i in 1..<points.count where Self.distance(from: p, toSegment: points[i - 1], points[i]) <= reach {
                return true
            }
            return false
        }
    }

    private static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// Draws the screenshot and its annotations. Used both on screen (scaled) and for the final image.
enum AnnotationRenderer {
    static func textAttributes(color: NSColor, fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color,
        ]
    }

    /// Draws in image pixel coordinates into `ctx`, which must also be the current NSGraphicsContext
    /// (text drawing goes through AppKit).
    static func draw(base: CGImage, blurred: CGImage?, annotations: [Annotation], in ctx: CGContext) {
        let full = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        ctx.draw(base, in: full)

        // Blurred areas sit directly on the screenshot, under every other mark.
        for a in annotations where a.kind == .blur {
            let area = a.rect.intersection(full)
            guard !area.isNull, !area.isEmpty else { continue }
            ctx.saveGState()
            ctx.clip(to: area)
            if let blurred {
                ctx.draw(blurred, in: full)
            } else {
                ctx.setFillColor(NSColor.gray.withAlphaComponent(0.85).cgColor)
                ctx.fill(area)
            }
            ctx.restoreGState()
        }

        for a in annotations where a.kind != .blur {
            draw(a, in: ctx)
        }
    }

    static func draw(_ a: Annotation, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(a.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch a.kind {
        case .rectangle:
            ctx.stroke(a.rect)
        case .ellipse:
            ctx.strokeEllipse(in: a.rect)
        case .pen:
            guard let first = a.points.first else { return }
            ctx.beginPath()
            ctx.move(to: first)
            if a.points.count == 1 {
                ctx.addLine(to: first)
            } else {
                // Smooth the stroke by curving through the midpoints of the samples.
                for i in 1..<a.points.count {
                    let prev = a.points[i - 1], cur = a.points[i]
                    let mid = CGPoint(x: (prev.x + cur.x) / 2, y: (prev.y + cur.y) / 2)
                    ctx.addQuadCurve(to: mid, control: prev)
                }
                ctx.addLine(to: a.points[a.points.count - 1])
            }
            ctx.strokePath()
        case .arrow:
            guard let start = a.points.first, let end = a.points.last else { return }
            drawArrow(from: start, to: end, width: a.lineWidth, in: ctx)
        case .text:
            guard let origin = a.points.first else { return }
            (a.text as NSString).draw(at: origin, withAttributes: textAttributes(color: a.color, fontSize: a.fontSize))
        case .blur:
            break
        }
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, width: CGFloat, in ctx: CGContext) {
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 0.5 else { return }
        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = min(max(width * 4, 12), length)
        let spread: CGFloat = .pi / 7

        // Shaft stops inside the head so the tip stays sharp.
        let shaftEnd = CGPoint(x: end.x - cos(angle) * headLength * 0.7,
                               y: end.y - sin(angle) * headLength * 0.7)
        ctx.beginPath()
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        ctx.beginPath()
        ctx.move(to: end)
        ctx.addLine(to: CGPoint(x: end.x - cos(angle - spread) * headLength,
                                y: end.y - sin(angle - spread) * headLength))
        ctx.addLine(to: CGPoint(x: end.x - cos(angle + spread) * headLength,
                                y: end.y - sin(angle + spread) * headLength))
        ctx.closePath()
        ctx.fillPath()
    }

    /// A heavily blurred copy of the whole screenshot, used to fill blur areas.
    static func makeBlurred(_ image: CGImage, pixelsPerPoint: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(9 * pixelsPerPoint))
            .cropped(to: input.extent)
        return CIContext(options: nil).createCGImage(output, from: input.extent)
    }

    /// Flattens the annotations into a new image the same size as `base`.
    static func render(base: CGImage, blurred: CGImage?, annotations: [Annotation]) -> CGImage? {
        guard !annotations.isEmpty else { return base }
        let colorSpace = (base.colorSpace?.model == .rgb ? base.colorSpace : nil)
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: base.width, height: base.height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(base: base, blurred: blurred, annotations: annotations, in: ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
