import AppKit
import SwiftUI

extension QuotaSnapshot {
    static func latest(native: Self?, live: Self?) -> Self? {
        guard let native else { return live }
        guard let live, let checked = parsedDate(live.checkedAt),
              checked > (parsedDate(native.checkedAt) ?? .distantPast) else { return native }
        return Self(checkedAt: live.checkedAt, windows: live.windows, source: live.source,
                    plan: live.plan ?? native.plan)
    }

    static func codex(native: Self?, live: Self?) -> Self? {
        guard let live, let checked = parsedDate(live.checkedAt),
              checked > (parsedDate(native?.checkedAt) ?? .distantPast) else { return native }
        // The direct read covers the weekly limit only. Keep any other T3 windows.
        let other = native?.windows.filter { window in
            window.kind != "weekly" && !live.windows.contains { $0.id == window.id }
        } ?? []
        return Self(checkedAt: live.checkedAt, windows: live.windows + other, source: live.source)
    }

    func needsProbe(at now: Date) -> Bool {
        guard let checked = parsedDate(checkedAt), now.timeIntervalSince(checked) < 295 else { return true }
        return windows.contains { parsedDate($0.resetsAt).map { $0 <= now } ?? false }
    }

    func imminentReset(at now: Date) -> Date? {
        windows.compactMap { parsedDate($0.resetsAt) }
            .filter { $0 > now && $0.timeIntervalSince(now) <= 65 }.min()
    }
}

@MainActor
final class UsageState: ObservableObject {
    @Published var period: Period = .today
    @Published private(set) var report: Report?
    @Published private(set) var error: String?
    @Published private(set) var refreshing = false
    @Published private(set) var antigravityQuota: QuotaSnapshot?
    @Published private(set) var quotaError = false
    @Published private(set) var credits: CodexCredits?
    @Published private(set) var creditsStale = false
    @Published private(set) var codexQuota: QuotaSnapshot?
    @Published private(set) var codexQuotaStale = false
    @Published private var codexWorkspace: String?
    @Published private(set) var grant = Grant.load()
    @Published private(set) var billingConfigured = OpenAIBilling.isConfigured()
    @Published private(set) var checkingBill = false
    @Published private(set) var billStatus: String?
    private var lastBillAttempt = Date.distantPast
    @Published private(set) var checkingCodex = false
    private let codexHome: URL
    private var lastCodexAttempt = Date.distantPast
    private var codexRefreshTask: Task<Void, Never>?
    private var refreshingQuota = false
    private var lastQuotaAttempt = Date.distantPast
    private var resetTask: Task<Void, Never>?
    private var signedOut: Bool { report?.catalogs[.antigravity]?.auth?.status == "unauthenticated" }
    var onQuotaUpdate: (() -> Void)?

    init(codexHome: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.codexHome = codexHome
    }

    func quotaSnapshot(for provider: Provider) -> QuotaSnapshot? {
        let native = report?.quota(for: provider)
        switch provider {
        case .codex:
            let auth = report?.catalogs[.codex]?.auth
            let sameAccount = auth?.workspaceId == codexWorkspace && auth?.status != "unauthenticated"
            return .codex(native: sameAccount ? native : nil, live: codexQuota)
        case .antigravity:
            return signedOut ? nil : .latest(native: native, live: antigravityQuota)
        }
    }

    var showCredits: Bool { codexWorkspace != nil }
    var showAPIGrant: Bool { billingConfigured || grant != nil || billStatus != nil || checkingBill }

    private var nextCodexRefresh: Date {
        let weekly = quotaSnapshot(for: .codex)?.windows.first { $0.kind == "weekly" }
        return CodexUsage.nextRefresh(after: lastCodexAttempt, reset: parsedDate(weekly?.resetsAt))
    }

