import AppKit

enum Tool: Int {
    case arrow, rect, text
}

struct Annotation: Equatable {
    enum Kind { case arrow, rect, text }

    var kind: Kind
    var start: CGPoint          // arrow tail / rect corner / text top-left (image coordinates)
    var end: CGPoint            // arrow head / opposite rect corner
    var color: NSColor
    var size: Int               // 0 = S, 1 = M, 2 = L
    var customFontSize: CGFloat? // set by dragging a text's resize handle; S/M/L resets it
    var text: String = ""

    static let lineWidths: [CGFloat] = [2, 4, 7]
    static let fontSizes: [CGFloat] = [16, 24, 36]

    var lineWidth: CGFloat { Self.lineWidths[size] }
    var fontSize: CGFloat { customFontSize ?? Self.fontSizes[size] }
    var rect: CGRect { CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                              width: abs(end.x - start.x), height: abs(end.y - start.y)) }

    static func textAttributes(fontSize: CGFloat, color: NSColor) -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2
        return [.font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: color,
                .shadow: shadow]
    }

    var textSize: CGSize {
        let s = (text as NSString).size(withAttributes: Self.textAttributes(fontSize: fontSize, color: color))
        return CGSize(width: max(s.width, 4), height: max(s.height, fontSize * 1.2))
    }

    /// Bounds used for hit testing and the selection outline.
    var bounds: CGRect {
        switch kind {
        case .arrow, .rect: return rect.insetBy(dx: -lineWidth, dy: -lineWidth)
        case .text: return CGRect(origin: start, size: textSize)
        }
    }

    func hitTest(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        switch kind {
        case .arrow:
            return distance(from: p, toSegment: start, end) <= max(tolerance, lineWidth)
        case .rect:
            // Hit on the outline (so you can draw new shapes inside an existing rectangle).
            let outer = rect.insetBy(dx: -tolerance - lineWidth / 2, dy: -tolerance - lineWidth / 2)
            let inner = rect.insetBy(dx: tolerance + lineWidth / 2, dy: tolerance + lineWidth / 2)
            return outer.contains(p) && !(inner.width > 0 && inner.height > 0 && inner.contains(p))
        case .text:
            return bounds.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(p)
        }
    }

    var handles: [CGPoint] {
        switch kind {
        case .arrow: return [start, end]
        case .rect:
            let r = rect
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                    CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        case .text:
            let b = bounds
            return [CGPoint(x: b.maxX, y: b.maxY)] // bottom-right: drag to scale the font
        }
    }

    /// For rects, the corner opposite to the given handle (stays fixed while resizing).
    func oppositeCorner(of index: Int) -> CGPoint {
        let h = handles
        return h[(index + 2) % 4]
    }

    mutating func offset(by d: CGVector) {
        start.x += d.dx; start.y += d.dy
        end.x += d.dx; end.y += d.dy
    }

    func draw() {
        color.setStroke()
        color.setFill()
        switch kind {
        case .rect:
            let path = NSBezierPath(rect: rect)
            path.lineWidth = lineWidth
            path.lineJoinStyle = .miter
            path.stroke()
        case .arrow:
            Self.drawArrow(from: start, to: end, width: lineWidth)
        case .text:
            (text as NSString).draw(at: start, withAttributes: Self.textAttributes(fontSize: fontSize, color: color))
        }
    }

    static func drawArrow(from a: CGPoint, to b: CGPoint, width: CGFloat) {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0.5 else { return }
        let ux = dx / len, uy = dy / len
        let headLen = min(max(width * 4.5, 14), len * 0.8)
        let headHalf = headLen * 0.5
        let base = CGPoint(x: b.x - ux * headLen, y: b.y - uy * headLen)
        let back = CGPoint(x: b.x - ux * headLen * 0.75, y: b.y - uy * headLen * 0.75)

        let shaft = NSBezierPath()
        shaft.move(to: a)
        shaft.line(to: back)
        shaft.lineWidth = width
        shaft.lineCapStyle = .round
        shaft.stroke()

        let head = NSBezierPath()
        head.move(to: b)
        head.line(to: CGPoint(x: base.x - uy * headHalf, y: base.y + ux * headHalf))
        head.line(to: back)
        head.line(to: CGPoint(x: base.x + uy * headHalf, y: base.y - ux * headHalf))
        head.close()
        head.lineJoinStyle = .round
        head.lineWidth = 1
        head.fill()
        head.stroke()
    }
}

