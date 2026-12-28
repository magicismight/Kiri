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
        let page = URL(string: "https://github.com/magicismight/Kiri/releases/tag/v1.10")!
        for status in [200, 403, 404, 429, 500, nil] {
            let checker = UpdateChecker(installed: "1.10") { request in
                guard let status else { throw URLError(.notConnectedToInternet) }
                return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            let row = UpdateRow(checker: checker, open: { _ in preconditionFailure() })
            let button = row.button
            precondition(row.state == .idle && button.isEnabled)
            precondition(button.sendAction(button.action, to: button.target))
            precondition(row.state == .checking && button.isHidden)
            let pending = row.task
            _ = button.sendAction(button.action, to: button.target)
            precondition(row.task == pending)
            await pending?.value
            let expected = UpdateRow.State.checked(status == 200 ? .current : .failed)
            precondition(row.state == expected && button.isHidden)
            row.localize()
            _ = button.sendAction(button.action, to: button.target)
            precondition(row.state == expected && row.task == nil && button.isHidden)
        }
        let checker = UpdateChecker(installed: "1.9") { request in
            precondition(request.url?.absoluteString == "https://api.github.com/repos/magicismight/Kiri/releases/latest")
            precondition(request.httpMethod == "GET" && request.httpBody == nil)
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        var opened: URL?
        let row = UpdateRow(checker: checker, open: { opened = $0 })
        let button = row.button
        precondition(button.sendAction(button.action, to: button.target))
        await row.task?.value
        row.localize()
        precondition(row.state == .checked(.available(version: "1.10", page: page)) && opened == nil)
        precondition(!button.isHidden && button.accessibilityIdentifier() == "kiri.updates.release")
        precondition(button.sendAction(button.action, to: button.target))
        precondition(opened == page && row.task == nil)
        print("Passed one check per launch, network errors and manual release navigation")
    }
}
