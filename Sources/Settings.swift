import AppKit
import ServiceManagement

/// Click, then press a key combination. Esc cancels, ⌫ clears.
final class ShortcutRecorder: NSButton {
    var shortcut: Shortcut? { didSet { updateTitle() } }
    var onChange: ((Shortcut?) -> Void)?

    private var monitor: Any?
    private var recording = false { didSet { updateTitle() } }

    init(shortcut: Shortcut?) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(clicked)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 170).isActive = true
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateTitle() {
        if recording {
            title = "Type shortcut…"
        } else {
            title = shortcut?.display ?? "Click to record"
        }
    }

    @objc private func clicked() {
        recording ? stop() : start()
    }

    private func start() {
        recording = true
        HotKeyCenter.shared.unregisterAll() // so pressing the current shortcut gets recorded, not fired
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            self?.handle(e)
            return nil
        }
    }

    func stop() {
        guard recording else { return }
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
        HotKeyCenter.shared.reloadAll()
    }

    private func handle(_ e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if e.keyCode == 53 && flags.isEmpty { stop(); return }
        if (e.keyCode == 51 || e.keyCode == 117) && flags.isEmpty {
            shortcut = nil
            onChange?(nil)
            stop()
            return
        }
        let isFunctionKey = KeyNames.functionKeys.contains(e.keyCode)
        guard isFunctionKey || !flags.intersection([.command, .option, .control]).isEmpty else {
            NSSound.beep() // needs ⌘, ⌥ or ⌃ (except F-keys)
            return
        }
        let s = Shortcut(keyCode: UInt32(e.keyCode), carbonModifiers: Shortcut.carbonFlags(from: flags))
        shortcut = s
        onChange?(s)
        stop()
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private var recorders: [HotKeyAction: ShortcutRecorder] = [:]
    private let warning = NSTextField(labelWithString: "")
    private let loginCheckbox = NSButton(checkboxWithTitle: "Launch jogucap at login", target: nil, action: nil)
    private let permissionLabel = NSTextField(labelWithString: "")
    var onShortcutsChanged: (() -> Void)?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 260),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "jogucap Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        guard let content = window?.contentView else { return }

        var rows: [[NSView]] = []
        for action in HotKeyAction.allCases {
            let r = ShortcutRecorder(shortcut: Preferences.shortcut(for: action))
            r.onChange = { [weak self] s in self?.set(s, for: action) }
            recorders[action] = r
            let label = NSTextField(labelWithString: action.title + ":")
            rows.append([label, r])
        }

        let grid = NSGridView(views: rows)
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 10
        grid.columnSpacing = 10

        let help = NSTextField(wrappingLabelWithString: "Click a shortcut, then press the new key combination. Esc cancels, ⌫ clears it.")
        help.textColor = .secondaryLabelColor
        help.font = .systemFont(ofSize: 11)

        warning.textColor = .systemRed
        warning.font = .systemFont(ofSize: 11)

        loginCheckbox.target = self
        loginCheckbox.action = #selector(toggleLogin)

        permissionLabel.font = .systemFont(ofSize: 11)
        let permButton = NSButton(title: "Open Screen Recording Settings…", target: self, action: #selector(openPermissions))
        permButton.bezelStyle = .rounded
        permButton.controlSize = .small
        let permRow = NSStackView(views: [permissionLabel, permButton])
        permRow.spacing = 8

        let stack = NSStackView(views: [grid, help, warning, loginCheckbox, permRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            help.widthAnchor.constraint(lessThanOrEqualToConstant: 390),
        ])
    }

    func refresh() {
        for (action, r) in recorders { r.shortcut = Preferences.shortcut(for: action) }
        loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let granted = CGPreflightScreenCaptureAccess()
        permissionLabel.stringValue = granted ? "Screen Recording: allowed ✓" : "Screen Recording: not allowed"
        permissionLabel.textColor = granted ? .secondaryLabelColor : .systemOrange
    }

    func show() {
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func set(_ s: Shortcut?, for action: HotKeyAction) {
        // Don't allow the same combo on two actions.
        if let s = s {
            for other in HotKeyAction.allCases where other != action && Preferences.shortcut(for: other) == s {
                Preferences.setShortcut(nil, for: other)
                recorders[other]?.shortcut = nil
            }
        }
        Preferences.setShortcut(s, for: action)
        let failed = HotKeyCenter.shared.reloadAll()
        warning.stringValue = failed.isEmpty ? "" :
            "Couldn't register: " + failed.map { $0.title }.joined(separator: ", ") + " (already in use?)"
        onShortcutsChanged?()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
        refresh()
    }

    @objc private func openPermissions() {
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func windowWillClose(_ notification: Notification) {
        recorders.values.forEach { $0.stop() }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refresh()
    }
}
