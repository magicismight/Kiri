import Foundation

extension Smoke {
    @MainActor static func exerciseDiscovery() throws {
        let root = try AgentCLI.discover(["--help"])!
        let actions = root["actions"] as! [String: String]
        let commands = AgentCLI.schema["commands"] as! AgentCLI.Object
        precondition(Set(actions.keys) == Set(commands.keys))
        precondition(root["examples"] == nil && root["inputs"] == nil)
        for name in actions.keys {
            let detailed = try AgentCLI.discover([name, "--help"])!
            let example = detailed["example"] as! [String]
            precondition(example.first == name && detailed["action"] as? String == name)
            precondition(detailed["result"] != nil && detailed["effects"] != nil)
            precondition(detailed["actions"] == nil)
            let live = name == "capture" || name == "windows"
            precondition((detailed["requires"] as? [String])?.isEmpty == !live)
            precondition(JSONSerialization.isValidJSONObject(detailed))
            for query in [["help", name], ["schema", name], [name, "-h"], [name, "--schema"]] {
                let data = try AgentCLI.discover(query[...])!
                precondition(NSDictionary(dictionary: data).isEqual(to: detailed))
            }
        }
        let topics = try AgentCLI.discover(["help", "marks"])!["types"] as! [String]
        for type in topics {
            let leaf = try AgentCLI.discover(["help", "marks", type])!
            let options = leaf["options"] as! AgentCLI.Object
            if type == "line" || type == "arrow" {
                precondition(options["pattern"] as? [String] == LinePattern.allCases.map(\.rawValue))
                precondition(options["arrowheads"] as? [String] == Arrowheads.allCases.map(\.rawValue))
            } else {
                precondition(options["pattern"] == nil && options["arrowheads"] == nil)
            }
            let sample = try JSONSerialization.data(withJSONObject: leaf["example"]!)
            let marks = try AgentMark.parse(sample)
            precondition(marks.count == 1 && marks.first?.type == type)
            _ = try marks[0].mark(in: CGRect(x: 0, y: 0, width: 400, height: 220), index: 0)
        }
        do {
            _ = try AgentCLI.discover(["help", "missing"])
            preconditionFailure("Unknown topic was accepted")
        } catch let error as AgentError {
            precondition(error.code == "invalid_arguments")
        }
        print("Passed progressive help for five actions and five annotation types")
    }
}