private func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let len2 = dx * dx + dy * dy
    if len2 == 0 { return hypot(p.x - a.x, p.y - a.y) }
    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
}

// MARK: - Canvas view

final class CanvasView: NSView, NSTextViewDelegate {
    let image: NSImage
    let baseRep: NSBitmapImageRep
    var imageSize: CGSize { image.size }

    var scale: CGFloat = 1 {
        didSet { if scale != oldValue { endTextEditing(); needsDisplay = true } }
    }

    var tool: Tool = .rect { didSet { endTextEditing(); updateCursor() } }
    var color: NSColor = .systemRed
    var size: Int = 1

    /// Called when the selection changes so the toolbar can reflect the selected item's style.
    var onSelectionChange: ((Annotation?) -> Void)?

    private(set) var annotations: [Annotation] = []
    private var selected: Int? { didSet { needsDisplay = true; onSelectionChange?(selected.map { annotations[$0] }) } }
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []

    private enum Drag {
        case none
        case create
        case move(last: CGPoint)
        case arrowEnd(Int)
        case resize(fixed: CGPoint)
        case fontResize(startSize: CGFloat, startDistance: CGFloat)
    }
    private var drag: Drag = .none
    private var lastDragPoint: CGPoint = .zero
    private var dragSnapshot: [Annotation] = []

    private var textView: NSTextView?
    private var editingIndex: Int?

    /// What's under the mouse when not dragging, for hover outline + cursor.
    private enum Hover: Equatable {
        case none
        case body(Int)
        case handle(Int)
    }
    private var hover: Hover = .none

    init(image: NSImage, rep: NSBitmapImageRep) {
        self.image = image
        self.baseRep = rep
        super.init(frame: NSRect(origin: .zero, size: image.size))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate,
                                                              .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor() }

    override func mouseMoved(with event: NSEvent) {
        let new = hoverTarget(at: imagePoint(event))
        if new != hover {
            hover = new
            needsDisplay = true
        }
        updateCursor()
    }

    override func mouseExited(with event: NSEvent) {
        if hover != .none { hover = .none; needsDisplay = true }
        NSCursor.arrow.set()
    }

    private func updateCursor() {
        if case .move = drag { NSCursor.closedHand.set(); return }
        switch drag {
        case .resize(let fixed):
            ResizeCursor.forDirection(dx: lastDragPoint.x - fixed.x, dy: lastDragPoint.y - fixed.y).set(); return
        case .fontResize:
            ResizeCursor.nwse.set(); return
        case .arrowEnd:
            if let i = selected, i < annotations.count {
                let a = annotations[i]
                ResizeCursor.forDirection(dx: a.end.x - a.start.x, dy: a.end.y - a.start.y).set(); return
            }
        default: break
        }
        switch hover {
        case .handle(let h):
            guard let i = selected, i < annotations.count else { NSCursor.arrow.set(); return }
            let a = annotations[i]
            switch a.kind {
            case .text:
                ResizeCursor.nwse.set()
            case .rect:
                // handles: 0 top-left, 1 top-right, 2 bottom-right, 3 bottom-left (flipped coords)
                (h % 2 == 0 ? ResizeCursor.nwse : ResizeCursor.nesw).set()
            default:
                ResizeCursor.forDirection(dx: a.end.x - a.start.x, dy: a.end.y - a.start.y).set()
            }
        case .body: NSCursor.openHand.set()
        case .none: (tool == .text ? NSCursor.iBeam : NSCursor.crosshair).set()
        }
    }

    private func handleIndex(at p: CGPoint) -> Int? {
        guard let i = selected, i < annotations.count, i != editingIndex else { return nil }
        let tol = 9 / scale
        return annotations[i].handles.firstIndex { hypot($0.x - p.x, $0.y - p.y) <= tol }
    }

