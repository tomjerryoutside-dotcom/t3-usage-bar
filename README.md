# T3 用量栏

在 Mac 菜单栏看 Codex 和 Antigravity（反重力）还剩多少额度、多久重置。点开五柱图标，还能看两个提供方的 Token 用量、缓存命中率和实际用过的模型。

**[下载 v1.9.3 通用安装包](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.9.3/T3-Usage-Bar-v1.9.3-macOS-universal.zip)**　·　[所有版本](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases)　·　[MIT 许可证](LICENSE)

## 安装和升级

1. 在同一台 Mac 上打开 T3 Code，登录要使用的提供方。完成一次对话后，T3 会开始记录用量。
2. 下载上面的 ZIP，解压后将 `T3 Usage Bar.app` 拖入「应用程序」。升级时，先从旧版面板右下角点「退出」，再替换旧版。
3. 双击打开应用。点击屏幕上方的五柱图标即可查看面板。要随登录启动，可在「系统设置 → 通用 → 登录项」里添加应用。

使用 T3 原生额度时，只需安装这个 App。它会读取本机已有的 T3 数据，无需另填 API 密钥、运行脚本或安装浏览器扩展。

<details>
<summary>首次打开遇到系统提示，或想校验下载包</summary>

发布包使用临时签名，尚未经过 Apple 公证。若 macOS 提示无法验证开发者，请先核对来源与校验值，再参照 [Apple 的首次打开说明](https://support.apple.com/zh-cn/102445)操作。

下载 [SHA-256 校验文件](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.9.3/T3-Usage-Bar-v1.9.3-macOS-universal.zip.sha256)，和 ZIP 放在同一目录。在终端进入该目录后运行下面的命令，结果为 `OK` 表示文件与发布包一致。

```bash
shasum -a 256 -c T3-Usage-Bar-v1.9.3-macOS-universal.zip.sha256
```

</details>

## 界面截图

| 今日 · 按小时 | 近 30 天 · 按天 |
| :---: | :---: |
| [![今日面板，按小时显示用量，明细含 GPT-6.3 Astra](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.9.3/today.png)](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.9.3/today.png) | [![近 30 天面板，按天显示用量并列出用过的模型](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.9.3/month.png)](https://github.com/tomjerryoutside-dotcom/t3-usage-bar/releases/download/v1.9.3/month.png) |

点击图片可查看原图。两张图使用同一台 Mac 的本机记录，时段不同，模型列表也会变化。

## 怎么读面板

**五柱图标**从左到右对应额度面板从上到下的顺序。柱子越高，剩余额度越多。将鼠标停在图标上可看精确百分比。本机同时收到两组订阅数据时，常见顺序为 Codex 周额度、Gemini 5 小时、Gemini 周额度、Claude/GPT 共享 5 小时、Claude/GPT 共享周额度。实际窗口由 T3 回报。

**订阅额度**显示剩余比例和分钟级倒计时。上方时间是该提供方最近一次额度读数的时间。到达重置时间后，面板等候新读数。提供方未给出重置时间时会直接标注。

**用量与缓存**按本机时区和回合完成时间统计。「今日」从本地零点起按小时显示，近 7 天和近 30 天都包含今天，按自然日显示。鼠标停在柱子上可查看具体用量。

- 总 Token 等于输入加输出。缓存输入已经计入输入。
- 缓存命中率等于缓存输入之和除以有缓存统计的输入之和。缺少数据时会显示短横线。
- 额度和 Token 用量各有自己的统计周期。切换日期会改变用量图和模型明细，订阅额度始终展示最新读数。

**模型明细**按提供方分组，最近用过的排在前面。新模型完成回合并写入完整用量后，下一次刷新就会出现。同一模型的反重力思考档位在能确认基础模型时合并统计。旧版记录缺少实际执行模型时，使用该回合选定的模型。

## 适配范围

| 项目 | 说明 |
| --- | --- |
| 系统和芯片 | macOS 13 及以上，通用安装包支持 Apple 芯片和 Intel 两种架构 |
| 验证环境 | Apple 芯片 Mac，macOS 26.6.2，T3 Code 0.1.16。Intel 架构通过 Rosetta 验证了用量读取 |
| 数据范围 | 本机默认的 `~/.t3` 目录，当前支持 Codex 与 Antigravity。其他 T3 版本能否使用取决于缓存和数据库格式 |
| 订阅信息 | 优先使用 T3 原生额度缓存。套餐名和可用额度窗口以 T3 实际返回的字段为准 |
| 更新频率 | 打开面板时刷新，运行期间每分钟重读一次。右上角刷新按钮可以立即重读 |

## 常见问题

**为什么今天的数字和 T3 的「过去 24 小时」不一样？**

菜单栏按本地自然日统计，T3 的「过去 24 小时」还可能包含昨天的记录。菜单栏只汇总有完整用量的已完成回合，正在执行以及用量缺失的回合会暂时缺席。

**有用量，为什么订阅额度或套餐名为空？**

先在 T3 Code 的「用量 → 限制」确认对应账号是否有额度数据，再点面板刷新。T3 原生缓存有时只提供额度和重置时间，Google One 的 5× 或 20× 档位需要来源明确提供。

**以前装过反重力额度助手，还需要重新装吗？**

T3 已能显示原生订阅额度时，直接使用原生数据即可。旧版用户已启用的本机 HTTP 额度来源仍可作为后备。仅在原生反重力额度缺失时，应用才会尝试读取 T3 已配置的 `http://127.0.0.1:<端口>/antigravity`。

## 本机数据与卸载

应用通过只读连接查询 `~/.t3/userdata/statev2.sqlite`，并从 `~/.t3/caches` 读取提供方的额度和模型目录。使用旧版后备来源时，应用还会查看 T3 的本机额度源配置。日常查看用量无需向模型发送请求。

卸载时，在菜单栏面板点「退出」，然后把应用移到废纸篓。曾手动加入登录项的用户可同时移除对应登录项。

## 从源码构建

安装 Xcode 或 [Apple 命令行工具](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/)，在仓库根目录运行下面的命令。

```bash
./scripts/build.sh
```

构建脚本会在 `dist` 目录生成应用、通用 ZIP 和 SHA-256 校验文件。如果已有同名产物，可指定新的输出目录，例如 `./scripts/build.sh dist/rebuild`。

## 许可证

采用 [MIT 许可证](LICENSE)。再分发时请保留版权和许可声明。
