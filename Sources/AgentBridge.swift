import Foundation
import Security

// No paths, file reads, CLI arguments or synthetic input cross the XPC boundary.
enum AgentRequest: Codable, Sendable {
    case status
    case config(ConfigRequest)
    case windows(String?)
    case capture(AgentCLI.Target, native: Bool, marks: [AgentMark])
}

@objc private protocol KiriCaptureService {
    func perform(_ data: Data, reply: @escaping @Sendable (Data, Data?) -> Void)
}

final class AgentBridge: NSObject, NSXPCListenerDelegate, KiriCaptureService {
    private static let name = "io.github.magicismight.Kiri.capture"
    private let listener = NSXPCListener(machServiceName: name)
    private static let unavailable = AgentError(
        "service_unavailable", "Cannot reach Kiri. Check the login agent and whether this session allows local XPC connections.")

    // Both ends are the same signed executable. Fail closed if there is no requirement.
    private static func requirement() -> String? {
        var code: SecCode?
        var binary: SecStaticCode?
        var requirement: SecRequirement?
        var text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &binary) == errSecSuccess, let binary,
            SecCodeCopyDesignatedRequirement(binary, [], &requirement) == errSecSuccess, let requirement,
            SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text
        else { return nil }
        return text as String
    }

    override init() {
        super.init()
        guard let rule = Self.requirement() else { return }
        listener.setConnectionCodeSigningRequirement(rule)
        listener.delegate = self
        listener.activate()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == geteuid() else { return false }
        connection.exportedInterface = NSXPCInterface(with: KiriCaptureService.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func perform(_ data: Data, reply: @escaping @Sendable (Data, Data?) -> Void) {
        Task { @MainActor in
            do {
                let request = try JSONDecoder().decode(AgentRequest.self, from: data)
                let (metadata, image) = try await AgentCLI.respond(to: request)
                reply(try JSONSerialization.data(withJSONObject: metadata), image)
            } catch {
                let failure = error as? AgentError ?? AgentError("capture_failed", error.localizedDescription)
                reply(failure.data, nil)
            }
        }
    }

    @MainActor static func send(_ request: AgentRequest, serviceName: String = name) async throws -> (AgentCLI.Object, Data?) {
        guard let rule = requirement() else { throw unavailable }
        let connection = NSXPCConnection(machServiceName: serviceName)
        connection.setCodeSigningRequirement(rule)
        connection.remoteObjectInterface = NSXPCInterface(with: KiriCaptureService.self)
        connection.resume()
        defer { connection.invalidate() }
        let payload = try JSONEncoder().encode(request)
        let timeout = Task {
            try await Task.sleep(for: .seconds(20))
            connection.invalidate()
        }
        defer { timeout.cancel() }
        let (metadata, png): (Data, Data?) = try await withCheckedThrowingContinuation { continuation in
            // XPC delivers errors on its own queue. Do not inherit the caller's main actor.
            let proxy =
                connection.remoteObjectProxyWithErrorHandler { @Sendable _ in
                    continuation.resume(throwing: unavailable)
                } as! KiriCaptureService
            proxy.perform(payload) { meta, image in continuation.resume(returning: (meta, image)) }
        }
        guard let object = try JSONSerialization.jsonObject(with: metadata) as? AgentCLI.Object else {
            throw unavailable
        }
        if let error = object["error"] as? [String: Any], let code = error["kind"] as? String,
            let message = error["message"] as? String
        {
            throw AgentError(code, message)
        }
        return (object, png)
    }
}