    private func hoverTarget(at p: CGPoint) -> Hover {
        if textView != nil { return .none }
        if let h = handleIndex(at: p) { return .handle(h) }
        if let i = hitIndex(at: p) { return .body(i) }
        return .none
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .high
        let t = NSAffineTransform()
        t.scale(by: scale)
        t.concat()
        drawContent()
        drawHover()
        drawSelection()
    }

    private func drawHover() {
        guard case .body(let i) = hover, i != selected, i != editingIndex, i < annotations.count else { return }
        let px = 1 / scale
        let outline = NSBezierPath(rect: annotations[i].bounds.insetBy(dx: -4 * px, dy: -4 * px))
        outline.lineWidth = px
        NSColor.controlAccentColor.withAlphaComponent(0.55).setStroke()
        outline.stroke()
    }

    private func drawContent() {
        image.draw(in: CGRect(origin: .zero, size: imageSize), from: .zero, operation: .copy,
                   fraction: 1, respectFlipped: true, hints: nil)
        for (i, a) in annotations.enumerated() where i != editingIndex {
            a.draw()
        }
    }

    private func drawSelection() {
        guard let i = selected, i != editingIndex, i < annotations.count else { return }
        let a = annotations[i]
        let px = 1 / scale
        let outline = NSBezierPath(rect: a.bounds.insetBy(dx: -4 * px, dy: -4 * px))
        outline.lineWidth = px
        outline.setLineDash([4 * px, 3 * px], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        outline.stroke()

        for h in a.handles {
            let r = CGRect(x: h.x - 4.5 * px, y: h.y - 4.5 * px, width: 9 * px, height: 9 * px)
            let p = NSBezierPath(ovalIn: r)
            NSColor.white.setFill()
            p.fill()
            p.lineWidth = 1.5 * px
            NSColor.controlAccentColor.setStroke()
            p.stroke()
        }
    }

    /// Full-resolution image with annotations burned in.
    func renderFlattened() -> NSBitmapImageRep? {
        endTextEditing()
        let pw = baseRep.pixelsWide, ph = baseRep.pixelsHigh
        let colorSpace = baseRep.cgImage?.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let cg = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        cg.translateBy(x: 0, y: CGFloat(ph))
        cg.scaleBy(x: CGFloat(pw) / imageSize.width, y: -CGFloat(ph) / imageSize.height)

        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(cgContext: cg, flipped: true)
        ctx.imageInterpolation = .high
        NSGraphicsContext.current = ctx
        drawContent()
        NSGraphicsContext.restoreGraphicsState()

        guard let out = cg.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: out)
        rep.size = imageSize
        return rep
    }

