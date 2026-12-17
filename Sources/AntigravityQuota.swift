import Foundation

enum AntigravityQuota {
    private struct Settings: Decodable {
        struct Source: Decodable {
            let enabled: Bool?
            let kind: String
            let url: URL?

            var localQuotaURL: URL? {
                guard enabled != false, kind == "http", let url,
                      url.scheme == "http", url.host == "127.0.0.1", url.port != nil,
                      url.path == "/antigravity", url.user == nil, url.password == nil,
                      url.query == nil, url.fragment == nil else { return nil }
                return url
            }
        }

        let usageLimitSources: [String: Source]?
    }

    private struct Response: Decodable {
        struct Account: Decodable {
            let label: String
            let providerInstanceId: String
            let windows: [Quota]
        }

        let version: Int
        let accounts: [Account]
    }

    private final class LocalOnly: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let relevantWindows = ["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"]
    private static let planLabels = [
        "Google AI Plus": "Google AI Plus",
        "Google AI Pro": "Google AI Pro",
        "Google AI Ultra 5x": "Google AI Ultra 5×",
        "Google AI Ultra 20x": "Google AI Ultra 20×"
    ]

    static func read(home: URL = FileManager.default.homeDirectoryForCurrentUser) async throws -> QuotaSnapshot? {
        let path = home.appendingPathComponent(".t3/userdata/settings.json")
        if let data = try? Data(contentsOf: path),
           let settings = try? JSONDecoder().decode(Settings.self, from: data),
           let url = settings.usageLimitSources?.values.compactMap(\.localQuotaURL).first {
            return try await readHTTP(url)
        }
        return try await Task.detached(priority: .utility) { try readCLI(home) }.value
    }

    private static func readHTTP(_ url: URL) async throws -> QuotaSnapshot {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0]
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 9
        let session = URLSession(configuration: configuration, delegate: LocalOnly(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (body, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }

        let receipt = try JSONDecoder().decode(Response.self, from: body)
        guard receipt.version == 1,
              let account = receipt.accounts.first(where: { $0.providerInstanceId == "antigravity" }) else {
            throw URLError(.cannotParseResponse)
        }
        let windows = relevantWindows.compactMap { id in account.windows.first { $0.id == id } }
        guard !windows.isEmpty else { throw URLError(.cannotParseResponse) }
        let plan = http.value(forHTTPHeaderField: "X-Antigravity-Plan").flatMap { planLabels[$0] }
        if let range = account.label.range(of: "上次读取") {
            return QuotaSnapshot(
                checkedAt: nil, windows: windows, source: String(account.label[range.lowerBound...]), plan: plan
            )
        }
        return QuotaSnapshot(
            checkedAt: ISO8601DateFormatter().string(from: Date()), windows: windows, source: "自动同步", plan: plan
        )
    }

    private static func readCLI(_ home: URL) throws -> QuotaSnapshot? {
        let fm = FileManager.default
        let t3 = home.appendingPathComponent(".t3")
        let cacheURL = t3.appendingPathComponent("caches/antigravity.json")
        guard let data = try? Data(contentsOf: cacheURL),
              let cache = try? JSONDecoder().decode(ProviderCache.self, from: data),
              cache.auth?.status == "authenticated",
              ["oauth-personal", "oauth-business"].contains(cache.auth?.type ?? "") else { return nil }

        struct Probe: Decodable { let executablePath: String }
        let probeURL = t3.appendingPathComponent("tools/antigravity-local-probe.json")
        let probe = try? JSONDecoder().decode(Probe.self, from: Data(contentsOf: probeURL))
        let paths = [probe?.executablePath, "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
        let token = t3.appendingPathComponent("userdata/providers/antigravity/ac0a3dfd6dddb20962cecff6ee5fe65e19d3923be20e52c5ab52ff877f7e4c32/antigravity-acp/antigravity-oauth-token")
        guard let path = paths.compactMap({ $0 }).first(where: { $0.hasPrefix("/") && fm.isExecutableFile(atPath: $0) }),
              (try? token.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }

        let temp = fm.temporaryDirectory.appendingPathComponent("t3-usage-agy-" + UUID().uuidString)
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: permissions)
        defer { try? fm.removeItem(at: temp) }
        let folder = temp.appendingPathComponent(".gemini/antigravity-cli")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: permissions)
        let copy = folder.appendingPathComponent(token.lastPathComponent)
        try fm.copyItem(at: token, to: copy)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)

        let job = Process(), output = Pipe()
        job.executableURL = URL(fileURLWithPath: path)
        job.arguments = ["usage", "--json"]
        job.currentDirectoryURL = temp
        job.environment = [
            "HOME": temp.path, "USERPROFILE": temp.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "SSH_CONNECTION": "127.0.0.1 0 127.0.0.1 0",
            "AGY_ACP_FORCE_FILE_STORAGE": "1", "AGY_CLI_FORCE_FILE_TOKEN_STORAGE": "true",
            "AGY_CLI_DISABLE_AUTO_UPDATE": "true"
        ]
        job.standardInput = FileHandle.nullDevice
        job.standardOutput = output
        job.standardError = FileHandle.nullDevice
        try job.run()
        let timeout = DispatchWorkItem {
            if job.isRunning { kill(job.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: timeout)
        let stdout = output.fileHandleForReading.readDataToEndOfFile()
        job.waitUntilExit()
        timeout.cancel()
        guard job.terminationStatus == 0 else { throw URLError(.badServerResponse) }
        return try parseCLI(stdout, plan: cache.usageLimits?.plan)
    }

    static func parseCLI(_ stdout: Data, plan: String?) throws -> QuotaSnapshot {
        typealias Object = [String: Any]
        guard let receipt = try JSONSerialization.jsonObject(with: stdout) as? Object,
              receipt["status"] as? String == "SUCCESS",
              let command = receipt["command"] as? Object, let data = command["data"] as? Object,
              let groups = data["groups"] as? [Object] else { throw URLError(.cannotParseResponse) }
        var windows: [String: Quota] = [:]
        for group in groups {
            for bucket in group["buckets"] as? [Object] ?? [] {
                guard let id = bucket["id"] as? String, relevantWindows.contains(id),
                      let fraction = bucket["remaining_fraction"] as? NSNumber,
                      CFGetTypeID(fraction) != CFBooleanGetTypeID(), fraction.doubleValue.isFinite else { continue }
                let kind: String, label: String
                switch bucket["window"] as? String {
                case "5h": (kind, label) = ("session", "5-hour")
                case "weekly": (kind, label) = ("weekly", "Weekly")
                default: (kind, label) = ("other", id)
                }
                let reset = bucket["reset_time"] as? String
                windows[id] = Quota(id: id, kind: kind, label: label,
                                    usedPercent: max(0, min(100, (1 - fraction.doubleValue) * 100)),
                                    resetsAt: parsedDate(reset) == nil ? nil : reset, approximateReset: nil)
            }
        }
        let ordered = relevantWindows.compactMap { windows[$0] }
        guard !ordered.isEmpty else { throw URLError(.cannotParseResponse) }
        return QuotaSnapshot(checkedAt: ISO8601DateFormatter().string(from: Date()),
                             windows: ordered, source: "自动同步", plan: plan)
    }
}