    private func scheduleCodexRefresh() {
        codexRefreshTask?.cancel()
        guard codexWorkspace != nil, !checkingCodex else { return }
        let delay = max(0, nextCodexRefresh.timeIntervalSinceNow)
        codexRefreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.refreshCodex()
        }
    }

    func refreshCodex(force: Bool = false) {
        let workspace = CodexUsage.workspace(codexHome)
        if codexWorkspace != workspace {
            codexRefreshTask?.cancel()
            codexWorkspace = workspace
            codexQuota = nil
            codexQuotaStale = false
            credits = nil
            creditsStale = false
            lastCodexAttempt = .distantPast
            onQuotaUpdate?()
        }
        guard let workspace, !checkingCodex else { return }
        let now = Date()
        guard force || now >= nextCodexRefresh else { return }
        codexRefreshTask?.cancel()
        checkingCodex = true
        lastCodexAttempt = now
        let home = codexHome
        Task {
            let value = await Task.detached(priority: .utility) {
                CodexUsage.read(workspace: workspace, home: home)
            }.value
            checkingCodex = false
            guard workspace == codexWorkspace, workspace == CodexUsage.workspace(home) else {
                refreshCodex()
                return
            }
            if let quota = value?.quota { codexQuota = quota }
            if let balance = value?.credits { credits = balance }
            codexQuotaStale = value?.quota == nil
            creditsStale = value?.credits == nil
            scheduleCodexRefresh()
            onQuotaUpdate?()
        }
    }

    var pointsLabel: String {
        guard let credits else { return checkingCodex ? "读取中…" : "暂不可用" }
        return credits.amount + (creditsStale ? "（上次）" : "")
    }

    func refreshBill(force: Bool = false) {
        billingConfigured = OpenAIBilling.isConfigured()
        if !billingConfigured {
            grant = Grant.load()
            if !force { billStatus = nil }
        }
        guard !checkingBill else { return }
        let now = Date()
        if !force {
            guard billingConfigured,
                  now.timeIntervalSince(lastBillAttempt) >= 595,
                  now.timeIntervalSince(grant?.checkedAt ?? .distantPast) >= 595,
                  !NSRunningApplication.runningApplications(withBundleIdentifier: "com.citrolabs.ego.lite").isEmpty
            else { return }
        }
        checkingBill = true
        lastBillAttempt = now
        Task {
            do {
                grant = try await Task.detached(priority: .utility) { try OpenAIBilling.read() }.value
                billStatus = nil
            } catch {
                billStatus = error.localizedDescription
            }
            checkingBill = false
            onQuotaUpdate?()
        }
    }

    func refresh() {
        refreshCodex()
        refreshBill()
        guard !refreshing else { return }
        refreshing = true
        Task {
            do {
                let updatedReport = try await Task.detached(priority: .utility) { try Report.read() }.value
                report = updatedReport
                scheduleCodexRefresh()
                error = nil
                if signedOut {
                    antigravityQuota = nil
                    quotaError = false
                    lastQuotaAttempt = .distantPast
                }
                let now = Date()
                let snapshot = quotaSnapshot(for: .antigravity)
                scheduleReset(snapshot, now: now)
                if snapshot?.needsProbe(at: now) ?? true { refreshAntigravityQuota() }
                onQuotaUpdate?()
            } catch {
                self.error = error.localizedDescription
            }
            refreshing = false
        }
    }

    private func scheduleReset(_ snapshot: QuotaSnapshot?, now: Date) {
        resetTask?.cancel()
        guard let reset = snapshot?.imminentReset(at: now) else { return }
        resetTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, reset.timeIntervalSinceNow + 1.5))) }
            catch { return }
            guard !Task.isCancelled, let self else { return }
            self.onQuotaUpdate?()
            self.refreshAntigravityQuota()
        }
    }

    func refreshAntigravityQuota(force: Bool = false) {
        let now = Date()
        guard !refreshingQuota, !signedOut, force || now.timeIntervalSince(lastQuotaAttempt) >= 25 else { return }
        lastQuotaAttempt = now
        refreshingQuota = true
        Task {
            let value = try? await AntigravityQuota.read()
            refreshingQuota = false
            guard !signedOut else { return }
            if let value { antigravityQuota = value }
            quotaError = value == nil
            scheduleReset(quotaSnapshot(for: .antigravity), now: Date())
            onQuotaUpdate?()
        }
    }
}

