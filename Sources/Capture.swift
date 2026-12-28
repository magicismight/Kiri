import AppKit
import OSLog
import ScreenCaptureKit

struct CaptureTiming: Sendable {
    private static let log = Logger(subsystem: "io.github.magicismight.Kiri", category: "Capture")
    private let start: CFTimeInterval

    init(elapsed: TimeInterval = 0) {
        start = CACurrentMediaTime() - elapsed
    }

    func mark(_ stage: String) {
        let elapsed = (CACurrentMediaTime() - start) * 1000
        Self.log.info("\(stage, privacy: .public) \(elapsed, format: .fixed(precision: 1), privacy: .public) ms")
    }
}

struct Display: Sendable {
    let rect: CGRect
    let scale: CGFloat
    let image: CGImage

    @MainActor static func snapshot(_ rect: CGRect, scale: CGFloat, filter: SCContentFilter? = nil) async throws
        -> Display
    {
        let config = SCScreenshotConfiguration()
        config.showsCursor = false
        config.dynamicRange = .sdr
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        let shot: SCScreenshotOutput
        if let filter {
            shot = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
        } else {
            shot = try await SCScreenshotManager.captureScreenshot(rect: rect, configuration: config)
        }
        guard let image = shot.sdrImage else { throw CocoaError(.fileReadUnknown) }
        return Display(rect: rect, scale: scale, image: image)
    }

    // The compositor can still show the panel for one frame after orderOut.
    @MainActor final class PanelExclusion {
        private let displays: [SCDisplay]
        private let apps: [SCRunningApplication]

        init() async throws {
            let content = try await SCShareableContent.currentProcess
            displays = content.displays
            apps = content.applications.filter { $0.processID == getpid() }
        }

        func capture(_ rect: CGRect, scale: CGFloat, on id: CGDirectDisplayID?) async throws -> Display {
            guard let display = displays.first(where: { $0.displayID == id }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
            return try await Display.snapshot(rect, scale: scale, filter: filter)
        }
    }

    @MainActor static func capture(excluding exclusion: PanelExclusion? = nil, timing: CaptureTiming = CaptureTiming())
        async throws -> [Display]
    {
        let connected = NSScreen.screens
        guard let height = connected.first?.frame.height else { return [] }
        timing.mark("capture ready")
        return try await withThrowingTaskGroup(of: Display.self) { group in
            for screen in connected {
                let rect = screen.frame.flip(height)
                let scale = screen.backingScaleFactor
                let id = screen.cgDirectDisplayID
                group.addTask {
                    if let exclusion { return try await exclusion.capture(rect, scale: scale, on: id) }
                    return try await snapshot(rect, scale: scale)
                }
            }
            var result: [Display] = []
            for try await screen in group {
                result.append(screen)
                timing.mark("display ready")
            }
            return result
        }
    }

    func draw(operation: NSCompositingOperation = .copy) {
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
