# T3 用量栏

在 Mac 菜单栏实时查看 Codex 与 Antigravity（反重力）还剩多少额度、多久重置，以及 ChatGPT 个人积分和 OpenAI 每月 API 赠额真实余额。点开五柱图标，还能按时段查看两个提供方的 Token 用量、缓存命中率和实际用过的模型。

**[下载 v1.10.3 通用安装包](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.10.3/T3-Usage-Bar-v1.10.3-macOS-universal.zip)**　·　[所有版本](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases)　·　[更新日志](CHANGELOG.md)　·　[架构与安全说明](docs/ARCHITECTURE.md)　·　[MIT 许可证](LICENSE)

## 安装和升级

1. 在同一台 Mac 上打开 T3 Code，登录要使用的提供方。完成一次对话后，T3 会开始记录用量。
2. 下载上面的 ZIP，解压后将 `T3 Usage Bar.app` 拖入「应用程序」。升级时，先从旧版面板右下角点「退出」，再替换旧版。
3. 双击打开应用。点击屏幕上方的五柱图标即可查看面板。要随登录启动，可在「系统设置 → 通用 → 登录项」里添加应用。

使用 T3 原生额度、ChatGPT 积分与 Antigravity 实时额度时，只需安装这个 App。它会只读访问本机已有的 T3 数据与已登录 CLI，无需另填 API 密钥、发起模型计费请求或安装浏览器扩展。

<details>
<summary>首次打开遇到系统提示，或想校验下载包</summary>

