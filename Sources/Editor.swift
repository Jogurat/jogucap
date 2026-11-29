import AppKit
import UniformTypeIdentifiers

/// Round color button used in the toolbar.
final class SwatchButton: NSButton {
    let swatchColor: NSColor
    var isChosen = false { didSet { needsDisplay = true } }

    init(color: NSColor) {
        swatchColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 22).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 3, dy: 3)
        let circle = NSBezierPath(ovalIn: r)
        swatchColor.setFill()
        circle.fill()
        NSColor.black.withAlphaComponent(0.25).setStroke()
        circle.lineWidth = 1
        circle.stroke()
        if isChosen {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        }
    }
}

/// Lays the canvas out centred, scaled down to fit (never up).
final class CanvasContainer: NSView {
    let canvas: CanvasView
    private let padding: CGFloat = 12

    init(canvas: CanvasView) {
        self.canvas = canvas
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.13, alpha: 1).cgColor
        addSubview(canvas)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let avail = bounds.insetBy(dx: padding, dy: padding)
        let img = canvas.imageSize
        guard img.width > 0, img.height > 0, avail.width > 0, avail.height > 0 else { return }
        let s = min(1, avail.width / img.width, avail.height / img.height)
        let w = (img.width * s).rounded(), h = (img.height * s).rounded()
        canvas.scale = s
        canvas.frame = NSRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h).integral
    }
}

