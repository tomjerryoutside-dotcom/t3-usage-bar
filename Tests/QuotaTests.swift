import Foundation
@testable import UsageBar

// Link against Sources/*.swift built with -emit-library -emit-module -enable-testing -module-name UsageBar.
let fixture = """
{"status":"SUCCESS","command":{"data":{"groups":[
  {"buckets":[
    {"id":"3p-weekly","window":"weekly","remaining_fraction":1.1},
    {"id":"3p-5h","window":"5h","remaining_fraction":-0.1,"reset_time":"invalid"}
  ]},
  {"buckets":[
    {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.5,"reset_time":"2026-12-17T12:01:05Z"},
    {"id":"gemini-5h","window":"5h","remaining_fraction":0.75,"reset_time":"2026-12-17T12:00:05Z"},
    {"id":"gemini-5h","window":"5h","remaining_fraction":false},
    {"id":"unknown","window":"5h","remaining_fraction":1}
  ]}
]}}}
"""
let parsed = try AntigravityQuota.parseCLI(Data(fixture.utf8), plan: "Pro")
assert(parsed.windows.map(\.id) == ["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"])
assert(parsed.windows.map(\.usedPercent) == [25, 50, 100, 0])
assert(parsed.windows.map(\.kind) == ["session", "weekly", "session", "weekly"])
assert(parsed.windows[2].resetsAt == nil && parsed.plan == "Pro")
assert((try? AntigravityQuota.parseCLI(Data(fixture.replacingOccurrences(of: "SUCCESS", with: "ERROR").utf8), plan: nil)) == nil)

let now = parsedDate("2026-12-17T12:00:00Z")!
func sample(_ checked: String?, plan: String? = nil) -> QuotaSnapshot {
    QuotaSnapshot(checkedAt: checked, windows: parsed.windows, source: "test", plan: plan)
}
let native = sample("2026-12-17T11:59:00.123Z", plan: "Pro")
let live = sample("2026-12-17T12:00:00Z")
let latest = QuotaSnapshot.latest(native: native, live: live)
assert(latest?.plan == "Pro" && latest?.checkedAt == live.checkedAt)
assert(QuotaSnapshot.latest(native: live, live: native)?.checkedAt == live.checkedAt)
assert(QuotaSnapshot.latest(native: sample(nil), live: live)?.checkedAt == live.checkedAt)
assert(QuotaSnapshot.latest(native: native, live: sample(nil))?.checkedAt == native.checkedAt)
assert(QuotaSnapshot.latest(native: nil, live: live)?.checkedAt == live.checkedAt)
assert(QuotaSnapshot.latest(native: native, live: nil)?.checkedAt == native.checkedAt)
assert(!live.needsProbe(at: now) && live.needsProbe(at: now + 5))
assert(sample(nil).needsProbe(at: now))
assert(!sample("2026-12-17T11:55:06Z").needsProbe(at: now))
assert(sample("2026-12-17T11:55:05Z").needsProbe(at: now))
assert(live.imminentReset(at: now) == now + 5)
assert(live.imminentReset(at: now + 5) == now + 65)
assert(live.imminentReset(at: now - 60) == now + 5)
assert(live.imminentReset(at: now - 61) == nil)
assert(live.imminentReset(at: now + 65) == nil)
assert(live.windows.first?.remaining(at: now + 5) == nil)
let zero = Grant(balance: 0, checkedAt: now, expiresAt: now + 60, amount: 200, source: nil)
assert(zero.dollars == "$0.00" && zero.expiryLabel == "已用完 · " + zero.expiry + " 到期")

let tempHome = FileManager.default.temporaryDirectory.appendingPathComponent("t3-usage-test-" + UUID().uuidString)
defer { try? FileManager.default.removeItem(at: tempHome) }
assert(!OpenAIBilling.isConfigured(home: tempHome))
let support = tempHome.appendingPathComponent("Library/Application Support/T3 Usage Bar")
try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
try Data("{}".utf8).write(to: support.appendingPathComponent("openai-billing.json"))
assert(OpenAIBilling.isConfigured(home: tempHome))
print("PASS CLI parsing, ordering, freshness, merge, reset selection, config check and zero label")

let weekly: [String: Any] = ["windowDurationMins": 10080, "usedPercent": 37.5,
                             "resetsAt": Int(now.timeIntervalSince1970) + 5]
