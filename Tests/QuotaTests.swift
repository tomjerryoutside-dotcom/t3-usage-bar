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
