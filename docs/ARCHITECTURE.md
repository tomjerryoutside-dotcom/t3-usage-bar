# 架构与安全边界说明（Architecture & Security）

本文档说明 `T3 用量栏（T3 Usage Bar）` 的模块划分、数据源与刷新状态机、跨进程隔离设计以及开发测试流程。

---

## 1. 目录与模块结构

```text
T3 Usage Bar/
├── Resources/
│   ├── Info.plist                 # 应用 Bundle 元信息（LSUIElement 菜单栏常驻应用）
│   └── ReadOpenAIBill.js          # 运行在 ego-browser nodejs 中的只读账单采样脚本
├── Sources/
│   ├── T3UsageBar.swift           # @main 入口、CLI 诊断参数、SQLite 只读聚合与基础数据模型
│   ├── UsagePanel.swift           # UsageState 状态机、到期定时器、SwiftUI 面板与 NSPanel 宿主
│   ├── QuotaIcon.swift            # 菜单栏五柱矢量模板图标渲染与无障碍提示
│   ├── CodexBalances.swift        # Codex 周额度和积分只读 RPC 与 OpenAI 官方账单进程锁/缓存管理
│   └── AntigravityQuota.swift     # Antigravity 实时额度探测（agy CLI 临时沙盒 + 本地 HTTP 兼容）
├── Tests/
│   ├── ReadOpenAIBill.test.mjs    # OpenAI 赠额分层匹配、骨架屏等待与用户空间保护单元测试
│   └── QuotaTests.swift           # Codex 与 Antigravity 额度解析、快照合并和重置测试
├── scripts/
│   ├── build.sh                   # macOS arm64 + x86_64 通用应用构建、签名与 SHA-256 打包脚本
│   ├── setup-openai-billing.py    # OpenAI API 赠额项目 SHA-256 摘要配置与停用工具
│   └── setup-google.py            # 旧版可选本机 HTTP 额度服务与 Google One 扩展准备脚本
└── integrations/                  # 旧版可选本机 HTTP 额度来源与 Chrome 档位同步扩展
```

---

## 2. 数据流与刷新节奏

```mermaid
flowchart LR
    subgraph LocalT3["本机 T3 Code 数据（只读）"]
        DB["~/.t3/userdata/statev2.sqlite"]
        CacheCodex["~/.t3/caches/codex.json"]
        CacheAG["~/.t3/caches/antigravity.json"]
    end

    subgraph LiveProbes["按需只读探测（零模型调用）"]
        CodexCLI["codex app-server --stdio\naccount/rateLimits/read"]
        AgyCLI["agy usage --json\n(一次性 0700 临时目录)"]
        EgoBill["ego-browser nodejs\nReadOpenAIBill.js + flock"]
    end

    DB -->|"每 60 秒 / 打开面板"| Report["Report.read()"]
    CacheCodex --> Report
    CacheAG --> Report
    CodexCLI -->|"周额度和积分 · 启动 / 每 5 分钟 / 重置后约 1.5 秒 / 手动刷新"| State["UsageState (@MainActor)"]
    AgyCLI -->|"窗口过重置点 / 缓存超 5 分钟 /\n重置后 +1.5s 准点定时 / 手动刷新"| State
    EgoBill -->|"ego 运行时每 10 分钟 /\n点击「同步账单」"| State
    Report --> State
    State --> Icon["QuotaIcon (菜单栏五柱图标)"]
    State --> Panel["UsagePanel (下拉面板)"]
```

### 各数据源职责汇总

| 数据项 | 数据源 | 触发条件与频率 | 失败回退策略 |
| --- | --- | --- | --- |
| Token 用量、缓存命中率、模型明细 | `~/.t3/userdata/statev2.sqlite` + `~/.t3/caches/*.json` | 启动时、打开面板时、每 60 秒定时、点击刷新按钮 | 面板底部展示橙色错误提示，不破坏已有窗口 |
| Codex 周额度 | Codex CLI `account/rateLimits/read` 与 T3 的 `codex.json` 取较新读数 | 启动、每 300 秒、手动刷新和 `resetsAt + 1.5s`。仍过期时约 60 秒后重试 | 保留上次成功读取的时间。过期后显示「待刷新」 |
| ChatGPT 个人积分 | 与周额度共用一次只读 RPC | 与周额度同时查询，10 秒超时 | 独立保留上次积分值并标记 `（上次）` |
| Antigravity 四个额度窗口 | `~/.t3/caches/antigravity.json` 与 `agy usage --json` 取 `checkedAt` 较新者 | 缓存缺失、任一窗口 `resetsAt <= now`、缓存满 295 秒（25 秒防抖）、`resetsAt + 1.5s` 单次定时、点击刷新按钮（12 秒超时） | 保留已有的较新快照；仅在无任何快照且探测失败时显示「额度源暂不可用」 |
| OpenAI API 赠额余额（可选） | `ego-browser` 打开官方 `credit-grants` 页只读提取表格 | 已配置 `openai-billing.json` 且 `ego lite` 运行时每 595 秒、或手动点「同步账单」（35 秒超时） | 绝不按 Token 估算；保留 `api-grant.json` 中带时间戳的上次真实读数并提示具体原因 |

---

## 3. 关键状态机与边界设计