/// A panel that takes keyboard focus immediately without needing the app to be activated first
/// (macOS 14+ won't let a background app steal focus, but a non-activating panel can become key).
final class EditorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    static let palette: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .black, .white,
    ]

    var onClose: ((EditorWindowController) -> Void)?

    private let canvas: CanvasView
    private var keyMonitor: Any?
    private let toolControl = NSSegmentedControl()
    private let sizeControl = NSSegmentedControl()
    private let colorWell = NSColorWell()
    private var swatches: [SwatchButton] = []

    init(image: NSImage, rep: NSBitmapImageRep) {
        canvas = CanvasView(image: image, rep: rep)

        let window = EditorPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                 styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        window.hidesOnDeactivate = false
        window.isFloatingPanel = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.title = "jogucap"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 620, height: 260)
        super.init(window: window)
        window.delegate = self

        buildUI()
        sizeWindow(for: image.size)
        installKeyMonitor()

        canvas.onSelectionChange = { [weak self] a in
            guard let self = self, let a = a else { return }
            self.reflect(color: a.color)
            self.sizeControl.selectedSegment = a.size
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: UI

    private func buildUI() {
        guard let content = window?.contentView else { return }

        toolControl.segmentCount = 3
        let tools: [(String, String, String)] = [
            ("arrow.up.right", "Arrow (A)", "A"), ("rectangle", "Rectangle (R)", "R"), ("textformat", "Text (T)", "T"),
        ]
        for (i, t) in tools.enumerated() {
            toolControl.setImage(NSImage(systemSymbolName: t.0, accessibilityDescription: t.1), forSegment: i)
            toolControl.setToolTip(t.1, forSegment: i)
            toolControl.setWidth(36, forSegment: i)
        }
        toolControl.trackingMode = .selectOne
        toolControl.selectedSegment = Tool.rect.rawValue
        toolControl.target = self
        toolControl.action = #selector(toolChanged)

        for c in Self.palette {
            let b = SwatchButton(color: c)
            b.target = self
            b.action = #selector(swatchClicked(_:))
            swatches.append(b)
        }
        swatches.first?.isChosen = true

        colorWell.color = .systemRed
        colorWell.target = self
        colorWell.action = #selector(colorWellChanged)
        colorWell.toolTip = "Custom color"
        if #available(macOS 13.0, *) { colorWell.colorWellStyle = .minimal }
        colorWell.translatesAutoresizingMaskIntoConstraints = false
        colorWell.widthAnchor.constraint(equalToConstant: 32).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 22).isActive = true

        sizeControl.segmentCount = 3
        for (i, l) in ["S", "M", "L"].enumerated() {
            sizeControl.setLabel(l, forSegment: i)
            sizeControl.setWidth(28, forSegment: i)
        }
        sizeControl.toolTip = "Line width / text size"
        sizeControl.selectedSegment = 1
        sizeControl.target = self
        sizeControl.action = #selector(sizeChanged)

        let hint = NSTextField(labelWithString: "⌘C copy & close")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)

        let colors = NSStackView(views: swatches + [colorWell])
        colors.spacing = 2

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let bar = NSStackView(views: [toolControl, colors, sizeControl, spacer, hint])
        bar.spacing = 14
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 14)
        bar.translatesAutoresizingMaskIntoConstraints = false

        let container = CanvasContainer(canvas: canvas)
        container.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(bar)
        content.addSubview(container)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 40),
            container.topAnchor.constraint(equalTo: bar.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    private func sizeWindow(for imageSize: CGSize) {
        guard let window = window else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let chrome = CGSize(width: 24, height: 40 + 24)
        var w = imageSize.width + chrome.width
        var h = imageSize.height + chrome.height
        w = min(max(w, window.minSize.width), visible.width * 0.92)
        h = min(max(h, window.minSize.height), visible.height * 0.92)
        let frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: w, height: h))
        window.setFrame(NSRect(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2,
                               width: frame.width, height: frame.height), display: false)
    }

    func present() {
        guard let window = window else { return }
        // Float while it has focus so the app you came from can't cover it; drops to a
        // normal window as soon as you click elsewhere (see windowDidResignKey).
        window.level = .floating
        window.orderFrontRegardless()
        window.makeKey()
        window.makeFirstResponder(canvas)
        Self.activateApp()
    }

    private static func activateApp() {
        // macOS 14's `activate()` isn't in this SDK; call it dynamically when available.
        let sel = NSSelectorFromString("activate")
        if NSApp.responds(to: sel) {
            NSApp.perform(sel)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Actions

    @objc private func toolChanged() {
        canvas.tool = Tool(rawValue: toolControl.selectedSegment) ?? .arrow
    }

    private func setTool(_ t: Tool) {
        toolControl.selectedSegment = t.rawValue
        toolChanged()
    }

    @objc private func swatchClicked(_ sender: SwatchButton) {
        reflect(color: sender.swatchColor)
        canvas.applyStyle(color: sender.swatchColor)
    }

    @objc private func colorWellChanged() {
        swatches.forEach { $0.isChosen = false }
        canvas.applyStyle(color: colorWell.color)
    }

    @objc private func sizeChanged() {
        canvas.applyStyle(size: sizeControl.selectedSegment)
    }

    private func reflect(color: NSColor) {
        for s in swatches { s.isChosen = (s.swatchColor == color) }
        colorWell.color = color
    }

    private func copyAndClose() {
        guard let rep = canvas.renderFlattened(), let png = rep.representation(using: .png, properties: [:]) else {
            NSSound.beep()
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.png, .tiff], owner: nil)
        pb.setData(png, forType: .png)
        if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        window?.close()
    }

    private func save() {
        guard let window = window else { return }
        canvas.endTextEditing()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        panel.nameFieldStringValue = "jogucap \(f.string(from: Date())).png"
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let url = panel.url,
                  let png = self?.canvas.renderFlattened()?.representation(using: .png, properties: [:]) else { return }
            do { try png.write(to: url) } catch { NSAlert(error: error).runModal() }
        }
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, event.window === self.window else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    /// Returns true if the event was consumed.
    private func handleKey(_ e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = e.charactersIgnoringModifiers?.lowercased() ?? ""

        // ⌘C always copies the whole image and closes — regardless of selection or text editing.
        if flags == .command && key == "c" {
            copyAndClose()
            return true
        }

        if flags == .command && key == "w" { window?.close(); return true }
        if flags == .command && key == "s" { save(); return true }

        // Everything else goes to the text field while typing.
        if canvas.isEditingText {
            let textActions: [String: Selector] = [
                "x": #selector(NSText.cut(_:)), "v": #selector(NSText.paste(_:)),
                "a": #selector(NSText.selectAll(_:)), "z": Selector(("undo:")),
            ]
            if flags == .command, let action = textActions[key] {
                return NSApp.sendAction(action, to: nil, from: nil)
            }
            if flags == [.command, .shift] && key == "z" {
                return NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
            }
            return false
        }

        if flags == .command && key == "z" { canvas.undo(); return true }
        if flags == [.command, .shift] && key == "z" { canvas.redo(); return true }

        guard flags.isEmpty || flags == .shift else { return false }
        switch e.keyCode {
        case 51, 117: // delete, forward delete
            canvas.deleteSelected()
            return true
        case 123, 124, 125, 126: // ← → ↓ ↑ nudge (Shift = 10pt)
            let step: CGFloat = flags.contains(.shift) ? 10 : 1
            let d: [UInt16: (CGFloat, CGFloat)] = [123: (-step, 0), 124: (step, 0), 125: (0, step), 126: (0, -step)]
            return canvas.nudgeSelected(dx: d[e.keyCode]!.0, dy: d[e.keyCode]!.1)
        case 53: // esc
            if !canvas.deselect() { window?.close() }
            return true
        default:
            break
        }
        switch key {
        case "a": setTool(.arrow); return true
        case "r": setTool(.rect); return true
        case "t": setTool(.text); return true
        case "1", "2", "3":
            sizeControl.selectedSegment = Int(key)! - 1
            sizeChanged()
            return true
        default:
            return false
        }
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        window?.level = .normal
    }

    func windowWillClose(_ notification: Notification) {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        onClose?(self)
    }
}
