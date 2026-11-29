import AppKit

enum CaptureMode {
    case area
    case fullScreen
}

/// Uses the system `screencapture` tool, which gives the native crosshair area selection
/// (Space toggles window capture, Esc cancels).
final class Capturer {
    var onCapture: ((NSImage, NSBitmapImageRep) -> Void)?
    private var running = false

    func capture(_ mode: CaptureMode) {
        guard !running else { return }

        running = true
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("jogucap-\(UUID().uuidString).png")

        var args = ["-x", "-t", "png"]
        switch mode {
        case .area:
            args.append("-i")
        case .fullScreen:
            args += ["-D", "\(Self.displayIndexUnderMouse())"]
        }
        args.append(url.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = args
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.finish(url: url) }
        }
        do {
            try process.run()
        } catch {
            running = false
            NSSound.beep()
        }
    }

    private func finish(url: URL) {
        running = false
        defer { try? FileManager.default.removeItem(at: url) }
        // No file means the user cancelled the selection.
        guard let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data) else { return }
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        onCapture?(image, rep)
    }

    private static func displayIndexUnderMouse() -> Int {
        let mouse = NSEvent.mouseLocation
        let idx = NSScreen.screens.firstIndex { NSMouseInRect(mouse, $0.frame, false) } ?? 0
        return idx + 1 // screencapture -D is 1-based
    }
}
