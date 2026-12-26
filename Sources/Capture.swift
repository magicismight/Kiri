import AppKit
import ScreenCaptureKit

struct Display: Sendable {
    let rect: CGRect
    let scale: CGFloat
    let image: CGImage

    static func snapshot(_ rect: CGRect, scale: CGFloat, excludeSelfOn displayID: CGDirectDisplayID?) async throws
        -> Display
    {
        let config = SCScreenshotConfiguration()
        config.showsCursor = false
        config.dynamicRange = .sdr
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        let shot: SCScreenshotOutput
        if let displayID {
            // orderOut can leave the panel in the last composited frame. Filter Kiri
            // out at the source without enumerating apps on the normal hotkey path.
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let ownApps = content.applications.filter { $0.processID == getpid() }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            shot = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
        } else {
            shot = try await SCScreenshotManager.captureScreenshot(rect: rect, configuration: config)
        }
        guard let image = shot.sdrImage else { throw CocoaError(.fileReadUnknown) }
        return Display(rect: rect, scale: scale, image: image)
    }

    @MainActor static func capture(excludingSelf: Bool = false) async throws -> [Display] {
        let connected = NSScreen.screens
        guard let height = connected.first?.frame.height else { return [] }
        return try await withThrowingTaskGroup(of: Display.self) { group in
            for screen in connected {
                let rect = screen.frame.flip(height)
                let scale = screen.backingScaleFactor
                let id = excludingSelf ? screen.cgDirectDisplayID : nil
                group.addTask { try await snapshot(rect, scale: scale, excludeSelfOn: id) }
            }
            var result: [Display] = []
            for try await screen in group { result.append(screen) }
            return result
        }
    }

    @MainActor func draw(operation: NSCompositingOperation = .copy) {
        NSImage(cgImage: image, size: rect.size).draw(
            in: rect, from: .zero, operation: operation,
            fraction: 1, respectFlipped: true, hints: nil)
    }
}

extension CGRect {
    func flip(_ height: CGFloat) -> CGRect {
        CGRect(x: minX, y: height - maxY, width: width, height: self.height)
    }

    init(from a: CGPoint, to b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(maxX, max(minX, p.x)), y: min(maxY, max(minY, p.y)))
    }

    var handles: [CGPoint] {
        [minY, midY, maxY].flatMap { y in [minX, midX, maxX].map { x in CGPoint(x: x, y: y) } }
    }

    func resized(at index: Int, to p: CGPoint) -> CGRect {
        var a = origin
        var b = CGPoint(x: maxX, y: maxY)
        if index % 3 == 0 { a.x = p.x }
        if index % 3 == 2 { b.x = p.x }
        if index / 3 == 0 { a.y = p.y }
        if index / 3 == 2 { b.y = p.y }
        return CGRect(from: a, to: b)
    }
}

struct WindowTarget {
    let rect: CGRect
    let id: CGWindowID
    let owner: pid_t
    let app: String
    let title: String

    static func visible() -> [Self] {
        let items =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let owner = item[kCGWindowOwnerPID as String] as? pid_t, owner != getpid(),
                item[kCGWindowLayer as String] as? Int == 0,
                let id = item[kCGWindowNumber as String] as? CGWindowID,
                let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 8, frame.height > 8,
                (item[kCGWindowAlpha as String] as? Double ?? 1) > 0
            else { return nil }
            return Self(
                rect: frame.integral, id: id, owner: owner,
                app: item[kCGWindowOwnerName as String] as? String ?? "",
                title: item[kCGWindowName as String] as? String ?? "")
        }
    }

    func snapshot(scale: CGFloat) async throws -> Display {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let config = SCScreenshotConfiguration()
        config.ignoreShadows = true
        config.showsCursor = false
        config.dynamicRange = .sdr
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let shot = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
        guard let image = shot.sdrImage else { throw CocoaError(.fileReadUnknown) }
        return Display(rect: rect, scale: scale, image: image)
    }
}
