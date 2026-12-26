import AppKit
import ImageIO
import UniformTypeIdentifiers

struct AgentError: Error {
    let code: String
    let message: String

    static let codes: [String: Int32] = [
        "service_unavailable": 1, "capture_failed": 1, "render_failed": 1,
        "invalid_arguments": 2, "invalid_region": 2, "invalid_marks": 2, "invalid_image": 2, "invalid_output": 2,
        "image_too_large": 2,
        "permission_required": 3, "agent_disabled": 3, "no_display": 4, "window_not_found": 4, "window_changed": 4,
        "display_not_found": 4,
        "output_exists": 5, "write_failed": 5,
    ]
    var exitCode: Int32 { Self.codes[code] ?? 1 }
    var data: Data {
        let error: [String: Any] = ["kind": code, "message": message, "exit_code": exitCode]
        return try! JSONSerialization.data(
            withJSONObject: ["ok": false, "error": error] as [String: Any],
            options: [.sortedKeys, .withoutEscapingSlashes])
    }
    init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

// Each invocation is isolated from the interactive app, its shortcut and the clipboard.
@MainActor enum AgentCLI {
    typealias Object = [String: Any]

    static var enabled: Bool {
        get { !UserDefaults.standard.bool(forKey: "agentCaptureDisabled") }
        set { UserDefaults.standard.set(!newValue, forKey: "agentCaptureDisabled") }
    }

    static func handles(_ arguments: [String]) -> Bool {
        if (CommandLine.arguments[0] as NSString).lastPathComponent == "kiri" { return true }
        guard let first = arguments.first else { return false }
        return first != "--login" && !["-psn_", "-NS", "-Apple"].contains(where: first.hasPrefix)
    }

    static func run(_ arguments: [String]) async -> Never {
        umask(0o077)
        do {
            var result = try await execute(arguments)
            result["ok"] = true
            let data = try JSONSerialization.data(
                withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes])
            FileHandle.standardOutput.write(data + Data([10]))
            exit(0)
        } catch {
            let failure = error as? AgentError ?? AgentError("capture_failed", error.localizedDescription)
            FileHandle.standardError.write(failure.data + Data([10]))
            exit(failure.exitCode)
        }
    }

