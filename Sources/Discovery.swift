import Foundation

extension AgentCLI {
    // Help is entirely local. Resolve it before opening files, consuming stdin or contacting the capture agent.
    private static let actions = [
        "status": "Check the running build, screen access, agent settings and shortcut.",
        "displays": "List display IDs, bounds and scales.",
        "windows": "Find a window by app name.",
        "capture": "Capture a window or region.",
        "annotate": "Add marks to a PNG.",
    ]

    static func discover(_ args: ArraySlice<String>) throws -> Object? {
        let flags = ["--help", "-h", "--schema"]
        guard let first = args.first else { return index }
        if first == "schema" || first == "--schema" {
            if args.count == 1 { return schema }
            return try topic(Array(args.dropFirst()))
        }
        if first == "help" || first == "--help" || first == "-h" {
            return try topic(Array(args.dropFirst()))
        }
        guard args.contains(where: flags.contains) else { return nil }
        return try topic([first])
    }

    private static var index: Object {
        [
            "name": "kiri", "version": version, "actions": actions,
            "help": "kiri ACTION --help --json", "schema": "kiri schema",
        ]
    }

    private static func topic(_ words: [String]) throws -> Object {
        guard let name = words.first else { return index }
        if name == "marks" { return try markHelp(Array(words.dropFirst())) }
        guard words.count == 1, let summary = actions[name],
            let commands = schema["commands"] as? Object, var inputs = commands[name] as? Object,
            let result = inputs.removeValue(forKey: "result")
        else { throw AgentError("invalid_arguments", "Unknown action. Run kiri --help --json.") }

        let live = name == "windows" || name == "capture"
        var response: Object = [
            "action": name, "summary": summary, "inputs": inputs, "result": result,
            "requires": live ? ["agentEnabled", "screenCapture"] : [String](),
            "usage": "kiri \(name)", "example": [name],
        ]
        if live { response["check"] = ["status"] }
        switch name {
        case "status":
            response["effects"] = ["Reads permission state without prompting."]
        case "displays":
            response["effects"] = ["Reads display geometry in global points."]
        case "windows":
            response["usage"] = "kiri windows [--app NAME]"
            response["effects"] = ["Reads matching window titles and bounds."]
            response["example"] = ["windows", "--app", "Safari"]
        case "capture", "annotate":
            if name == "capture" {
                response["usage"] =
                    "kiri capture [--front | --window ID | --display ID | --region X,Y,W,H | --all] [--native] [--marks JSON] [-o NEW.png]"
                response["example"] = ["capture", "--window", "ID", "-o", "original.png"]
                response["effects"] = [
                    "Reads screen pixels. Omitting the target captures the primary display.", "Creates a new PNG.",
                ]
                response["coordinates"] =
                    "Global points from the primary display’s top left. One pixel per point unless --native. Marks use output pixels."
                response["related"] = ["windows", "displays"]
            } else {
                response["usage"] = "kiri annotate FILE.png --marks JSON [-o NEW.png]"
                response["example"] = [
                    "annotate", "original.png", "--marks",
                    #"[{"type":"rect","rect":[80,90,140,44]}]"#, "-o", "review.png",
                ]
                response["effects"] = ["Reads a PNG.", "Creates a new PNG."]
                response["coordinates"] = "Original PNG pixels from the top left. X increases right, Y down."
            }
            response["output"] =
                "Use -o or --output for a new file. Default is a private temporary file. Never overwrites."
            response["marks"] = "A JSON array or - for stdin. Run kiri help marks for types."
        default: throw AgentError("invalid_arguments", "Unknown action.")
        }
        return response
    }

    private static func markHelp(_ words: [String]) throws -> Object {
        let examples: [String: Object] = [
            "rect": ["type": "rect", "rect": [80, 90, 140, 44]],
            "arrow": ["type": "arrow", "from": [260, 160], "to": [140, 100], "text": "Save"],
            "line": ["type": "line", "from": [40, 130], "to": [140, 130]],
            "text": ["type": "text", "at": [20, 10], "text": "Step 1"],
            "pen": ["type": "pen", "points": [[12, 12], [20, 20], [30, 16]]],
        ]
        guard let type = words.first else {
            return [
                "types": examples.keys.sorted(), "help": "kiri help marks TYPE",
                "format": "Array of up to 512 marks, 1 MiB total. Use --marks - for stdin.",
                "coordinates": "Output pixels from the top left, right and down.",
            ]
        }
        guard words.count == 1, let example = examples[type], let marks = schema["marks"] as? Object,
            let fields = marks[type], var options = schema["options"] as? Object
        else { throw AgentError("invalid_arguments", "Unknown mark. Run kiri help marks.") }
        if type != "arrow" && type != "line" {
            for key in ["style", "pattern", "arrowheads"] { options.removeValue(forKey: key) }
        }
        if type == "rect" || type == "pen" { options.removeValue(forKey: "size") }
        if type == "pen" { options["points"] = [2, 8192] }
        if type == "text" || type == "arrow" || type == "line" { options["maxTextLength"] = 2048 }
        return ["type": type, "fields": fields, "options": options, "example": [example]]
    }
}