let hourly: [String: Any] = ["windowDurationMins": 300, "usedPercent": 98]
let result: [String: Any] = [
    "accountId": "one",
    "rateLimits": ["primary": hourly, "credits": ["balance": "42.25"]],
    "rateLimitsByLimitId": ["codex": ["primary": hourly, "secondary": weekly]]
]
let usage = CodexUsage.parse(result, workspace: "one", now: now)!
let week = usage.quota!.windows[0]
assert(week.id == "secondary" && week.title == "周额度" && week.remaining(at: now) == 0.625)
assert(week.remaining(at: now + 5) == nil && usage.credits?.timestamp == now)
assert(CodexUsage.parse(result, workspace: "other", now: now) == nil)
func codex(_ limit: [String: Any]) -> CodexUsage? {
    CodexUsage.parse(["accountId": "one", "rateLimits": limit], workspace: "one", now: now)
}
assert(codex(["primary": weekly])?.quota?.windows.first?.id == "primary")
assert(codex(["primary": hourly, "credits": ["hasCredits": false]])?.credits?.amount == "0 点")
assert(codex(["primary": hourly]) == nil)
assert(codex(["limitId": "other", "primary": weekly]) == nil)
for invalid: Any in [false, "0", -1, 101] {
    var bad = weekly
    bad["usedPercent"] = invalid
    assert(codex(["primary": bad]) == nil)
}
var badReset = weekly
badReset["resetsAt"] = Int(now.timeIntervalSince1970) * 1000
assert(codex(["primary": badReset]) == nil)
let newer = sample("2026-12-17T12:00:01Z")
assert(QuotaSnapshot.codex(native: native, live: usage.quota)?.windows.first?.usedPercent == 37.5)
assert(QuotaSnapshot.codex(native: newer, live: usage.quota)?.checkedAt == newer.checkedAt)
assert(QuotaSnapshot.codex(native: native, live: nil)?.checkedAt == native.checkedAt)
assert(CodexUsage.nextRefresh(after: now, reset: nil) == now + 300)
assert(CodexUsage.nextRefresh(after: now, reset: now + 86400) == now + 300)
assert(CodexUsage.nextRefresh(after: now, reset: now + 5) == now + 6.5)
assert(CodexUsage.nextRefresh(after: now, reset: now - 10) == now + 60)
print("PASS Codex weekly selection, account check, partial data, freshness and refresh deadlines")

// Exercise the same app-server pipe and scheduled task as the menu, without a real login.
@MainActor
func checkCodexRefresh(home: URL) async throws {
    let fm = FileManager.default
    let cache = home.appendingPathComponent(".t3/caches/codex.json")
    let settings = home.appendingPathComponent(".t3/userdata/settings.json")
    let cli = home.appendingPathComponent("fixture-cli")
    let reply = home.appendingPathComponent("reply")
    for file in [cache, settings] {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    try Data(#"{"auth":{"type":"chatgpt","status":"authenticated","workspaceId":"one"}}"#.utf8).write(to: cache)
    let config = ["providerInstances": ["codex": ["config": ["binaryPath": cli.path]]]]
    try JSONSerialization.data(withJSONObject: config).write(to: settings)
    let script = """
    #!/bin/sh
    read -r init && read -r ready && read -r request || exit 1
    case "$request" in *account/rateLimits/read*) echo call >> "$HOME/log" ;; *) exit 1 ;; esac
    cat "$HOME/reply"
    """
    try Data(script.utf8).write(to: cli)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
    func writeReply(used: Int, reset: Int, account: String = "one") throws {
        let line = """
        {"id":1,"result":{"accountId":"\(account)","rateLimits":{"primary":{"windowDurationMins":10080,"usedPercent":\(used),"resetsAt":\(reset)},"credits":{"balance":"5.00"}}}}

        """
        try Data(line.utf8).write(to: reply, options: .atomic)
    }
    let state = UsageState(codexHome: home)
    func waitFor(_ percent: Double) async throws {
        for _ in 0..<120 {
            if !state.checkingCodex && state.quotaSnapshot(for: .codex)?.windows.first?.usedPercent == percent { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        fatalError("Timed out waiting for Codex \(percent)")
    }
    let reset = Int(Date().timeIntervalSince1970) + 2
    try writeReply(used: 100, reset: reset)
    state.refreshCodex()
    state.refreshCodex(force: true)
    try await waitFor(100)
    try writeReply(used: 0, reset: reset + 604800)
    state.refreshCodex()
    assert(!state.checkingCodex)
    try await waitFor(0)
    assert(Date().timeIntervalSince1970 >= Double(reset) + 1.5)
    try writeReply(used: 12, reset: reset + 604800)
    state.refreshCodex(force: true)
    try await waitFor(12)
    let stamp = state.codexQuota?.checkedAt
    try writeReply(used: 90, reset: reset + 604800, account: "other")
    state.refreshCodex(force: true)
    try await waitFor(12)
    assert(state.codexQuotaStale && state.creditsStale && state.codexQuota?.checkedAt == stamp)
    let calls = try String(contentsOf: home.appendingPathComponent("log"), encoding: .utf8)
    assert(calls.split(separator: "\n").count == 4)
    try Data("{}".utf8).write(to: cache)
    state.refreshCodex()
    assert(!state.showCredits && state.credits == nil && state.quotaSnapshot(for: .codex) == nil)
    print("PASS Codex first read, deduplication, timed rollover, manual refresh, stale fallback and logout")
}
try await checkCodexRefresh(home: tempHome)