    static var version: String {
        let file = Bundle.main.executableURL?.resolvingSymlinksInPath()
        let root = file?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundle = root.flatMap { Bundle(url: $0) } ?? .main
        return bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    static var schema: Object {
        let output = ["path": "absolute PNG path", "width": "pixels", "height": "pixels", "marks": "count"]
        return [
            "name": "kiri", "version": version, "schemaVersion": 1, "format": "json",
            "commands": [
                "status": [
                    "result": ["version": "string", "screenCapture": "boolean", "agentEnabled": "boolean"]
                ],
                "displays": ["result": ["displays": ["id", "primary", "frame", "scale"]]],
                "windows": [
                    "optional": ["--app": "name substring"],
                    "result": ["windows": ["id", "app", "title", "frame"]],
                ],
                "capture": [
                    "exclusive": [
                        "--front": "flag", "--window": "id", "--display": "id", "--region": "x,y,w,h",
                        "--all": "flag",
                    ],
                    "default": "primary display",
                    "optional": ["--native": "flag", "--marks": "array or -", "--output": "new PNG"],
                    "result": output.merging(["origin": "[x,y]", "scale": "pixels per point"]) { _, v in v },
                ],
                "annotate": [
                    "input": "PNG path", "required": ["--marks": "array or -"],
                    "optional": ["--output": "new PNG"],
                    "result": output.merging(["input": "source PNG path"]) { _, v in v },
                ],
            ] as Object,
            "marks": [
                "rect": ["rect": "[x,y,w,h]"],
                "line": ["from": "[x,y]", "to": "[x,y]", "optional": ["text", "style", "size", "background"]],
                "arrow": ["from": "[x,y]", "to": "[x,y]", "optional": ["text", "style", "size", "background"]],
                "text": ["at": "[x,y]", "text": "string", "optional": ["size", "border"]],
                "pen": ["points": "[[x,y],...]"],
            ] as Object,
            "options": [
                "style": ["straight", "elbow", "curve"],
                "color": ["#RRGGBB", "red", "orange", "yellow", "green", "blue", "purple", "black", "white"],
                "width": [0.5, 128], "size": [4, 512],
            ] as Object,
            "coordinates": [
                "regions": "global points", "annotations": "output pixels", "origin": "top left",
                "axes": "right, down",
            ],
            "output": [
                "stdout": "one JSON result", "stderr": "JSON error.kind and error.message",
                "defaultPath": "private temporary PNG", "overwrite": false,
            ] as Object,
            "errors": AgentError.codes,
        ]
    }

    static func execute(_ arguments: [String]) async throws -> Object {
        var args = arguments[...]
        if args.first == "--json" { args = args.dropFirst() }
        let command = args.popFirst() ?? "help"
        let usage = AgentError("invalid_arguments", "Run kiri help for commands and examples.")
        switch command {
        case "schema", "--schema": return schema
        case "help", "--help", "-h":
            return [
                "version": version,
                "commands": [
                    "schema", "status", "displays", "windows [--app NAME]",
                    "capture [--front | --window ID | --display ID | --region X,Y,W,H | --all] [--native] [--marks JSON] [-o FILE.png]",
                    "annotate FILE.png --marks JSON [-o FILE.png]",
                ],
                "coordinates":
                    "Top-left origin. Capture regions use global screen points. Marks use output pixels. Default is 1 pixel per point.",
                "marks":
                    "Pass an array or use --marks - for stdin. Colors are #RRGGBB or named colors. Optional width, size, text border, line background and style (straight, elbow, curve).",
                "examples": [
                    ["type": "rect", "rect": [20, 40, 120, 60], "color": "#FF453A"],
                    [
                        "type": "arrow", "from": [260, 160], "to": [140, 100], "text": "Save",
                        "background": "white",
                    ],
                    ["type": "line", "from": [40, 130], "to": [140, 130]],
                    ["type": "text", "at": [20, 10], "text": "Step 1", "size": 18],
                    ["type": "pen", "points": [[12, 12], [20, 20], [30, 16]]],
                ] as [Object],
            ]
        case "--version", "version": return ["version": version]
        case "status":
            guard args.isEmpty else { throw usage }
            return try await AgentBridge.send(.status).0
        case "displays":
            guard args.isEmpty else { throw usage }
            return [
                "displays": screens().enumerated().map { index, screen -> Object in
                    ["id": screen.id, "primary": index == 0, "frame": frame(screen.rect), "scale": screen.scale]
                }
            ]
        case "windows":
            var filter: String?
            if !args.isEmpty {
                guard args.count == 2, args.popFirst() == "--app", let name = args.popFirst(), !name.isEmpty else {
                    throw usage
                }
                filter = name
            }
            return try await AgentBridge.send(.windows(filter)).0
        case "capture", "annotate": break
        default: throw usage
        }

        var input: URL?
        if command == "annotate" {
            guard let name = args.popFirst(), !name.hasPrefix("-") else { throw usage }
            input = file(name)
        }
        var output: URL?
        var target: Target?
        var native = false
        var marks: [AgentMark]?
        while let flag = args.popFirst() {
            switch flag {
            case "--output", "-o":
                guard output == nil, let path = args.popFirst(), !path.isEmpty else { throw usage }
                output = file(path)
            case "--marks":
                guard marks == nil, let value = args.popFirst() else { throw usage }
                guard value != "-" || isatty(STDIN_FILENO) == 0 else { throw usage }
                let data = value == "-" ? FileHandle.standardInput.readData(ofLength: 1_048_577) : Data(value.utf8)
                marks = try AgentMark.parse(data)
            case "--native" where input == nil && !native: native = true
            default:
                guard input == nil, target == nil else { throw usage }
                switch flag {
                case "--front": target = .front
                case "--all": target = .all
                case "--window", "--display":
                    guard let raw = args.popFirst(), let id = UInt32(raw), id != 0 else { throw usage }
                    target = flag == "--window" ? .window(id) : .display(id)
                case "--region":
                    guard let raw = args.popFirst() else { throw usage }
                    let fields = raw.components(separatedBy: ",")
                    let v = fields.compactMap { Int32($0) }
                    guard v.count == 4, fields.count == 4, v[2] > 0, v[3] > 0 else { throw usage }
                    target = .region(CGRect(x: Int(v[0]), y: Int(v[1]), width: Int(v[2]), height: Int(v[3])))
                default: throw usage
                }
            }
        }
        guard input == nil || marks?.isEmpty == false else {
            throw AgentError("invalid_marks", "annotate requires at least one mark.")
        }
        let url =
            output
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Kiri-\(UUID().uuidString).png")
        guard url.pathExtension.lowercased() == "png" else {
            throw AgentError("invalid_output", "Use a .png output path.")
        }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw AgentError("output_exists", "Choose a new output path.")
        }
        let result: Object
        let png: Data
        if let input {
            (result, png) = try await encode(readPNG(input), marks: marks ?? [], live: false)
        } else {
            let (info, data) = try await AgentBridge.send(
                .capture(target ?? .primary, native: native, marks: marks ?? []))
            guard let data else { throw AgentError("capture_failed", "No image returned.") }
            (result, png) = (info, data)
        }
        do { try png.write(to: url, options: .withoutOverwriting) } catch {
            throw AgentError(
                "write_failed", "Could not create \(url.path). Choose a new path in a writable directory.")
        }
        var response = result
        response["path"] = url.path
        if let input { response["input"] = input.path }
        return response
    }