### 3.1 Antigravity 窗口顺序与准点刷新
1. **固定五柱顺序**：`agy usage --json` 原始输出中 `weekly` 在前、`5h` 在后，而菜单栏 5 根进度柱严格对应 `[Codex 周额度, Gemini 5h, Gemini 周额度, Claude/GPT 5h, Claude/GPT 周额度]`。`AntigravityQuota` 在解析后固定按 `["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"]` 重排，避免实时探测与 T3 缓存切换时柱位跳变。
2. **快照新鲜度择优（`QuotaSnapshot.latest`）**：对比 T3 缓存（`native`）与实时探测（`live`）的 ISO-8601 `checkedAt`，始终选用时间更新的一份；当 `live` 不含 Google One 档位名（`plan == nil`）时自动继承 `native.plan`。
3. **重置边界秒级恢复（`imminentReset`）**：当任意窗口的 `resetsAt` 落在未来 `(0, 65]` 秒内时，`UsageState` 会注册一个可取消的单次 `Task`，在 `resetsAt + 1.5s` 自动刷新图标并发起 `agy usage --json` 探测，绕开 T3 Code 内部 5 分钟的探测冷却期。

### 3.2 OpenAI 赠额两级分层匹配（`grantRow`）
OpenAI 的「额度发放记录」表在赠额提前耗尽时会将 `State` 从 `Available` 改为 `Inactive`（`US$0.00 / US$200.00`），而在换月当天新旧两笔 $200 赠额又会同时出现在同一张表中。`ReadOpenAIBill.js` 按两级规则严格筛选：
1. **第一级（可用赠额优先）**：筛选面值等于目标金额、`0 <= balance <= amount`、`start < end`、未过 UTC 日末宽限且状态为 `Available / Active`（含对应中文状态）的行。若唯一匹配则直接返回；若多于 1 行（同面值多笔并存歧义）返回 `null`，不降级。
2. **第二级（本期归零赠额兜底）**：仅当第一级匹配数为 `0` 时，筛选面值匹配、**余额严格等于 `0`**、状态为 `Inactive / Used / Depleted / Exhausted`（含中文状态）且当前时间落在该赠额 `[Received, Expires]` 周期内的行（按最新到期日优先）。任何余额大于 `0` 的 `Inactive` 行一律拒绝，防止将已作废赠额误认为可用余额。
3. **精确到期时刻保留**：网页仅展示日期（如 `Dec 22, 2026`）；若本地 `api-grant.json` 中已保存同一自然日内更精确的到期时间戳，Swift 侧会保留该精确时刻并在 `expires <= now` 时及时判定到期。

---

## 4. 安全与隐私不变量

1. **零模型计费调用**：所有数据均来自本地只读 SQLite、只读 JSON 缓存、CLI 只读元数据子命令（`account/rateLimits/read`、`agy usage --json`）或只读账单页面，绝不发起任何消耗 Token 的推理请求。
2. **零持久凭据拷贝**：
   - `CodexUsage` 调用本机已登录的 Codex CLI，核对响应的 `accountId` 与 T3 的 `workspaceId`，在 `primary` 和 `secondary` 中按 `windowDurationMins == 10080` 识别周额度。应用不打开或解析 `~/.codex/auth.json`。
   - `AntigravityQuota` 在系统临时目录创建权限为 `0700` 的随机目录，复制 `0600` 临时令牌文件并注入 `SSH_CONNECTION="127.0.0.1 0 127.0.0.1 0"` 与 `AGY_CLI_FORCE_FILE_TOKEN_STORAGE="true"`（避免触发 macOS Keychain 授权弹窗），通过 `defer` 在子进程结束瞬间递归删除临时目录。
   - `OpenAIBilling` 不读取浏览器 Cookie、Storage 或 API Key；仅通过标准输入向 `ego-browser nodejs` 传入随应用签名的 `ReadOpenAIBill.js`，跨进程边界只返回 `{status, balance, expiry, spaceID}` 极简数字回执。
3. **项目摘要校验与文件权限**：
   - `openai-billing.json` 只存储 OpenAI `proj_...` 的 64 位十六进制 SHA-256 摘要，账单页实际所属项目摘要必须完全一致才接受读数。
   - `~/Library/Application Support/T3 Usage Bar/` 目录权限固定为 `0700`，`openai-billing.json`、`api-grant.json` 与 `openai-billing.lock` 权限固定为 `0600`，且锁文件使用 `O_NOFOLLOW | O_CLOEXEC` 打开以防止符号链接替换与文件描述符泄漏。
4. **本地回环隔离**：兼容旧版本机 HTTP 额度源时，强制校验 `http://127.0.0.1:<port>/antigravity`（无用户名密码、无 Query/Fragment），显式禁用系统代理并在 `URLSessionTaskDelegate` 中拒绝一切 HTTP 重定向。

---

## 5. 构建、测试与发布清单

1. **格式与空白检查**：`git diff --check`
2. **Node 账单逻辑测试**：`node --test Tests/ReadOpenAIBill.test.mjs`
3. **Swift 核心逻辑测试**：编译 `Sources/*.swift` 为可测试动态模块并运行 `Tests/QuotaTests.swift`
4. **通用包构建与签名校验**：
   ```bash
   ./scripts/build.sh dist/v1.10.3
   codesign --verify --strict --all-architectures "dist/v1.10.3/T3 Usage Bar.app"
   xcrun lipo -archs "dist/v1.10.3/T3 Usage Bar.app/Contents/MacOS/T3UsageBar"
   (cd dist/v1.10.3 && shasum -a 256 -c T3-Usage-Bar-v1.10.3-macOS-universal.zip.sha256)
   ```