    // MARK: Mouse

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x / scale, y: p.y / scale)
    }

    private func hitIndex(at p: CGPoint) -> Int? {
        let tol = 10 / scale
        // A selected shape can be grabbed anywhere inside its bounds (incl. a rectangle's interior).
        if let i = selected, i < annotations.count, i != editingIndex,
           annotations[i].bounds.insetBy(dx: -tol / 2, dy: -tol / 2).contains(p) {
            return i
        }
        return annotations.indices.reversed().first { annotations[$0].hitTest(p, tolerance: tol) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if textView != nil { endTextEditing(); return }

        let p = imagePoint(event)
        dragSnapshot = annotations

        lastDragPoint = p
        if let i = selected, let h = handleIndex(at: p) {
            let a = annotations[i]
            switch a.kind {
            case .rect: drag = .resize(fixed: a.oppositeCorner(of: h))
            case .arrow: drag = .arrowEnd(h)
            case .text:
                drag = .fontResize(startSize: a.fontSize,
                                   startDistance: max(hypot(p.x - a.start.x, p.y - a.start.y), 1))
            }
            return
        }

        if let i = hitIndex(at: p) {
            if event.clickCount >= 2, annotations[i].kind == .text {
                beginTextEditing(index: i)
                return
            }
            selected = i
            drag = .move(last: p)
            NSCursor.closedHand.set()
            return
        }

        selected = nil
        switch tool {
        case .arrow, .rect:
            annotations.append(Annotation(kind: tool == .arrow ? .arrow : .rect, start: p, end: p, color: color, size: size))
            selected = annotations.count - 1
            drag = .create
        case .text:
            drag = .none
            let a = Annotation(kind: .text, start: CGPoint(x: p.x, y: p.y - Annotation.fontSizes[size] * 0.6),
                               end: p, color: color, size: size)
            annotations.append(a)
            beginTextEditing(index: annotations.count - 1, isNew: true)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let i = selected, i < annotations.count else { return }
        var p = imagePoint(event)
        lastDragPoint = p
        defer { updateCursor() }
        switch drag {
        case .none:
            return
        case .create:
            if event.modifierFlags.contains(.shift) { p = constrained(p, from: annotations[i].start, kind: annotations[i].kind) }
            annotations[i].end = p
        case .move(let last):
            annotations[i].offset(by: CGVector(dx: p.x - last.x, dy: p.y - last.y))
            drag = .move(last: p)
        case .arrowEnd(let h):
            if event.modifierFlags.contains(.shift) {
                p = constrained(p, from: h == 0 ? annotations[i].end : annotations[i].start, kind: .arrow)
            }
            if h == 0 { annotations[i].start = p } else { annotations[i].end = p }
        case .resize(let fixed):
            if event.modifierFlags.contains(.shift) { p = constrained(p, from: fixed, kind: .rect) }
            annotations[i].start = fixed
            annotations[i].end = p
        case .fontResize(let startSize, let startDistance):
            // Top-left stays put; font scales with the distance from it to the cursor.
            let a = annotations[i]
            let ratio = hypot(p.x - a.start.x, p.y - a.start.y) / startDistance
            annotations[i].customFontSize = min(max((startSize * ratio).rounded(), 8), 400)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if case .create = drag, let i = selected, i < annotations.count {
            let a = annotations[i]
            if hypot(a.end.x - a.start.x, a.end.y - a.start.y) < 4 / scale {
                annotations.remove(at: i)
                selected = nil
            }
        }
        drag = .none
        commitUndo(from: dragSnapshot)
        hover = hoverTarget(at: imagePoint(event))
        updateCursor()
        needsDisplay = true
    }

    private func constrained(_ p: CGPoint, from s: CGPoint, kind: Annotation.Kind) -> CGPoint {
        let dx = p.x - s.x, dy = p.y - s.y
        if kind == .rect {
            let m = max(abs(dx), abs(dy))
            return CGPoint(x: s.x + (dx < 0 ? -m : m), y: s.y + (dy < 0 ? -m : m))
        }
        // Snap arrows to 45° increments.
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        let len = hypot(dx, dy)
        return CGPoint(x: s.x + cos(angle) * len, y: s.y + sin(angle) * len)
    }

    // MARK: Text editing

    var isEditingText: Bool { textView != nil }

    private func beginTextEditing(index: Int, isNew: Bool = false) {
        endTextEditing()
        if !isNew { dragSnapshot = annotations }
        editingIndex = index
        selected = index
        let a = annotations[index]

        let tv = NSTextView(frame: NSRect(x: a.start.x * scale, y: a.start.y * scale,
                                          width: 40, height: a.fontSize * 1.25 * scale))
        tv.delegate = self
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = NSFont.systemFont(ofSize: a.fontSize * scale, weight: .bold)
        tv.textColor = a.color
        tv.insertionPointColor = a.color
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.minSize = NSSize(width: 20, height: a.fontSize * 1.25 * scale)
        tv.string = a.text
        tv.wantsLayer = true
        tv.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor
        tv.layer?.borderWidth = 1
        tv.layer?.cornerRadius = 2
        addSubview(tv)
        tv.sizeToFit()
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        textView = tv
        needsDisplay = true
    }

    func endTextEditing() {
        guard let tv = textView, let i = editingIndex else { return }
        textView = nil
        editingIndex = nil
        let text = tv.string
        tv.removeFromSuperview()
        if i < annotations.count {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                annotations.remove(at: i)
                selected = nil
            } else {
                annotations[i].text = text
                selected = i
            }
        }
        commitUndo(from: dragSnapshot)
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                endTextEditing()
            }
            return true
        }
        if selector == #selector(cancelOperation(_:)) {
            endTextEditing()
            return true
        }
        return false
    }

    // MARK: Edits from toolbar / keyboard

    func applyStyle(color: NSColor? = nil, size: Int? = nil) {
        if let c = color { self.color = c }
        if let s = size { self.size = s }
        guard let i = selected, i < annotations.count else { return }
        let before = annotations
        if let c = color { annotations[i].color = c }
        if let s = size { annotations[i].size = s; annotations[i].customFontSize = nil }
        if let tv = textView, editingIndex == i {
            let a = annotations[i]
            tv.textColor = a.color
            tv.insertionPointColor = a.color
            tv.font = NSFont.systemFont(ofSize: a.fontSize * scale, weight: .bold)
            tv.sizeToFit()
        } else {
            commitUndo(from: before)
        }
        needsDisplay = true
    }

    /// Arrow-key nudge of the selected item. Returns false if nothing is selected.
    func nudgeSelected(dx: CGFloat, dy: CGFloat) -> Bool {
        guard let i = selected, i < annotations.count else { return false }
        let before = annotations
        annotations[i].offset(by: CGVector(dx: dx, dy: dy))
        commitUndo(from: before)
        needsDisplay = true
        return true
    }

    func deleteSelected() {
        guard let i = selected, i < annotations.count else { return }
        let before = annotations
        annotations.remove(at: i)
        selected = nil
        commitUndo(from: before)
    }

    func deselect() -> Bool {
        guard selected != nil else { return false }
        selected = nil
        return true
    }

    private func commitUndo(from before: [Annotation]) {
        guard before != annotations else { return }
        undoStack.append(before)
        redoStack.removeAll()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { NSSound.beep(); return }
        redoStack.append(annotations)
        annotations = prev
        selected = nil
    }

    func redo() {
        guard let next = redoStack.popLast() else { NSSound.beep(); return }
        undoStack.append(annotations)
        annotations = next
        selected = nil
    }
}

