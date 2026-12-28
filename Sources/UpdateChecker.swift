import Foundation

struct UpdateChecker: Sendable {
    enum Result: Equatable, Sendable {
        case current
        case available(version: String, page: URL)
        case rateLimited(until: Date)
        case failed
    }

    private struct Release: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
    }

    private static let releases = URL(string: "https://github.com/magicismight/Kiri/releases")!
    static let latestPage = releases.appending(path: "latest")

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config)
    }()

    var installed = AppVersion.current
    var fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await session.data(for: $0) }

    func check() async -> Result {
        let url = URL(string: "https://api.github.com/repos/magicismight/Kiri/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("Kiri", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        guard let (data, response) = try? await fetch(request), let http = response as? HTTPURLResponse else {
            return .failed
        }
        if http.statusCode == 403 || http.statusCode == 429 {
            if let delay = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init), delay > 0 {
                return .rateLimited(until: Date().addingTimeInterval(Double(delay)))
            }
            if http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0",
                let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Int.init)
            {
                return .rateLimited(until: Date(timeIntervalSince1970: Double(reset)))
            }
            return .rateLimited(until: Date().addingTimeInterval(60))
        }
        guard http.statusCode == 200 else { return .failed }
        return result(for: data)
    }

    func result(for data: Data) -> Result {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let release = try? decoder.decode(Release.self, from: data), !release.draft, !release.prerelease else {
            return .failed
        }
        let tag = release.tagName
        let version = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        guard let local = Self.components(installed), let remote = Self.components(version) else { return .failed }
        guard local.lexicographicallyPrecedes(remote) else { return .current }
        let page = Self.releases.appending(path: "tag").appending(component: tag)
        return .available(version: version, page: page)
    }

    private static func components(_ version: String) -> [Int]? {
        guard version.utf8.count <= 32 else { return nil }
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var numbers = [0, 0, 0]
        for (index, part) in parts.enumerated() {
            guard part.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(part) else { return nil }
            numbers[index] = number
        }
        return numbers
    }
}
