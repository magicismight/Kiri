import AppKit
import ImageIO
import UniformTypeIdentifiers

struct AgentError: Error {
    let code: String
    let message: String

    static let codes: [String: Int32] = [
        "service_unavailable": 1, "capture_failed": 1, "render_failed": 1,
        "invalid_arguments": 2, "invalid_region": 2, "invalid_marks": 2, "invalid_image": 2, "invalid_output": 2,
        "image_too_large": 2, "invalid_document": 2, "mark_not_found": 4,
        "permission_required": 3, "agent_disabled": 3, "approval_required": 3,
        "no_display": 4, "window_not_found": 4, "window_changed": 4, "display_not_found": 4,
        "output_exists": 5, "write_failed": 5,
        "stale_revision": 6, "shortcut_unavailable": 6, "nothing_to_undo": 6, "shortcut_busy": 6,
    ]
    var exitCode: Int32 { Self.codes[code] ?? 1 }
    var humanAction: [String: Any]? {
        switch code {
        case "agent_disabled", "approval_required":
            return [
                "kind": "app_access", "key": "agentEnabled", "location": "Kiri → Allow Agent Screenshots",
                "recheck": ["status"],
            ]
        case "permission_required":
            return [
                "kind": "system_permission", "key": "screenCapture",
                "location": "System Settings → Privacy & Security → Screen & System Audio Recording → Kiri",
                "recheck": ["status"],
            ]
        default: return nil
        }
    }
    var data: Data {
        var error: [String: Any] = ["kind": code, "message": message, "exit_code": exitCode]
        error["humanAction"] = humanAction
        return try! JSONSerialization.data(
            withJSONObject: ["ok": false, "error": error] as [String: Any],
            options: [.sortedKeys, .withoutEscapingSlashes])
    }
    init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

@MainActor enum AgentCLI {
    typealias Object = [String: Any]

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

    private static var appBundle: Bundle {
        let file = Bundle.main.executableURL?.resolvingSymlinksInPath()
        let root = file?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return root.flatMap { Bundle(url: $0) } ?? .main
    }

