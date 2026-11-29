import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let capturer = Capturer()
    private var editors: [EditorWindowController] = []
    private lazy var settings: SettingsWindowController = {
        let s = SettingsWindowController()
        s.onShortcutsChanged = { [weak self] in self?.rebuildMenu() }
        return s
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        NSApp.mainMenu = makeMainMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: 30)
        if let button = statusItem.button {
            // Viewfinder frame as a template image (tinted like other menu bar icons)...
            let frame = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "jogucap")?
                .withSymbolConfiguration(.init(pointSize: 20, weight: .regular))
            frame?.isTemplate = true
            button.image = frame
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone

            // ...with a full-colour sheep pinned to its exact centre.
            if let sheep = Self.croppedEmoji("🐑") {
                let view = NSImageView(image: sheep)
                view.imageScaling = .scaleProportionallyUpOrDown
                view.translatesAutoresizingMaskIntoConstraints = false
                button.addSubview(view)
                let w: CGFloat = 12
                NSLayoutConstraint.activate([
                    view.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                    view.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                    view.widthAnchor.constraint(equalToConstant: w),
                    view.heightAnchor.constraint(equalToConstant: w * sheep.size.height / sheep.size.width),
                ])
            }
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()

        capturer.onCapture = { [weak self] image, rep in self?.openEditor(image: image, rep: rep) }
        HotKeyCenter.shared.handler = { [weak self] action in self?.perform(action) }
        let failed = HotKeyCenter.shared.reloadAll()
        if !failed.isEmpty {
            NSLog("jogucap: could not register hotkeys: \(failed)")
        }

        // First launch: ask for Screen Recording permission up-front.
        if !UserDefaults.standard.bool(forKey: "didAskPermission") {
            UserDefaults.standard.set(true, forKey: "didAskPermission")
            if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        }
    }

    /// Renders an emoji and trims transparent padding, so it can be centred by its visible pixels.
    private static func croppedEmoji(_ emoji: String) -> NSImage? {
        let px = 128
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let str = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: 90)])
        let sz = str.size()
        str.draw(at: NSPoint(x: (CGFloat(px) - sz.width) / 2, y: (CGFloat(px) - sz.height) / 2))
        NSGraphicsContext.restoreGraphicsState()

        var minX = px, minY = px, maxX = -1, maxY = -1
        for y in 0..<px {
            for x in 0..<px where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY,
              let cg = rep.cgImage?.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) { rebuildMenu() }

    private func rebuildMenu() {
        guard let menu = statusItem?.menu else { return }
        menu.removeAllItems()

        for action in HotKeyAction.allCases {
            let item = NSMenuItem(title: action.title, action: #selector(menuCapture(_:)), keyEquivalent: "")
            item.tag = Int(action.rawValue)
            item.target = self
            if let s = Preferences.shortcut(for: action) {
                // Show the shortcut right-aligned like a normal key equivalent.
                let attr = NSMutableAttributedString(string: action.title + "\t")
                attr.append(NSAttributedString(string: s.display, attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
                let style = NSMutableParagraphStyle()
                style.tabStops = [NSTextTab(textAlignment: .right, location: 200)]
                attr.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: attr.length))
                attr.addAttribute(.font, value: NSFont.menuFont(ofSize: 0), range: NSRange(location: 0, length: attr.length))
                item.attributedTitle = attr
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        let prefs = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit jogucap", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func menuCapture(_ sender: NSMenuItem) {
        guard let action = HotKeyAction(rawValue: UInt32(sender.tag)) else { return }
        // Let the menu finish closing before the crosshair appears.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.perform(action) }
    }

    @objc private func openSettings() { settings.show() }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }

    // MARK: Capture

    private func perform(_ action: HotKeyAction) {
        switch action {
        case .captureArea: capturer.capture(.area)
        case .captureFullScreen: capturer.capture(.fullScreen)
        }
    }

    private func openEditor(image: NSImage, rep: NSBitmapImageRep) {
        let editor = EditorWindowController(image: image, rep: rep)
        editor.onClose = { [weak self] e in
            DispatchQueue.main.async { self?.editors.removeAll { $0 === e } }
        }
        editors.append(editor)
        editor.present()
    }

    // A hidden main menu so standard editing shortcuts work inside text fields.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit jogucap", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
