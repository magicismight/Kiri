import AppKit

extension Smoke {
    private static func release(_ tag: String, draft: Bool = false, prerelease: Bool = false) -> Data {
        Data("""
            {"tag_name":"\(tag)","draft":\(draft),"prerelease":\(prerelease),
             "html_url":"https://example.com/other","name":"999.0"}
            """.utf8)
    }

    static func exerciseReleases() {
        let checker = UpdateChecker(installed: "1.9")
        for tag in ["v1.7", "v1.9.0", "1.9", "1.8.99", "v1"] {
            precondition(checker.result(for: release(tag)) == .current, tag)
        }
        for (tag, version) in [("v1.10", "1.10"), ("1.9.1", "1.9.1"), ("V2.0", "2.0")] {
            let url = URL(string: "https://github.com/magicismight/Kiri/releases/tag/\(tag)")!
            precondition(checker.result(for: release(tag)) == .available(version: version, page: url))
        }
        for tag in ["", "v", "v2.0-beta", "2.0.0.1", "v2..1", "v2.", "v2.+1", "v２", "v2/../3", "v2.3?x",
                    "v2." + String(repeating: "0", count: 80)] {
            precondition(checker.result(for: release(tag)) == .failed, tag)
        }
        precondition(checker.result(for: release("v2", draft: true)) == .failed)
        precondition(checker.result(for: release("v2", prerelease: true)) == .failed)
        precondition(checker.result(for: Data()) == .failed)
        precondition(checker.result(for: Data("{}".utf8)) == .failed)
        precondition(UpdateChecker(installed: "dev").result(for: release("v2")) == .failed)
        print("Passed release metadata, version ordering and release links")
    }

    @MainActor static func exerciseUpdateChecks() async {
        let data = release("v1.10")
        for status in [404, 500] {
            let checker = UpdateChecker(installed: "1.9") { request in
                let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
                return (data, response)
            }
            let result = await checker.check()
            precondition(result == .failed)
        }
        let reset = Int(Date().timeIntervalSince1970) + 3600
        let limited = UpdateChecker(installed: "1.9") { request in
            let fields = ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": String(reset)]
            return (data, HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: fields)!)
        }
        var fallback: URL?
        let limitedRow = UpdateRow(checker: limited, open: { fallback = $0 })
        let action = limitedRow.button
        precondition(action.sendAction(action.action, to: action.target))
        await limitedRow.task?.value
        limitedRow.prepareForDisplay()
        precondition(limitedRow.state == .checked(.rateLimited(until: Date(timeIntervalSince1970: Double(reset)))))
        precondition(fallback == nil && action.sendAction(action.action, to: action.target))
        precondition(fallback?.absoluteString == "https://github.com/magicismight/Kiri/releases/latest")
        limitedRow.state = .checked(.rateLimited(until: .distantPast))
        limitedRow.prepareForDisplay()
        precondition(limitedRow.state == .idle)
        let throttled = UpdateChecker(installed: "1.9") { request in
            let fields = ["Retry-After": "120"]
            return (data, HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: fields)!)
        }
        let start = Date()
        guard case .rateLimited(let until) = await throttled.check() else { preconditionFailure() }
        precondition(until >= start.addingTimeInterval(120) && until <= Date().addingTimeInterval(120))
        actor Requests {
            var count = 0
            func fetch(_ request: URLRequest, data: Data) throws -> (Data, URLResponse) {
                count += 1
                precondition(request.url?.absoluteString == "https://api.github.com/repos/magicismight/Kiri/releases/latest")
                precondition(request.httpMethod == "GET" && request.httpBody == nil)
                precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
                if count == 1 { throw URLError(.notConnectedToInternet) }
                return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let requests = Requests()
        let checker = UpdateChecker(installed: "1.9") { try await requests.fetch($0, data: data) }
        var opened: URL?
        let row = UpdateRow(checker: checker, open: { opened = $0 })
        let button = row.button
        precondition(row.task == nil && row.state == .idle && button.isEnabled)
        precondition(button.sendAction(button.action, to: button.target))
        precondition(row.state == .checking && !button.isEnabled)
        _ = button.sendAction(button.action, to: button.target)
        await row.task?.value
        precondition(row.state == .checked(.failed) && button.isEnabled)
        precondition(button.sendAction(button.action, to: button.target))
        row.localize()
        await row.task?.value
        let page = URL(string: "https://github.com/magicismight/Kiri/releases/tag/v1.10")!
        precondition(row.state == .checked(.available(version: "1.10", page: page)) && opened == nil)
        precondition(button.accessibilityIdentifier() == "kiri.updates.release")
        precondition(button.sendAction(button.action, to: button.target))
        let count = await requests.count
        precondition(opened == page && row.task == nil && count == 2)
        row.prepareForDisplay()
        precondition(row.state == .idle && button.accessibilityIdentifier() == "kiri.updates.check")
        print("Passed update requests, retry, concurrent clicks and manual release navigation")
    }
}
