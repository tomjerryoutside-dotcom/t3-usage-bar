import Foundation

private typealias Object = [String: Any]

private func object(_ file: URL) -> Object? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? Object
}

struct CodexCredits {
    let amount: String
    let timestamp: Date

    init?(_ credits: [String: Any], at now: Date) {
        timestamp = now
        if credits["unlimited"] as? Bool == true {
            amount = "不限量"
        } else if let text = credits["balance"] as? String, let value = Double(text), value.isFinite {
            amount = value.formatted(.number.precision(.fractionLength(2))) + " 点"
        } else if credits["hasCredits"] as? Bool == false {
            amount = "0 点"
        } else { return nil }
    }
}

struct CodexUsage {
    let credits: CodexCredits?
    let quota: QuotaSnapshot?

    static func workspace(_ home: URL) -> String? {
        let auth = object(home.appendingPathComponent(".t3/caches/codex.json"))?["auth"] as? Object
        guard auth?["type"] as? String == "chatgpt", auth?["status"] as? String == "authenticated",
              let id = auth?["workspaceId"] as? String, !id.isEmpty
        else { return nil }
        return id
    }

    // The weekly window may occupy either slot. A five-hour limit is never a weekly reading.
    static func parse(_ result: [String: Any], workspace: String, now: Date) -> Self? {
        guard !workspace.isEmpty, result["accountId"] as? String == workspace else { return nil }
        let byID = result["rateLimitsByLimitId"] as? Object
        let primary = result["rateLimits"] as? Object
        guard let limits = byID?["codex"] as? Object ?? primary,
              (limits["limitId"] as? String ?? "codex") == "codex" else { return nil }
        let balance = limits["credits"] as? Object ?? primary?["credits"] as? Object
        let credits = balance.flatMap { CodexCredits($0, at: now) }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for id in ["primary", "secondary"] {
            guard let window = limits[id] as? Object, window["windowDurationMins"] as? Int == 10080,
                  let used = window["usedPercent"] as? NSNumber, CFGetTypeID(used) != CFBooleanGetTypeID(),
                  (0...100).contains(used.doubleValue) else { continue }
            var reset: String?
            if let raw = window["resetsAt"], !(raw is NSNull) {
                guard let seconds = raw as? Int, (1...253402300799).contains(seconds),
                      CFGetTypeID(raw as CFTypeRef) != CFBooleanGetTypeID() else { continue }
                reset = formatter.string(from: Date(timeIntervalSince1970: Double(seconds)))
            }
            let weekly = Quota(id: id, kind: "weekly", label: "Weekly", usedPercent: used.doubleValue,
                               resetsAt: reset, approximateReset: nil)
            let quota = QuotaSnapshot(checkedAt: formatter.string(from: now), windows: [weekly], source: "Codex 直读")
            return Self(credits: credits, quota: quota)
        }
        return credits.map { Self(credits: $0, quota: nil) }
    }

    // Never let a pre-reset read postpone the first post-reset query by five minutes.
    static func nextRefresh(after attempt: Date, reset: Date?) -> Date {
        let regular = attempt + 300
        guard let reset else { return regular }
        let due = reset + 1.5
        return due > attempt ? min(regular, due) : attempt + 60
    }

    static func executable(_ home: URL) -> URL? {
        let fm = FileManager.default
        let settings = object(home.appendingPathComponent(".t3/userdata/settings.json"))
        let instances = settings?["providerInstances"] as? Object
        let codex = instances?["codex"] as? Object
        let config = codex?["config"] as? Object
        let configured = config?["binaryPath"] as? String
        let candidates = [
            configured,
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex"
        ]
        guard let path = candidates.compactMap({ $0 }).first(where: { $0.hasPrefix("/") && fm.isExecutableFile(atPath: $0) })
        else { return nil }
        return URL(fileURLWithPath: path)
    }

