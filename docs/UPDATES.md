# 软件更新

## 2026-12-17 新版

[八款独立安装包](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.17-r1)都提升了版本号和构建号。七款采用套件更新密钥。API 用量卡片 1.5.5 使用独立密钥，签名清单同步前请从发行页手动下载。安装包未经过 Apple 公证。原有软件内更新继续验证签名。实际可用版本由当前在线清单决定。

## 2026-12-17 发版前历史核验

按 [main 的 b23879e](https://github.com/SOSO-245/mac-desktop-widgets/commit/b23879e554602bace34da4d83fd15ec51f1c0376) 和各应用最近发布的稳定版 ZIP 核对，8 份现有 Sparkle 清单及所指安装包均通过 Ed25519 验签。下列 7 个新安装包已公开，软件内更新仍指向旧版。可从表中相应发行页手动下载。

| 应用 | 软件内更新 | 最新公开安装包 | 已发布标签 |
| --- | --- | --- | --- |
| API 用量 | 1.4.3 | 1.5.4 | [v2026.12.16-api2](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.16-api2) |
| Codex 重置 | 1.4.4 | 1.5.4 | [v2026.12.09-r4](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.09-r4) |
| 桌面工具箱 | 1.2.1 | 1.2.2 | [v2026.12.10-r1](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.10-r1) |
| 万年历 | 1.5.1 | 1.5.2 | [v2026.12.10-r1](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.10-r1) |
| Mac 实时监测 | 1.3.6 | 1.3.7 | [v2026.12.10-r1](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.10-r1) |
| Nikki | 1.4.3 | 1.4.4 | [v2026.12.10-r1](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.10-r1) |
| VPN 实时卡片 | 1.4.7 | 1.4.8 | [v2026.12.10-r1](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.10-r1) |

家庭概览的公开清单与[最近公开安装包 2.4.6](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.11.05-layout) 一致。2.4.7 只有公开源码，不列入补签。后续版本以实时预检为准。

## 发布前只读核验

在 macOS 上用 Python 3 和带 CryptoKit 的 Swift 工具链，从可信的公开仓库根目录执行以下命令。

```sh
python3 -B scripts/test_release_preflight.py
python3 -B scripts/release_preflight.py
```

第一条执行离线回归。第二条匿名读取 GitHub 的 main 提交、文件树和分页 Release 列表。脚本校验提交中的版本、更新配置和 XML，按发布时间为每款应用分别查找最新稳定版 `<项目名>-macos.zip`，忽略草稿和预发布版本。脚本只读取公开数据，不访问签名账号、不写清单、不安装、不上传。

- 默认在内存读取清单指向和最新发布的 ZIP，逐包比对 GitHub 附件链接、大小、SHA256、主程序标识、版本、构建号、内嵌公钥、更新地址和校验开关。已留存原包时可重复追加 `--assets "标签=对应目录"`，例如 `--assets "v2026.12.10-r1=/path/to/release"`，仍逐包校验线上摘要。指定目录缺包或校验失败时停止该项目的判断。
- 使用本地配置与 main 逐字节匹配的公钥，核验 XML 及其引用 ZIP 的 Ed25519 签名。未收入清单的新版只核对元数据、摘要和内嵌配置。这里不执行 Apple 代码签名、架构、隐私或真机安装检查。
- 退出码 `0` 表示清单与公开包一致，`2` 表示存在待补签项，`1` 表示预检失败。校验异常优先于待补签。遇到摘要不符、版本或构建号回退、重复构建、签名错误、元数据缺失等异常，先排查原因。
- 离线复核可加 `--offline 目录`，并用 `--assets` 提供所有涉及标签的原包。目录内须有 GitHub REST 的 `commits/main` 响应 `main.json`、该提交对应的递归 Git 树 `tree.json` 和每页 100 条的 `releases.json`、`releases-2.json` 等，直至末页不足 100 条。若本地构建脚本或 XML 与该提交有差异，按仓库相对路径提供对应原文件。离线结果只代表该快照。

**补签时保留原包、原标签和原公钥。** 先核验完整 ZIP 和发布记录，按标签及公钥指纹分组。API 使用独立公钥，其他 7 款共用套件公钥。仅在持有对应原密钥的 Mac 上对已确认的应用和标签签名，逐项验签、复核 XML 差异后再发布清单。不要重建、重传或替换已公开的附件。发布清单后重新在线核验。

## 用户设置

API 用量卡片 1.5.5 可从 [GitHub Release](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.17-r1) 下载。菜单栏右键 → 设置与 API 连接 → 软件更新，可检查独立的签名更新清单。应用默认每天检查一次。若清单尚未包含此版本，请下载对应安装包并退出旧版后替换。Google 用量同步与软件更新相互独立。

其他 Mac 卡片从菜单栏“设置…”进入“软件更新”或“更新与版本”页。默认每天自动检查；有新版本时出现绿色小点，不抢焦点。可手动检查，也可勾选“自动下载并在退出时安装”；自动安装默认关闭。应用须运行且可访问 GitHub，休眠和网络不可用会延后，不添加维护定时任务。

自动更新从 2026.10.25-r6 起提供；更早且未带更新功能的旧版需要先手动安装一次。更新只替换应用包，保留本机配置、钥匙串项目、生日、日程、卡片位置和登录启动偏好。应用使用原 bundle identifier；不要同时运行不同目录的多个副本。

## 验证与限制

采用固定 Sparkle 2.10.0；更新清单 XML 与 ZIP 均使用 Ed25519 签名，应用内嵌公钥，要求提取前验证。签名失败不会替换旧程序。私钥只留在发布者的钥匙串，不在仓库、构建包或日志中。关闭 Sparkle 系统信息上传。

目前仍为临时应用签名，未完成 Developer ID 签名与 Apple 公证。更新签名验证发行来源，并不能让 macOS 永久保留其他应用共享数据权限；系统仍可能要求重新确认已有权限。更新过程不会代授权、启停 VPN、切换节点或修改路由；VPN/Nikki 的节点选择仍需用户在业务窗口明确操作。

## 手机

[Scriptable 版](../projects/codex-resets/scriptable)需要先手动安装 1.1.0。以后在 Scriptable 运行脚本 → 检查脚本更新，确认后下载。校验固定 GitHub 来源、版本和 SHA256，保留旧脚本备份，失败恢复原文件。手机使用 HTTPS 清单与摘要校验，不宣称具有 Mac 版的独立 Ed25519 验签；组件后台不自动覆盖脚本。

## 新版构建与发布维护

API 卡片单独发布：先运行 `python3 scripts/build_release.py --output <输出目录> --projects api-usage`；然后 `python3 scripts/sign_api_release.py --assets <输出目录> --check-only`，核验后加 `--tag <新标签> --account <本机 API 签名账号>` 签名。此脚本检查公钥对应关系，只更新 `updates/api-usage.xml`；不修改其他工具的发行密钥或清单。先上传安装包并验证下载摘要，再发布清单。

1. 修改公开源码并更新版本，运行 `python3 scripts/sync_shared_settings.py` 同步共用副本后，从脱敏工作树执行 `scripts/build_release.py`。完整 Xcode 是正常构建路径。受控 CLT 构建须使用已固定 SHA256 的公开安装包作为资源来源，复核系统小组件相关实现与元数据兼容性，只重编公开主程序；记录来源、源码摘要和保留的 WidgetKit 负载，不使用已安装应用。
2. 执行源码、包内容、解压后严格应用签名和架构检查。核对主程序与小组件的版本/build 一致，更新公钥与 feed 对应，并确认本机签名账号的公钥与应用内嵌公钥一致；禁止导出私钥或复制用户配置、实体映射和缓存。最终 ZIP 不得再改动。
3. 先执行 `python3 scripts/sign_release.py --assets <输出目录> --check-only`，只读检查六款 manifest、ZIP 摘要/CRC、身份、更新配置及主程序/小组件版本；此模式不调用签名工具、不访问钥匙串、不改清单，也不替代第 2 步的应用签名与实机检查。
4. 使用 `python3 scripts/sign_release.py --assets <输出目录> --tag <新标签> --account <本机签名账号>` 生成六款 Mac feed。私钥仅由 Sparkle 工具从钥匙串使用，不导出。脚本先验证全部包，再签名并验证临时 XML，全部成功后替换更新清单；默认保持手机 feed 不变。仅手机也有明确发布内容时加 `--include-scriptable`。
5. 先上传对应 GitHub Release 附件并核对下载摘要，再公开指向它们的更新清单与标签源码；保持文件名和签名一致。修改 ZIP 后必须重新签名，不可将没有实际附件的 feed 当作已发布。发布前将 README/CHANGELOG 的待发布状态更新为实际标签与验证结果。
6. 新维护者须使用自己的签名账号、公钥和发行地址，不应继续使用本仓库公钥发布自己的构建。

`shared/settings` 维护共用设置、菜单栏和浮窗。更新界面直接使用 `shared/ToolboxKit/Adapters/AppUpdater.swift`，不再复制到应用目录。构建依赖归档固定 SHA256；完整源码仍可独立构建。更新集成测试仍见 `shared/updater/Tests`，使用独立临时应用和测试钥匙串账号，不触及六款真实应用。

家庭概览已重新纳入公开发布，但只接受脱敏构建；旧私有历史不公开。manifest 包含六款可更新应用和可选桌面工具箱。

桌面工具箱自 1.1.0 起提供自己的 Sparkle 自动更新和全套软件检查列表。更新选择独立于桌面显示选择；支持全选、每天检查所选、逐个确认签名更新。批量流程先退出目标软件避免并发安装，取消或完成后恢复原来运行的目标；工具箱自身最后更新。未安装软件不自动安装。首版需手动安装一次。