// MARK: - Resize cursors

/// The system's window-resize cursors (diagonal ones aren't public API before macOS 15),
/// with a drawn fallback if AppKit ever stops providing them.
enum ResizeCursor {
    static let nwse = system("_windowResizeNorthWestSouthEastCursor") ?? drawn(angle: -.pi / 4)
    static let nesw = system("_windowResizeNorthEastSouthWestCursor") ?? drawn(angle: .pi / 4)
    static let ew = system("_windowResizeEastWestCursor") ?? NSCursor.resizeLeftRight
    static let ns = system("_windowResizeNorthSouthCursor") ?? NSCursor.resizeUpDown

    /// Cursor best matching a drag direction (dy grows downward, as in the flipped canvas).
    static func forDirection(dx: CGFloat, dy: CGFloat) -> NSCursor {
        guard dx != 0 || dy != 0 else { return nwse }
        var deg = atan2(-dy, dx) * 180 / .pi      // screen-up positive
        if deg < 0 { deg += 180 }                  // a double arrow is symmetric
        switch deg {
        case ..<22.5, 157.5...: return ew
        case 22.5..<67.5: return nesw
        case 67.5..<112.5: return ns
        default: return nwse
        }
    }

    private static func system(_ name: String) -> NSCursor? {
        let sel = NSSelectorFromString(name)
        guard NSCursor.responds(to: sel) else { return nil }
        return NSCursor.perform(sel)?.takeUnretainedValue() as? NSCursor
    }

    private static func drawn(angle: CGFloat) -> NSCursor {
        let size: CGFloat = 20
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.translateBy(x: size / 2, y: size / 2)
            ctx.rotate(by: angle)
            let path = NSBezierPath()
            let L: CGFloat = 8, head: CGFloat = 4
            path.move(to: NSPoint(x: -L, y: 0)); path.line(to: NSPoint(x: L, y: 0))
            path.move(to: NSPoint(x: -L + head, y: head)); path.line(to: NSPoint(x: -L, y: 0)); path.line(to: NSPoint(x: -L + head, y: -head))
            path.move(to: NSPoint(x: L - head, y: head)); path.line(to: NSPoint(x: L, y: 0)); path.line(to: NSPoint(x: L - head, y: -head))
            path.lineCapStyle = .round; path.lineJoinStyle = .round
            path.lineWidth = 4; NSColor.white.setStroke(); path.stroke()
            path.lineWidth = 1.6; NSColor.black.setStroke(); path.stroke()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: size / 2, y: size / 2))
    }
}