    // Use the signed-in CLI's read-only account RPC. Do not start a model turn or open auth.json.
    static func read(workspace: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Self? {
        guard let binary = executable(home) else { return nil }
        let cli = Process(), input = Pipe(), output = Pipe()
        cli.executableURL = binary
        cli.arguments = ["app-server", "--stdio"]
        cli.environment = ["HOME": home.path, "CODEX_HOME": home.appendingPathComponent(".codex").path,
                           "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"]
        cli.standardInput = input
        cli.standardOutput = output
        cli.standardError = FileHandle.nullDevice
        guard (try? cli.run()) != nil else { return nil }
        let timeout = DispatchWorkItem { if cli.isRunning { cli.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        defer {
            timeout.cancel()
            try? input.fileHandleForWriting.close()
            if cli.isRunning { cli.terminate() }
        }
        let requests = """
        {"jsonrpc":"2.0","id":0,"method":"initialize","params":{"clientInfo":{"name":"t3_usage_bar","version":"1.0.0"}}}
        {"jsonrpc":"2.0","method":"initialized","params":{}}
        {"jsonrpc":"2.0","id":1,"method":"account/rateLimits/read","params":{}}

        """
        do { try input.fileHandleForWriting.write(contentsOf: Data(requests.utf8)) }
        catch { return nil }
        var buffer = Data()
        while buffer.count < 1_048_576 {
            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 10) {
                let line = buffer[..<newline]
                buffer.removeSubrange(...newline)
                guard let response = try? JSONSerialization.jsonObject(with: line) as? Object,
                      response["id"] as? Int == 1 else { continue }
                guard let result = response["result"] as? Object else { return nil }
                return parse(result, workspace: workspace, now: Date())
            }
        }
        return nil
    }
}

struct Grant: Codable, Equatable {
    let balance: Double
    let checkedAt: Date
    let expiresAt: Date
    let amount: Double?
    let source: String?

    var dollars: String { String(format: "$%.2f", balance) }
    var checked: String { checkedAt.formatted(.dateTime.month(.defaultDigits).day().hour().minute()) }
    var expiryLabel: String { (balance == 0 ? "已用完 · " : "") + expiry + " 到期" }
    var expiry: String { expiresAt.formatted(.dateTime.month(.defaultDigits).day()) }

    private static func file(_ home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/T3 Usage Bar/api-grant.json")
    }

    static func load(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Self? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: file(home)), let grant = try? decoder.decode(Self.self, from: data),
              grant.balance.isFinite, grant.balance >= 0, grant.checkedAt < grant.expiresAt else { return nil }
        return grant
    }

    func save(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let url = Self.file(home)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

// Only the visible balance of the matching grant is accepted. Costs, spend limits,
// original amounts and nonzero inactive balances are never accepted.
enum OpenAIBilling {
    private struct Target: Codable {
        let projectDigest: String
        let amount: Double
    }

    private struct Result: Decodable {
        let spaceID: String?
        let status: String
        let balance: Double?
        let expiry: String?
    }

    enum Issue: String, LocalizedError {
        case unavailable = "账单未更新"
        case identity = "请核对项目"
        case login = "请在 ego 登录"
        case missing = "未匹配到本期赠额"
        case busy = "账单窗口占用中"
        case cache = "无法保存读数"
        var errorDescription: String? { rawValue }
    }

    // Pass the bundled, signed reader on stdin. No browser session or key is
    // copied into the app. Only a small numeric receipt crosses the boundary.
    private static func run(_ source: String, home: URL) throws -> Data {
        let tool = home.appendingPathComponent(".local/bin/ego-browser")
        let job = Process(), input = Pipe(), output = Pipe()
        job.executableURL = tool
        job.arguments = ["nodejs"]
        job.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                           "TMPDIR": FileManager.default.temporaryDirectory.path]
        job.standardInput = input
        job.standardOutput = output
        job.standardError = output // ego-browser routes console.log to stderr on macOS.
        do { try job.run() } catch { throw Issue.unavailable }
        let deadline = DispatchWorkItem { if job.isRunning { job.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 35, execute: deadline)
        defer { deadline.cancel() }
        let writer = input.fileHandleForWriting
        do {
            try writer.write(contentsOf: Data(source.utf8))
            try writer.close()
        } catch {
            try? writer.close()
            if job.isRunning { job.terminate() }
            throw Issue.unavailable
        }
        let response = output.fileHandleForReading.readDataToEndOfFile()
        job.waitUntilExit()
        guard job.terminationStatus == 0 else { throw Issue.unavailable }
        return response
    }

    private static func configFile(_ home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/T3 Usage Bar/openai-billing.json")
    }

    static func isConfigured(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        FileManager.default.fileExists(atPath: configFile(home).path)
    }

    static func read(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> Grant {
        let config = configFile(home)
        guard let data = try? Data(contentsOf: config),
              let target = try? JSONDecoder().decode(Target.self, from: data),
              target.projectDigest.count == 64, target.projectDigest.allSatisfy({ $0.isHexDigit }),
              target.amount > 0, target.amount.isFinite else { throw Issue.identity }
        // Cover the read, separate finish round and cache write with one process lock.
        let lock = config.deletingLastPathComponent().appendingPathComponent("openai-billing.lock")
        let fd = open(lock.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Issue.unavailable }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Issue.busy }

        guard let js = Bundle.main.url(forResource: "ReadOpenAIBill", withExtension: "js"),
              let reader = try? String(contentsOf: js, encoding: .utf8) else { throw Issue.unavailable }
        let settings = String(decoding: try JSONEncoder().encode(target), as: UTF8.self)
        let script = "const mode='read',expected=" + settings + ";\n" + reader
        let raw = try run(script, home: home)
        let prefix = "T3BILL "
        guard let line = String(decoding: raw, as: UTF8.self).split(separator: "\n").first(where: { $0.hasPrefix(prefix) }),
              let receipt = try? JSONDecoder().decode(Result.self, from: Data(line.dropFirst(prefix.count).utf8))
        else { throw Issue.unavailable }
        if let spaceID = receipt.spaceID, let id = Int(spaceID) {
            _ = try? run("const mode='finish',spaceID='" + String(id) + "';\n" + reader, home: home)
        }
        switch receipt.status {
        case "login": throw Issue.login
        case "identity": throw Issue.identity
        case "noGrant": throw Issue.missing
        case "busy": throw Issue.busy
        case "ok": break
        default: throw Issue.unavailable
        }
        let now = Date()
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        guard let balance = receipt.balance, balance.isFinite, (0...target.amount).contains(balance),
              let expiry = receipt.expiry, let date = day.date(from: expiry),
              let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: date)
        else { throw Issue.unavailable }
        // The page gives a date. Preserve a previously verified exact expiry within that day.
        let previous = Grant.load(home: home)
        let expires = previous.map { day.string(from: $0.expiresAt) == expiry ? $0.expiresAt : nextDay.addingTimeInterval(-1) }
            ?? nextDay.addingTimeInterval(-1)
        guard expires > now else { throw Issue.missing }
        let value = Grant(balance: balance, checkedAt: now, expiresAt: expires,
                          amount: target.amount, source: "OpenAI Credit grants")
        do { try value.save(home: home) } catch { throw Issue.cache }
        return value
    }
}