发布包使用临时签名，尚未经过 Apple 公证。若 macOS 提示无法验证开发者，请先核对来源与校验值，再参照 [Apple 的首次打开说明](https://support.apple.com/zh-cn/102445)操作。

下载 [SHA-256 校验文件](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.10.3/T3-Usage-Bar-v1.10.3-macOS-universal.zip.sha256)，和 ZIP 放在同一目录。在终端进入该目录后运行下面的命令，结果为 `OK` 表示文件与发布包一致。

```bash
shasum -a 256 -c T3-Usage-Bar-v1.10.3-macOS-universal.zip.sha256
```

</details>

## 界面截图

| 今日 · 按小时 | 近 30 天 · 按天 |
| :---: | :---: |
| [![今日面板，显示 Codex 周额度、ChatGPT 积分、API 赠额状态、Antigravity 实时额度与按小时用量](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.10.2/today.png)](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.10.2/today.png) | [![近 30 天面板，按天显示用量并按提供方列出实际用过的模型](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.10.2/month.png)](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.10.2/month.png) |

点击可查看 v1.10.2 的界面原图。从 v1.10.3 起，Codex 一栏还会显示额度来源和精确到秒的读取时间。

## 怎么读面板

**五柱图标**从左到右严格对应面板从上到下的 5 个订阅额度窗口：

1. `GPT · 周额度`
2. `Gemini · 5 小时`
3. `Gemini · 周额度`
4. `Claude / GPT · 5 小时`
5. `Claude / GPT · 周额度`

柱子越高，剩余额度越多；将鼠标停在菜单栏图标上可直接查看全部窗口的精确剩余比例、ChatGPT 积分与 API 赠额摘要。

**订阅与余额**展示两部分核心信息：

- **GPT · Codex**：
  - **周额度**显示订阅剩余比例和重置倒计时。点击右上角刷新按钮即可用已登录的 Codex CLI 查询。面板会在同一账号的直读结果和 T3 缓存中选取较新的读数。
  - **ChatGPT 积分**和周额度通过同一次只读查询（`account/rateLimits/read`）同步，无需发起模型请求。
  - **API 赠额余额（可选）**：启用账单同步后，只读读取 OpenAI 官方「额度发放记录（Credit grants）」页的真实剩余美元数与到期日（绝不估算）；本期赠额在到期前耗尽时明确标注 `已用完 · MM/DD 到期`，换月新赠额到账后自动优先切换至新赠额。
- **Google · Antigravity**：
  - 同时整合 T3 原生缓存与本机 Antigravity CLI（`agy usage --json`）只读实时探测，自动按 `checkedAt` 选择更新的一份数据。
  - 当任一窗口（如 `Gemini · 5 小时`）到达重置时间、T3 缓存超过 5 分钟未刷新、或手动点击右上角刷新按钮时，应用会在一次性隔离临时目录中立即探测最新额度；距重置时间 65 秒内还会安排单次准点定时器（过重置点约 1.5 秒自动发起探测），不再长时间卡在「待刷新 · 重置时间已到」。

**用量与缓存**按本机时区和回合完成时间统计。「今日」从本地零点起按小时显示，近 7 天和近 30 天都包含今天，按自然日显示。鼠标停在柱子上可查看具体用量。

- 总 Token 等于输入加输出。缓存输入已经计入输入。
- 缓存命中率等于缓存输入之和除以有缓存统计的输入之和。缺少数据时会显示短横线。
- 额度和 Token 用量各有自己的统计周期。切换日期会改变用量图和模型明细，订阅与余额始终展示最新读数。

**模型明细**按提供方分组，最近用过的排在前面。新模型完成回合并写入完整用量后，下一次刷新就会出现。同一模型的反重力思考档位（如 `-low`、`-high`、`-xhigh`）在能确认基础模型时自动合并统计。旧版记录缺少实际执行模型时，使用该回合选定的模型。

## 可选：接入 OpenAI API 赠额真实账单

如果你除了 ChatGPT 订阅外还有 OpenAI 每月发放的 API 赠额（例如 Pro 关联的每月 $200 赠额），并且希望在面板里直接显示**官方真实剩余金额**（未配置时该行默认隐藏，不影响常规使用）：

1. 安装并打开 `ego lite`（`~/.local/bin/ego-browser`），在其中登录 [OpenAI Platform](https://platform.openai.com/settings/organization/billing/credit-grants)，切换到接收赠额的组织与项目。
2. 在项目设置 URL 中找到项目 ID（形如 `proj_xxxxxxxx`），在仓库根目录运行配置脚本：
   ```bash
   python3 scripts/setup-openai-billing.py --project proj_xxxxxxxx --amount 200
   ```
   脚本只会在本机 `~/Library/Application Support/T3 Usage Bar/openai-billing.json`（权限 `0600`）写入项目 ID 的 **SHA-256 摘要**与目标面值，不会落盘原始项目 ID、Cookie 或 API Key。
3. 打开菜单栏面板点击「同步账单」（或右上角刷新按钮）即可首次读取；此后只要 `ego lite` 处于运行状态，每 10 分钟会自动同步一次。

查看配置状态或停用该功能：

```bash
# 查看当前绑定与上次账单读数
python3 scripts/setup-openai-billing.py --status

# 停用账单同步（加 --clear-cache 同时清除历史读数缓存）
python3 scripts/setup-openai-billing.py --disable --clear-cache
```

## 适配范围与刷新机制

| 项目 | 说明 |
| --- | --- |
| 系统和芯片 | macOS 13 及以上，通用安装包原生支持 Apple 芯片（`arm64`）与 Intel（`x86_64`） |
| 验证环境 | Apple 芯片 Mac，macOS 26.6.2，T3 Code 0.1.17。通用包已通过双架构签名校验 |
| Token 用量与缓存 | 打开面板时刷新，后台每 60 秒只读查询一次 `~/.t3/userdata/statev2.sqlite` |
| Codex 周额度与 ChatGPT 积分 | 启动时、每 5 分钟、手动刷新时及周额度重置约 1.5 秒后查询。若仍收到过期窗口，约 1 分钟后重试 |
| Antigravity 额度 | 优先取 T3 缓存与 `agy usage --json` 中更新的一份；窗口到点后约 1.5 秒、缓存超 5 分钟或手动刷新时主动只读探测 |
| OpenAI API 赠额 | 可选启用；`ego lite` 运行时每 10 分钟自动只读同步官方额度发放记录，支持手动「同步账单」 |

## 常见问题

**周额度百分比没变，怎么确认是否刷新成功？**

查看 GPT · Codex 右侧的时间。「Codex 直读」表示本次从 Codex CLI 取得了周额度。「T3 缓存」表示当前显示的是 T3 的读数。如果直读失败且仍保留上次的直读结果，面板会显示「上次直读」和原时间。窗口到期后，旧百分比会变为「待刷新」。

**为什么今天的数字和 T3 的「过去 24 小时」不一样？**

菜单栏按本地自然日统计，T3 的「过去 24 小时」还可能包含昨天的记录。菜单栏只汇总有完整用量的已完成回合，正在执行以及用量缺失的回合会暂时缺席。

**API 赠额在到期日前用完后，为什么还能正确显示 `$0.00  已用完` 而不会报错？**

OpenAI 平台在赠额提前耗尽时会把该行状态从 `Available` 改为 `Inactive`。`v1.10.2` 采用两级分层匹配：优先匹配未过期的 `Available / Active` 赠额（保证换月当天新旧两笔同面值赠额并存时准确切到新赠额）；仅在当前无可用行时，匹配周期内余额严格为 `$0.00` 的已耗尽赠额，并拒绝任何非零 `Inactive` 记录。

**为什么以前 `Gemini · 5 小时` 到重置时间后会卡在「待刷新」好几分钟，现在不会了？**

T3 Code 自身的后台额度探测存在 5 分钟冷却（锁屏时还会暂停）。`v1.10.2` 增加了本机 `agy usage --json` 只读探测与重置点准时定时器：一旦重置时间到达或手动点击右上角刷新按钮，菜单栏会直接在一次性 `0700` 临时目录中查询最新额度，并在退出时立即销毁临时目录。

**以前装过反重力额度助手，还需要重新装吗？**

不需要。当前版本已原生支持直接从 T3 缓存和本机 `agy` CLI 读取额度。旧版已配置在 `~/.t3/userdata/settings.json` 中的 `http://127.0.0.1:<端口>/antigravity` 本机来源仍保留向后兼容。

## 命令行诊断、测试与从源码构建

已安装的应用内置只读命令行诊断参数，方便在终端直接核验各项数据源：

```bash
# 查看今日 / 近 7 天 / 近 30 天 Token 汇总与缓存额度快照
"/Applications/T3 Usage Bar.app/Contents/MacOS/T3UsageBar" --snapshot

# 查看 ChatGPT 积分与最近一次缓存的 OpenAI API 赠额读数
"/Applications/T3 Usage Bar.app/Contents/MacOS/T3UsageBar" --balances

# 立即通过本机 agy CLI 只读探测 Antigravity 四个额度窗口
"/Applications/T3 Usage Bar.app/Contents/MacOS/T3UsageBar" --sync-antigravity

# 立即通过 ego lite 同步一次 OpenAI 官方额度发放记录（需先配置项目摘要）
"/Applications/T3 Usage Bar.app/Contents/MacOS/T3UsageBar" --sync-billing
```

从源码构建通用安装包（需安装 Xcode 或 [Apple 命令行工具](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/)）：

```bash
./scripts/build.sh
```

构建脚本会在 `dist` 目录生成 `T3 Usage Bar.app`、通用 ZIP 与 `.sha256` 校验文件（若已有同名产物，可传入新目录如 `./scripts/build.sh dist/v1.10.3`）。

运行自动化单元测试（Node.js 账单匹配/页面状态测试 + Swift 额度解析/合并/重置边界测试）：

```bash
node --test Tests/ReadOpenAIBill.test.mjs

tmpdir="$(mktemp -d)" && trap 'rm -rf "$tmpdir"' EXIT
xcrun --sdk macosx swiftc -parse-as-library -emit-library -emit-module -enable-testing \
  -module-name UsageBar Sources/*.swift -lsqlite3 \
  -o "$tmpdir/libUsageBar.dylib" -emit-module-path "$tmpdir/UsageBar.swiftmodule"
xcrun --sdk macosx swiftc Tests/QuotaTests.swift -I "$tmpdir" -L "$tmpdir" -lUsageBar \
  -Xlinker -rpath -Xlinker "$tmpdir" -o "$tmpdir/QuotaTests" && "$tmpdir/QuotaTests"
```

## 本机数据与卸载

- **读取位置（全部只读，不修改 T3 数据）**：
  - `~/.t3/userdata/statev2.sqlite`（SQLite `SQLITE_OPEN_READONLY` 模式读取回合 Token 与缓存用量）
  - `~/.t3/caches/codex.json` 与 `~/.t3/caches/antigravity.json`（模型目录、登录状态与原生额度缓存）
  - Codex CLI 只读 RPC 与 Antigravity CLI `usage --json`（一次性 `0700` 临时目录，用完即删）
- **应用自身配置与缓存目录**：`~/Library/Application Support/T3 Usage Bar/`（目录权限 `0700`，文件权限 `0600`），仅在启用可选的 OpenAI 账单同步时存放 `openai-billing.json`（项目 SHA-256 摘要）与 `api-grant.json`（上次数字读数）。

卸载时，在菜单栏面板右下角点「退出」，将 `T3 Usage Bar.app` 移到废纸篓；如需彻底清除可选账单配置，一并删除 `~/Library/Application Support/T3 Usage Bar` 并在「系统设置 → 通用 → 登录项」移除登录项即可。

## 许可证

采用 [MIT 许可证](LICENSE)。再分发时请保留版权和许可声明。
