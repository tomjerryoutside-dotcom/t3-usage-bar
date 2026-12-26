# 更新日志（Changelog）

本文件记录 `T3 用量栏（T3 Usage Bar）` 各版本的重要功能变更与缺陷修复。

---

## [v1.10.3] - 2026-12-26

### 修复 Codex 周额度刷新

- 点击刷新按钮会直接查询 Codex 周额度和 ChatGPT 积分。应用启动时、每 5 分钟及周额度重置约 1.5 秒后也会自动查询。
- 面板显示额度来源和精确到秒的读取时间。即使剩余百分比相同，也可以确认最近一次成功读取的时间。
- 按 7 天周期识别周额度。仅合并同一账号的读数，切换账号时清除上个账号的直读结果。查询失败时保留原时间，已过期的百分比显示为「待刷新」。

---

## [v1.10.2] - 2026-12-17

### 修复与增强
- **OpenAI API 赠额归零与换月分层匹配**（`Resources/ReadOpenAIBill.js`、`Sources/CodexBalances.swift`）：
  - 修复本期 API 赠额在到期日前提前耗尽（OpenAI 自动将状态从 `Available` 改为 `Inactive` 且余额变为 `US$0.00 / US$200.00`）时误报「未匹配到本期赠额」并卡在旧余额的问题。
  - 引入两级分层匹配：优先匹配未过期的 `Available / Active` 赠额（确保换月当天新旧两笔同面值赠额并存时优先展示新赠额）；仅在无可用行时匹配周期内余额严格为 `$0.00` 的已耗尽赠额，严格拒绝非零 `Inactive` 记录。
  - 赠额归零且未过到期日时，面板与菜单栏悬停提示明确展示 `$0.00  已用完 · MM/DD 到期`。
- **账单页面防竞态与任务空间防自锁**：
  - 等待 Credit grants 表格渲染出真实金额列或明确空状态文本后再采样；超时未就绪时返回「账单未更新」而非误判「未匹配到本期赠额」。
  - 新增 `openai-billing.lock`（`flock` 进程间非阻塞排他锁），持锁时自动复用并清理上次异常中断残留的 `agent` 任务空间，绝不触碰用户手动打开的标签页。
- **Antigravity（Gemini · 5 小时等）实时只读探测与到期准点刷新**（`Sources/AntigravityQuota.swift`、`Sources/UsagePanel.swift`）：
  - 新增基于本机 Antigravity CLI（`agy usage --json`）的零持久凭据只读探测（一次性 `0700` 临时目录 + `0600` 临时令牌副本，退出即彻底销毁，不触发 macOS Keychain 弹窗，也不与 T3 Code 自用 `usage-home` 冲突）。
  - 将探测到的窗口严格规范化为 `["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"]` 顺序，确保菜单栏五柱图标与面板顺序一致。
  - 按 `checkedAt` 自动在 T3 缓存与实时探测结果间择优，并支持三路刷新：点击顶部刷新按钮强制探测、检测到任一窗口已过 `resetsAt` 或缓存满 295 秒自动按需探测（含 25 秒防抖）、距 `resetsAt` 65 秒内设置单次准点定时器（过点约 1.5 秒自动刷新）。
- **多环境兼容与开源开箱体验**：
  - Codex CLI 路径支持从 `~/.t3/userdata/settings.json`、`ChatGPT.app` 内置路径及 `/opt/homebrew/bin/codex`、`/usr/local/bin/codex` 自动解析。
  - 未启用 OpenAI 账单同步时默认隐藏可选的 `API 赠额余额` 行且不发起后台账单轮询；新增 `scripts/setup-openai-billing.py` 一键绑定项目 SHA-256 摘要、查看状态或停用。
  - 新增 `--sync-antigravity` 命令行诊断参数，并补充完整的 Node.js（`Tests/ReadOpenAIBill.test.mjs`）与 Swift（`Tests/QuotaTests.swift`）单元测试套件。

---

## [v1.10.1] - 2026-12-16

### 变更
- 移除本地基于 Token 单价的 API 余额估算与手动校准入口，改为通过 `ego lite` 只读读取 OpenAI 官方「额度发放记录（Credit grants）」页的真实账单数字。
- 修正英文日期在不同本机时区下解析到期日可能提前一天的问题，并将缓存文件权限收紧为 `0600`。
- 新增 `--sync-billing` 与 `--balances` 命令行诊断入口。

---

## [v1.10.0] - 2026-12-16

### 新增
- 新增 **ChatGPT 个人积分**显示：通过已登录官方 Codex CLI 的 `account/rateLimits/read` 只读接口每 5 分钟自动刷新个人积分余额。
- 在菜单栏五柱图标的悬停提示中同步展示 ChatGPT 积分与 API 赠额信息。

---

## [v1.9.3] - 2026-12-13

### 新增与改进
- **动态模型明细**：根据当前所选时段（今日 / 近 7 天 / 近 30 天）的实际已完成回合动态列出模型，按提供方分组、最近使用时间排序，并自动合并 Antigravity 同一基础模型的不同思考档位。
- **五柱菜单栏图标**（`Sources/QuotaIcon.swift`）：优先读取 T3 原生订阅额度缓存，五根柱子与面板从上到下的窗口顺序一一对应。
- 面板高度根据内容行数自适应调整。

---

## [v1.7] - 2026-11-27

### 初始公开发布
- macOS 原生菜单栏应用（SwiftUI + AppKit，通用 `arm64 + x86_64` 二进制，最低支持 macOS 13）。
- 只读统计 `~/.t3/userdata/statev2.sqlite` 中 Codex 与 Antigravity 的今日（按小时）、近 7 天与近 30 天（按自然日）Token 用量与缓存命中率。
- 提供本机反重力额度来源脚本与可选的 Chrome Google One 套餐档位同步扩展。