    static var version: String {
        appBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
    static var build: String { appBundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev" }

    static var schema: Object {
        let formats: Object = [
            "--format": ["png", "kiri"], "--output": "New .png file or .kiri directory. Also accepts -o.",
        ]
        let output = [
            "format": "png or kiri", "path": "absolute path", "width": "pixels", "height": "pixels", "marks": "count",
        ]
        let editable = output.merging(["preview": "PNG path for kiri only", "revision": "edit token for kiri only"]) {
            _, new in new
        }
        let document = "Path to a .kiri directory"
        let line: Object = [
            "from": "[x,y]", "to": "[x,y]",
            "optional": ["text", "style", "pattern", "arrowheads", "size", "background"],
        ]
        return [
            "name": "kiri", "version": version, "schemaVersion": 1, "format": "json",
            "commands": [
                "config": [
                    "settings": Setting.allCases.map(\.specification),
                    "operations": [
                        "list", "get KEY", "set KEY VALUE --rev N", "reset KEY --rev N", "undo KEY --rev N",
                    ],
                    "--rev": "Current revision of this setting from config get. Required for every edit.",
                    "result": [
                        "settings": "List of settings for list.",
                        "setting": "Saved choice, source, value, effective value, revision, canUndo and pending steps.",
                        "setting.humanAction": "If blocked, the app or system decision needed for agent capture.",
                        "changed": "Whether the saved choice changed. Edits include action and inputRevision.",
                    ],
                ] as Object,
                "status": [
                    "result": [
                        "version": "string", "build": "string",
                        "screenCapture": "boolean, read-only macOS permission",
                        "agentEnabled": "boolean, Kiri access setting",
                        "agentCaptureReady": "boolean, requires both agentEnabled and screenCapture",
                        "humanAction": "If blocked, kind, key, location and recheck for agent capture.",
                        "shortcut": "string", "shortcutRegistered": "boolean",
                    ]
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
                    "optional": formats.merging(["--native": "flag", "--marks": "array or -"]) { _, v in v },
                    "result": editable.merging(["origin": "[x,y]", "scale": "pixels per point"]) { _, v in v },
                ],
                "annotate": [
                    "input": "PNG path", "required": ["--marks": "array or -"],
                    "optional": formats,
                    "result": editable.merging(["input": "source PNG path"]) { _, v in v },
                ],
                "inspect": [
                    "input": document,
                    "result": [
                        "format": "kiri", "path": "absolute path", "schemaVersion": "document version",
                        "width": "pixels", "height": "pixels", "marks": "ordered array with stable IDs",
                        "revision": "pass this token to edit --rev",
                    ],
                ],
                "edit": [
                    "input": document,
                    "required": ["--rev": "token from inspect", "--output": "new .kiri directory (-o)"],
                    "operations": ["--id ID --patch OBJECT", "--id ID --delete", "--add ARRAY"],
                    "result": editable.merging([
                        "format": "kiri", "input": document, "inputRevision": "previous revision",
                    ]) { _, v in v },
                ],
                "export": [
                    "input": document, "optional": ["--output": "new PNG (-o)"],
                    "result": output.merging(["format": "png", "input": document, "inputRevision": "document revision"])
                    { _, v in v },
                ],
            ] as Object,
            "marks": [
                "rect": ["rect": "[x,y,w,h]"],
                "redact": ["rect": "[x,y,w,h]", "effect": "Opaque black. Share the exported PNG. A .kiri document keeps the original."],
                "mosaic": [
                    "chooseOne": ["points", "rect"], "rect": "[x,y,w,h]", "points": "1–8192 [x,y] pairs",
                    "brush": ["optional": ["width"], "defaultWidth": Mosaic.defaultBrushSize] as Object,
                    "optional": ["blockSize"], "blockSize": Mosaic.sizes,
                    "defaultBlockSize": Mosaic.defaultSize, "effect": "Pixelate. Use redact for sensitive content.",
                ] as Object,
                "line": line, "arrow": line,
                "text": ["at": "[x,y]", "text": "string", "optional": ["size", "border"]],
                "pen": ["points": "[[x,y],...]"],
            ] as Object,
            "options": [
                "id": "Optional unique .kiri mark ID matching [A-Za-z0-9][A-Za-z0-9._-]{0,63}. Generated if omitted.",
                "style": ["straight", "elbow", "curve"],
                "pattern": LinePattern.allCases.map(\.rawValue),
                "arrowheads": Arrowheads.allCases.map(\.rawValue),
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
                "formats": formatHelp,
            ] as Object,
            "errors": AgentError.codes,
        ]
    }

    static func execute(_ arguments: [String]) async throws -> Object {
        var args = arguments[...]
        if args.first == "--json" { args = args.dropFirst() }
        if args.last == "--json" { args = args.dropLast() }
        if let help = try discover(args) { return help }
        let command = args.popFirst() ?? "help"
        let usage = AgentError("invalid_arguments", "Run kiri --help or kiri ACTION --help for usage.")
        switch command {
        case "--version", "version":
            guard args.isEmpty else { throw usage }
            return ["version": version]
        case "status":
            guard args.isEmpty else { throw usage }
            return try await AgentBridge.send(.status).0
        case "config":
            return try await AgentBridge.send(.config(try ConfigRequest.parse(args))).0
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
        case "inspect", "edit", "export": return try await documentCommand(command, args)
        case "capture", "annotate": break
        default: throw usage
        }

        var input: URL?
        if command == "annotate" {
            guard let name = args.popFirst(), !name.hasPrefix("-") else { throw usage }
            input = file(name)
        }
        var output: URL?
        var format: OutputFormat?
        var target: Target?
        var native = false
        var marks: [AgentMark]?
        while let flag = args.popFirst() {
            switch flag {
            case "--output", "-o":
                guard output == nil, let path = args.popFirst(), !path.isEmpty else { throw usage }
                output = file(path)
            case "--format":
                guard format == nil, let value = args.popFirst(), let choice = OutputFormat(rawValue: value) else {
                    throw AgentError("invalid_arguments", "Choose --format png or --format kiri once.")
                }
                format = choice
            case "--marks":
                guard marks == nil, let value = args.popFirst() else { throw usage }
                marks = try AgentMark.parse(jsonArgument(value))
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
        let choice = format ?? (output?.pathExtension.lowercased() == "kiri" ? .kiri : .png)
        let url = try choice.destination(output)
        // Editable documents need the unmarked pixels from the same capture.
        let renderedMarks = choice == .png ? (marks ?? []) : []
        let result: Object
        let png: Data
        if let input {
            (result, png) = try await encode(readPNG(input), marks: renderedMarks, live: false)
        } else {
            let (info, data) = try await AgentBridge.send(
                .capture(target ?? .primary, native: native, marks: renderedMarks))
            guard let data else { throw AgentError("capture_failed", "No image returned.") }
            (result, png) = (info, data)
        }
        var response = result
        if choice == .kiri {
            let document = try KiriDocument(source: png, marks: marks ?? [])
            response.merge(try await document.write(to: url)) { _, new in new }
        } else {
            try writePNG(png, to: url)
            response["path"] = url.path
            response["format"] = choice.rawValue
        }
        if let input { response["input"] = input.path }
        return response
    }

    static func respond(to request: AgentRequest) async throws -> (Object, Data?) {
        switch request {
        case .config(let request):
            if case .edit(.shortcut, _, _) = request, App.shared.preferences?.isRecordingShortcut == true {
                throw AgentError("shortcut_busy", "Finish recording the shortcut in Kiri, then read it again.")
            }
            let result = try App.shared.configuration.respond(to: request)
            if case .edit(let key, _, _) = request { App.shared.preferences?.refresh(key) }
            return (result, nil)
        case .status:
            var result = App.shared.configuration.captureAccess.status
            result["version"] = version
            result["build"] = build
            result["shortcut"] = App.shared.shortcut.name
            result["shortcutRegistered"] = App.shared.hotkey != nil
            return (result, nil)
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

    static func encode(_ source: Display, marks: [AgentMark], live: Bool) async throws -> (Object, Data) {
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

    static func file(_ name: String) -> URL {
        URL(fileURLWithPath: (name as NSString).expandingTildeInPath).standardizedFileURL
    }

    static func jsonArgument(_ value: String) throws -> Data {
        guard value == "-" else { return Data(value.utf8) }
        guard isatty(STDIN_FILENO) == 0 else {
            throw AgentError("invalid_arguments", "Pipe JSON to standard input when using -.")
        }
        return FileHandle.standardInput.readData(ofLength: 1_048_577)
    }

    static func writePNG(_ png: Data, to url: URL) throws {
        do { try png.write(to: url, options: .withoutOverwriting) } catch {
            throw AgentError(
                "write_failed", "Could not create \(url.path). Choose a new path in a writable directory.")
        }
    }

    static func readPNG(_ url: URL) throws -> Display {
        try readPNG(CGImageSourceCreateWithURL(url as CFURL, nil))
    }

    static func readPNG(_ data: Data) throws -> Display {
        try readPNG(CGImageSourceCreateWithData(data as CFData, nil))
    }

    private static func readPNG(_ candidate: CGImageSource?) throws -> Display {
        let invalid = AgentError("invalid_image", "Expected a readable PNG of at most 128 megapixels.")
        guard let source = candidate,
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
        if let blocker = App.shared.configuration.captureAccess.blocker { throw blocker }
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
                    parts.append(try await Display.snapshot(region, scale: scale))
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

    // Opening animations can overshoot the window's final size.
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