    static func respond(to request: AgentRequest) async throws -> (Object, Data?) {
        switch request {
        case .status:
            return (
                ["version": version, "screenCapture": CGPreflightScreenCaptureAccess(), "agentEnabled": enabled],
                nil
            )
        case .windows(let filter):
            try requireAccess()
            let matches = WindowTarget.visible().filter { target in
                filter.map { target.app.localizedCaseInsensitiveContains($0) } ?? true
            }
            return (
                [
                    "windows": matches.map { target -> Object in
                        ["id": target.id, "app": target.app, "title": target.title, "frame": frame(target.rect)]
                    }
                ], nil
            )
        case .capture(let target, let native, let marks):
            try requireAccess()
            let capture = try await plan(target, native: native)
            let source = try await capture.capture()
            try requireAccess()
            let result = try await encode(source, marks: marks, live: true)
            try requireAccess()
            return result
        }
    }

    private static func encode(_ source: Display, marks: [AgentMark], live: Bool) async throws -> (Object, Data) {
        let image = try render(source.image, marks: marks)
        guard let png = await Task.detached(priority: .userInitiated, operation: { PNG.encode(image) }).value
        else {
            throw AgentError("render_failed", "Could not encode the PNG.")
        }
        var result: Object = ["width": image.width, "height": image.height, "marks": marks.count]
        if live {
            result["origin"] = [source.rect.minX, source.rect.minY]
            result["scale"] = source.scale
        }
        return (result, png)
    }

    private static func file(_ name: String) -> URL {
        URL(fileURLWithPath: (name as NSString).expandingTildeInPath).standardizedFileURL
    }

    static func readPNG(_ url: URL) throws -> Display {
        let invalid = AgentError("invalid_image", "Expected a readable PNG of at most 128 megapixels.")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetType(source) == UTType.png.identifier as CFString,
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? Int,
            let height = props[kCGImagePropertyPixelHeight] as? Int,
            height > 0, width > 0, width <= 128_000_000 / height,
            let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw invalid }
        return Display(rect: CGRect(x: 0, y: 0, width: width, height: height), scale: 1, image: image)
    }

    static func render(_ image: CGImage, marks: [AgentMark]) throws -> CGImage {
        if marks.isEmpty { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var artwork = Artwork(rect: rect)
        for (index, item) in marks.enumerated() {
            artwork.replace(try item.mark(in: rect, index: index))
        }
        guard let result = artwork.render([Display(rect: rect, scale: 1, image: image)], window: nil) else {
            throw AgentError("render_failed", "Could not render annotations.")
        }
        return result
    }
}