struct UsagePanel: View {
    @ObservedObject var state: UsageState
    let onHeightChange: (CGFloat) -> Void
    private let cardBackground = Color(nsColor: .controlBackgroundColor)
    private let border = Color(nsColor: .separatorColor)

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let report = state.report {
                VStack(alignment: .leading, spacing: 8) {
                    card("订阅与余额", icon: "gauge.with.dots.needle.33percent") {
                        TimelineView(.everyMinute) { clock in
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Provider.allCases) { provider in
                                    if provider != .codex { Divider() }
                                    quota(provider, report: report, now: clock.date)
                                }
                            }
                        }
                    }
                    card("用量与缓存", icon: "chart.bar.xaxis") {
                        HStack(alignment: .top, spacing: 10) {
                            usage(.codex, report: report)
                            Divider()
                            usage(.antigravity, report: report)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    card("模型明细", icon: "list.bullet") {
                        models(report)
                    }
                }
                .padding(10)
            } else {
                if state.refreshing { ProgressView().controlSize(.small).padding() }
            }
            if let error = state.error {
                Text(error).font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            Divider()
            HStack {
                Button("打开 T3 Code", action: openT3)
                Spacer()
                if let time = state.report?.readAt {
                    Text("更新于 \(time.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Button("退出") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
        }
        .frame(minWidth: 360, maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { size in
                Color.clear
                    .onAppear { onHeightChange(size.size.height) }
                    .onChange(of: size.size.height) { onHeightChange($0) }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(border.opacity(0.55)).allowsHitTesting(false) }
    }

    private var header: some View {
        HStack(spacing: 9) {
            Picker("时间范围", selection: $state.period) {
                ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Button {
                state.refreshCodex(force: true)
                if state.showAPIGrant { state.refreshBill(force: true) }
                state.refreshAntigravityQuota(force: true)
                state.refresh()
            } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .accessibilityLabel("刷新用量")
                .help("刷新用量与额度")
                .disabled(state.refreshing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
            Divider()
            content()
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(border.opacity(0.55)).allowsHitTesting(false) }
    }

    private func heading(_ provider: Provider) -> some View {
        HStack(spacing: 6) {
            Circle().fill(provider.accent).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(provider.name).font(.caption.weight(.semibold))
        }
    }

    private func quota(_ provider: Provider, report: Report, now: Date) -> some View {
        let snapshot = state.quotaSnapshot(for: provider)
        let failed = provider == .codex ? state.codexQuotaStale : state.quotaError
        let windows = snapshot?.windows ?? []
        let source: String?
        if provider == .codex && !windows.isEmpty {
            if state.checkingCodex { source = "读取中…" }
            else if snapshot?.source == nil { source = "T3 缓存" }
            else { source = failed ? "上次直读" : snapshot?.source }
        } else {
            source = snapshot?.source ?? (windows.isEmpty ? nil : "自动同步")
        }
        let plan = provider == .codex ? report.catalogs[provider]?.chatGPTPlan : snapshot?.plan
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                heading(provider)
                if let plan {
                    Text(plan).font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary).lineLimit(1)
                        .help(provider == .codex ? "T3 回报的 ChatGPT 订阅" : "Google One 核对的当前账号方案")
                }
                Spacer()
                if let source {
                    let stamp = parsedDate(snapshot?.checkedAt).map { date in
                        let format = Date.FormatStyle.dateTime.month().day().hour().minute()
                        return " · " + date.formatted(provider == .codex ? format.second() : format)
                    } ?? ""
                    Text(source + stamp)
                        .font(.caption2).foregroundStyle(.secondary)
                } else if windows.isEmpty {
                    Text(failed ? "额度源暂不可用" : "额度与重置暂无")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !windows.isEmpty {
                ForEach(windows) { window in
                    let reset = parsedDate(window.resetsAt)
                    let pending = reset.map { $0 <= now } ?? false
                    let remaining = window.remaining(at: now)
                    HStack(spacing: 6) {
                        Text(window.title).lineLimit(1)
                            .frame(width: 124, alignment: .leading)
                        GeometryReader { track in
                            if let remaining {
                                Capsule()
                                    .fill(.secondary.opacity(0.18))
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(provider.accent)
                                            .frame(width: track.size.width * remaining)
                                    }
                            }
                        }
                        .frame(height: 6)
                        .accessibilityHidden(true)
                        Group {
                            if let remaining {
                                Text(percentText(remaining) + " 剩余").foregroundStyle(provider.accent)
                            } else {
                                Text(pending ? "待刷新" : "剩余未知").foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 74, alignment: .trailing)
                        Group {
                            if let reset {
                                Text(resetCountdown(until: reset, from: now, approximate: window.approximateReset == true))
                            } else {
                                Text("未显示重置时间")
                            }
                        }
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(width: 100, alignment: .trailing)
                    }
                    .font(.caption.monospacedDigit())
                }
            }
            if provider == .codex {
                if state.showCredits {
                    HStack(spacing: 6) {
                        Text("ChatGPT 积分").frame(width: 124, alignment: .leading)
                        Text(state.pointsLabel).fontWeight(.semibold).foregroundStyle(provider.accent)
                        Spacer(minLength: 0)
                        if let date = state.credits?.timestamp {
                            Text((state.creditsStale ? "上次 " : "同步 ") + date.formatted(date: .omitted, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .help("Codex 账户返回的个人积分余额，与周额度和 API 赠额分开。")
                }
                if state.showAPIGrant {
                    HStack(spacing: 6) {
                        Text("API 赠额余额").frame(width: 124, alignment: .leading)
                        if let grant = state.grant, grant.expiresAt > now {
                            Text(grant.dollars).fontWeight(.semibold).foregroundStyle(provider.accent)
                            Text(grant.expiryLabel).foregroundStyle(.secondary)
                                .help("API 赠额余额 " + grant.dollars + " · " + grant.expiryLabel)
                        } else {
                            Text(state.grant == nil ? "尚未读取" : "已到期，待同步").foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button(state.checkingBill ? "读取中…" : "同步账单") { state.refreshBill(force: true) }
                            .buttonStyle(.borderless).disabled(state.checkingBill)
                    }
                    .font(.caption.monospacedDigit())
                    HStack(spacing: 6) {
                        Text("OpenAI 上次读数").frame(width: 124, alignment: .leading)
                        Text(state.grant?.checked ?? "—")
                        Spacer(minLength: 0)
                        if let status = state.billStatus {
                            Text(status).foregroundStyle(.orange)
                        }
                    }
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .help("通过 ego lite 只读官方额度发放记录。入账可能延迟，读取失败时保留上次读数。")
                }
            }
        }
    }

    private func resetCountdown(until reset: Date, from now: Date, approximate: Bool) -> String {
        guard reset > now else { return "重置时间已到" }
        let totalMinutes = Int(ceil(reset.timeIntervalSince(now) / 60))
        let days = totalMinutes / (24 * 60)
        let hours = totalMinutes / 60 % 24
        let minutes = totalMinutes % 60
        let prefix = approximate ? "约 " : ""
        if days > 0 { return "\(prefix)\(days)天 \(hours)小时 \(minutes)分后" }
        if hours > 0 { return "\(prefix)\(hours)小时 \(minutes)分后" }
        return "\(prefix)\(minutes)分后"
    }

    private func usage(_ provider: Provider, report: Report) -> some View {
        let summary = report.summary(state.period, provider: provider)
        let total = summary.tokens
        let known = total.measuredInput == total.input && total.turns > 0
        return VStack(alignment: .leading, spacing: 6) {
            heading(provider)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(compact(total.total)).font(.system(size: 21, weight: .semibold, design: .rounded))
                    .monospacedDigit().accessibilityLabel("\(total.total.formatted()) Tokens")
                Text("Tokens").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                metric("未缓存", known ? compact(total.input - total.cached) : "—")
                metric("缓存输入", known ? compact(total.cached) : "—")
                metric("输出", compact(total.output))
            }
            Text(total.hitRate.map { "缓存命中 " + percentText($0) } ?? "缓存命中 —")
                .font(.caption.weight(.medium)).foregroundStyle(provider.accent)
            trend(summary.trend, days: report.days, accent: provider.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func trend(_ counts: [Int64], days: [String], accent: Color) -> some View {
        let isHourly = state.period == .today
        let selectedDays = Array(days.suffix(state.period.days))
        let maxCount = Double(max(counts.max() ?? 0, 1))

        return VStack(spacing: 2) {
            HStack(spacing: 3) {
                ForEach(Array(counts.enumerated()), id: \.offset) { index, count in
                    let bucket = isHourly ? String(format: "%02d:00", index) : selectedDays[index]
                    RoundedRectangle(cornerRadius: 2)
                        .fill(count == 0 ? Color.secondary.opacity(0.17) : accent.opacity(0.65))
                        .frame(height: max(2, 18 * Double(count) / maxCount))
                        .frame(maxWidth: .infinity, maxHeight: 18, alignment: .bottom)
                        .help("\(bucket) · \(count.formatted()) Tokens")
                        .accessibilityLabel("\(bucket)，\(count.formatted()) Tokens")
                }
            }
            .frame(height: 18)

            HStack {
                if isHourly {
                    Text("00时")
                    Spacer()
                    Text("12时")
                    Spacer()
                    Text("23时")
                } else {
                    Text(selectedDays.first.map { String($0.dropFirst(5)) } ?? "")
                    Spacer()
                    Text(selectedDays.last.map { String($0.dropFirst(5)) } ?? "")
                }
            }
            .font(.system(size: 9).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(height: 11)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isHourly ? "每小时 Token 用量" : "每日 Token 用量")
    }

    private func models(_ report: Report) -> some View {
        let groups = Provider.allCases.map { provider in
            (provider: provider, models: report.summary(state.period, provider: provider).models)
        }.filter { !$0.models.isEmpty }
        return VStack(alignment: .leading, spacing: 4) {
            if groups.isEmpty {
                Text("此时段暂无已完成的用量记录").font(.caption).foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("模型")
                    Spacer()
                    Text("Tokens").frame(width: 70, alignment: .trailing)
                    Text("缓存命中").frame(width: 64, alignment: .trailing)
                }
                .font(.caption2).foregroundStyle(.secondary)
                ForEach(groups, id: \.provider) { group in
                    if group.provider != groups.first?.provider { Divider() }
                    ForEach(group.models) { model in
                        HStack(spacing: 6) {
                            Circle().fill(group.provider.accent).frame(width: 5, height: 5).accessibilityHidden(true)
                            Text(model.name).lineLimit(1).help(model.name)
                            Spacer(minLength: 0)
                            Text(compact(model.tokens.total))
                                .frame(width: 70, alignment: .trailing)
                            Text(model.tokens.hitRate.map(percentText) ?? "—")
                                .foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }

    private func percentText(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(1)))
    }

    private func openT3() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.t3tools.t3code") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

private final class DropdownPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class MenuBarApp: NSObject, NSApplicationDelegate {
    private let state = UsageState()
    private var item: NSStatusItem?
    private var panel: DropdownPanel?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: 29)
        self.item = item
        item.button?.imagePosition = .imageOnly
        item.button?.imageScaling = .scaleNone
        item.button?.setAccessibilityLabel("T3 用量")
        item.button?.target = self
        item.button?.action = #selector(togglePanel)

        state.onQuotaUpdate = { [weak self] in self?.updateQuotaIcon() }
        updateQuotaIcon()
        state.refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateQuotaIcon()
                self?.state.refresh()
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            if event.type == .keyDown, event.keyCode == 53 {
                panel.orderOut(nil)
                return nil
            }
            if event.type != .keyDown, event.window != panel, event.window != self.item?.button?.window {
                panel.orderOut(nil)
            }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.panel?.orderOut(nil) }
        }
    }

    private func updateQuotaIcon() {
        guard let button = item?.button else { return }
        let now = Date()
        let bars = Provider.allCases.flatMap { provider -> [QuotaIcon.Bar] in
            var windows = state.quotaSnapshot(for: provider)?.windows ?? []
            if provider == .codex, let weekly = windows.first(where: { $0.kind == "weekly" }) {
                windows = [weekly]
            }
            if windows.isEmpty {
                let titles = provider == .codex
                    ? ["GPT · 周额度"]
                    : ["Gemini · 5 小时", "Gemini · 周额度", "Claude / GPT · 5 小时", "Claude / GPT · 周额度"]
                return titles.map { QuotaIcon.Bar(title: $0, remaining: nil) }
            }
            return windows.map { window in
                let title = provider == .codex ? "GPT · " + window.title : window.title
                return QuotaIcon.Bar(title: title, remaining: window.remaining(at: now))
            }
        }
        let icon = QuotaIcon(bars: Array(bars.prefix(5)))
        let screen = button.window?.screen ?? NSScreen.screens.first
        let topInset = screen.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 0
        let menuBarHeight = max(topInset, NSStatusBar.system.thickness)
        button.image = icon.image(menuBarHeight: menuBarHeight)
        var help = icon.tooltip
        if state.showCredits {
            help += "\nChatGPT 积分  " + state.pointsLabel
        }
        if let grant = state.grant, grant.expiresAt > now {
            help += "\nAPI 赠额余额  " + grant.dollars + " · " + grant.expiryLabel + "（上次读取 " + grant.checked + "）"
        }
        button.toolTip = help
        button.setAccessibilityValue(help)
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
    }

    @objc private func togglePanel() {
        if let panel, panel.isVisible { panel.orderOut(nil) }
        else { showPanel() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanel()
        return false
    }

    private func showPanel() {
        guard let button = item?.button, let window = button.window,
              let screen = window.screen else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        let top = min(visible.maxY, anchor.minY) - 5
        let width = min(438, visible.width - 16)
        let height = min(550, top - visible.minY - 8)
        guard width > 0, height > 0 else { return }
        let left = min(max(anchor.midX - width / 2, visible.minX + 8), visible.maxX - width - 8)
        let frame = NSRect(x: left, y: top - height, width: width, height: height)

        let panel: DropdownPanel
        if let existing = self.panel {
            panel = existing
        } else {
            panel = DropdownPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "T3 用量"
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.level = .popUpMenu
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            let content = NSHostingView(rootView: UsagePanel(state: state) { [weak panel] height in
                guard let panel else { return }
                let top = panel.frame.maxY
                var frame = panel.frame
                frame.size.height = ceil(height)
                frame.origin.y = top - frame.height
                panel.setFrame(frame, display: true)
            })
            content.sizingOptions = []
            panel.contentView = content
            self.panel = panel
        }
        let panelHeight = panel.frame.height
        panel.setFrame(NSRect(x: left, y: top - panelHeight, width: width, height: panelHeight), display: true)
        state.refresh()
        panel.makeKeyAndOrderFront(nil)
    }
}