extension AgentCLI {
    enum Target: Codable, Sendable {
        case primary, front, all
        case display(UInt32)
        case window(UInt32)
        case region(CGRect)
    }
    struct Screen {
        let id: CGDirectDisplayID
        let rect: CGRect
        let scale: CGFloat
    }
    static func frame(_ rect: CGRect) -> [CGFloat] { [rect.minX, rect.minY, rect.width, rect.height] }
    static func screens() -> [Screen] {
        let list = NSScreen.screens
        let height = list.first?.frame.height ?? 0
        return list.compactMap { screen in
            guard let id = screen.cgDirectDisplayID else { return nil }
            return Screen(id: id, rect: screen.frame.flip(height), scale: screen.backingScaleFactor)
        }
    }
    static func requireAccess() throws {
        guard enabled else {
            throw AgentError("agent_disabled", "Allow Agent Screenshots is off in Kiri settings.")
        }
        guard CGPreflightScreenCaptureAccess() else {
            throw AgentError(
                "permission_required",
                "Enable Screen & System Audio Recording for Kiri in System Settings, then retry. Annotating an existing PNG needs no screen access."
            )
        }
    }

    struct Plan {
        let rect: CGRect
        let scale: CGFloat
        let window: WindowTarget?
        let regions: [CGRect]

        @MainActor func capture() async throws -> Display {
            var parts: [Display] = []
            if let window {
                let image = try await window.snapshot(scale: scale)
                guard
                    WindowTarget.visible().contains(where: {
                        $0.id == window.id && $0.owner == window.owner && $0.rect == rect
                    })
                else {
                    throw AgentError(
                        "window_changed", "The window changed during capture. Refresh the window list.")
                }
                parts.append(image)
            } else {
                for region in regions {
                    parts.append(try await Display.snapshot(region, scale: scale, excludeSelfOn: nil))
                }
            }
            if parts.count == 1, let only = parts.first, only.rect == rect {
                let w = Int(rect.width * scale)
                let h = Int(rect.height * scale)
                if only.image.width == w, only.image.height == h { return only }
            }
            guard let image = Artwork(rect: rect).render(parts, window: nil) else {
                throw AgentError("capture_failed", "Could not combine the captured regions.")
            }
            return Display(rect: rect, scale: scale, image: image)
        }
    }

    // macOS briefly overshoots a window's final size while opening it. Pin the
    // original window even if focus changes, and wait for its geometry to settle.
    static func settled(_ target: WindowTarget) async throws -> WindowTarget {
        var previous = target
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(110))
            try requireAccess()
            guard
                let current = WindowTarget.visible().first(where: {
                    $0.id == target.id && $0.owner == target.owner
                })
            else {
                throw AgentError("window_not_found", "The selected window closed. Refresh the window list.")
            }
            if current.rect == previous.rect { return current }
            previous = current
        }
        throw AgentError("window_changed", "The window is moving or resizing. Retry when it stops.")
    }

    static func plan(_ target: Target, native: Bool) async throws -> Plan {
        let screens = screens()
        guard let main = screens.first else { throw AgentError("no_display", "No active display.") }
        let desktop = screens.reduce(CGRect.null) { $0.union($1.rect) }
        var window: WindowTarget?
        let rect: CGRect
        switch target {
        case .primary: rect = main.rect
        case .all: rect = desktop
        case .display(let id):
            guard let match = screens.first(where: { $0.id == id }) else {
                throw AgentError("display_not_found", "Run kiri displays to refresh display IDs.")
            }
            rect = match.rect
        case .region(let r):
            guard desktop.contains(r), screens.contains(where: { $0.rect.intersects(r) }) else {
                throw AgentError(
                    "invalid_region", "The region must be inside the desktop and intersect a display.")
            }
            rect = r
        case .front, .window:
            let windows = WindowTarget.visible()
            if case .window(let id) = target {
                window = windows.first(where: { $0.id == id })
            } else {
                window = windows.first
            }
            guard let initial = window else {
                throw AgentError("window_not_found", "Run kiri windows to refresh window IDs.")
            }
            let stable = try await settled(initial)
            window = stable
            rect = stable.rect
        }
        let matching = screens.filter { $0.rect.intersects(rect) }
        let scale = native ? matching.map(\.scale).max() ?? main.scale : 1
        guard rect.width * rect.height * scale * scale <= 128_000_000 else {
            throw AgentError("image_too_large", "Capture a smaller region or omit --native.")
        }
        return Plan(rect: rect, scale: scale, window: window, regions: matching.map { $0.rect.intersection(rect) })
    }
}
