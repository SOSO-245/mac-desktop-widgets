# Mac Desktop Widgets & Cards

七款中文原生 Mac 桌面工具及桌面工具箱，涵盖家庭概览、万年历、Codex 重置、API 用量、VPN 实时卡片、Nikki 实时卡片和 Mac 实时监测。SwiftUI / AppKit / WidgetKit，macOS 14 及以上。


## 2026.12.17 · 八款 Mac 应用

[查看完整发行包与校验值](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.17-r1) · [安装方法](#安装) · [更新说明](docs/UPDATES.md)

七款独立卡片和工具箱共用 [ToolboxKit](shared/ToolboxKit/README.md)。卡片仅在布局变化时保存快照，兼容旧版工具箱。家庭概览、Mac 实时监测、万年历和 Codex 重置在窗口完全被遮挡时暂停动画。API 用量卡片在小时图没有 Gemini 读数时提供 7 天统计入口。

| 应用 | 下载 | 使用说明 |
| --- | --- | --- |
| 家庭概览 | [2.4.9](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/home-overview-macos.zip) | [说明](projects/home-overview) |
| API 用量卡片 | [1.5.5](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/api-usage-macos.zip) | [说明](projects/api-usage) |
| Codex 重置 | [1.5.5](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/codex-resets-macos.zip) | [说明](projects/codex-resets) |
| 桌面工具箱 | [1.2.3](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/desktop-toolbox-macos.zip) | [说明](projects/desktop-toolbox) |
| 万年历 | [1.5.3](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/lunar-calendar-macos.zip) | [说明](projects/lunar-calendar) |
| Mac 实时监测 | [1.3.8](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/mac-vitals-macos.zip) | [说明](projects/mac-vitals) |
| Nikki 实时卡片 | [1.4.5](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/nikki-card-macos.zip) | [说明](projects/nikki-card) |
| VPN 实时卡片 | [1.4.9](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/vpn-card-macos.zip) | [说明](projects/vpn-card) |

八款仍可独立运行。建议同期更新工具箱和需要的卡片。API 用量卡片的独立清单待补签，请先手动下载。应用为本地临时签名，未经过 Apple 公证。iPhone 版本保持不变。

## API 用量卡片 1.5.4 · 2026.12.16

[下载 Mac 安装包](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.16-api2/api-usage-macos.zip) · [设置说明](projects/api-usage) · [发布说明与校验值](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.16-api2)

- 修复部分项目在产生第一笔 Gemini 用量后出现的同步失败。同一笔输入命中多种配额限制时只计一次。
- 连接 Google Cloud Monitoring 后，卡片每 5 分钟同步项目用量，按模型及输出类型估算消耗，延迟上报的数据会自动补算。
- 在设置中同时校准赠金和预付余额。赠金耗尽后，红色负数显示已动用的预付款。实际金额以 Google 账单为准。

## 全套一致性更新与工具箱 1.2.2 · 2026.12.10

[下载本次增量包（v2026.12.10-r1）](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.10-r1) · [下载 Codex 重置 1.5.4](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.09-r4) · [下载 API 用量卡片 1.4.3](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.09-r1)

- **桌面工具箱 1.2.2**：正式上线「软件管理」与统一开机启动管理、按语义化版本优先的跨软件自动更新检查与 `arm64`/`x86_64` 通用二进制构建。
- **全套件协同对齐**：万年历 `1.5.2`、Nikki 实时卡片 `1.4.4`、FlClash 实时卡片 `1.4.8`、Mac 实时监测 `1.3.7` 统一补齐开机启动桥接与无 Xcode Command Line Tools 编译支持；家庭概览同步 `2.4.7` 脱敏冬装源码。

## API 用量卡片与重置监测更新 · 2026.12.09

[下载 Codex 重置 1.5.1](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.09-r2) · [下载 API 用量卡片 1.4.3](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.09-r1) · [桌面工具箱 1.2.1](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.11.05-layout)

- **Codex 重置 1.5.1（含 Scriptable 手机版 1.2.0）**：新增 Google Antigravity（反重力）全站配额重置监测与双平台切换键（`Codex` ⇄ `反重力`），支持双平台同色电纹与跨卡片冰青闪电特效；状态栏支持全部类型重置预告（明确计划、观察窗口、预测窗口）自动变色并按秒倒计时（双平台同时预告时双色并排显示）；手机版同步支持双平台同屏、单平台跨界提醒与 `Parameter` 独立固定。
- **API 用量卡片 1.4.3**：新增硅基流动官网本月账单自动同步（启动及每 30 分钟按北京时间核对），包含显示桌面时固定卡片与自定义统计周期功能；本轮补齐 `updates/api-usage.xml` 签名自动更新源。

## API 用量卡片与工具箱更新 · 2026.10.30

[下载 API 用量卡片 1.3.0](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.10.30-api3) · [桌面工具箱 1.0.3](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.10.30-api1)

新增 [API 用量卡片](projects/api-usage)：OpenAI 官方 API 本月费用、Token 与请求数，紫色柱状图支持 24小时/7天；DeepSeek 账户余额。点击平台数据进入官方网页。**这不是 ChatGPT/Codex 订阅套餐监测。** OpenAI 需要组织 Admin Key；硅基流动国内余额和月账单通过官网登录后手动缓存；DeepSeek 本月费用与 OpenAI 余额暂不可用，界面明确标注。首次需自行配置密钥。

桌面工具箱可统一管理 API 卡片尺寸、位置、显隐、毛玻璃与透明度；保留原有六款。API 卡片 1.3.0 支持独立签名自动更新、硅基网页登录及手动缓存，并改进三平台布局；工具箱仍手动更新。两款需要 Apple Silicon/macOS 14+，没有 WidgetKit 扩展。本次增量发布不替换下方旧全套安装包。

[下载安装包](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.10.28-r2) · [构建与使用](docs/BUILD.md) · [隐私与权限](docs/PRIVACY.md) · [第三方来源](THIRD-PARTY-NOTICES.md)

本次版本：[v2026.10.28-r2](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.10.28-r2)。六款工具与桌面工具箱的安装包、源码和校验清单见发布页。

| 项目 | 版本 | 主要功能 | 形式 | 发布架构 |
| --- | --- | --- | --- | --- |
| [家庭概览](projects/home-overview) | 2.4.7 | HA 家庭状态、实时功率、水面角色、11 月冬装和生日天气互动 | 应用＋实时卡片＋三尺寸小组件 | Apple Silicon |
| [万年历](projects/lunar-calendar) | 1.5.2 | 农历、节假日、生日、重复日程、天气、iCloud 文件夹同步；统一开机启动与设置 | 应用＋实时卡片＋三尺寸小组件 | Apple Silicon / Intel |
| [Codex 重置](projects/codex-resets) | 1.5.4 | Codex / Antigravity 双平台重置公告、全预告状态栏变色倒计时、同色电纹与联动（含手机版 1.2.3） | 应用＋实时卡片＋三尺寸小组件 | Apple Silicon / Intel |
| [API 用量卡片](projects/api-usage) | 1.5.4 | OpenAI 费用、OpenAI 与 Gemini 双色用量图、Gemini 赠金与预付余额、DeepSeek 余额、硅基流动月账单 | 应用＋实时卡片 | Apple Silicon |
| [VPN 实时卡片](projects/vpn-card) | 1.4.8 | FlClash / Shadowrocket 套餐、双向流量曲线、节点选择与测速；统一开机启动与设置 | 可拖动桌面卡片 | Apple Silicon / Intel |
| [Nikki 实时卡片](projects/nikki-card) | 1.4.4 | 旁路由流量、套餐、站点延迟、策略组/节点切换；统一开机启动、连接与显示设置 | 实时卡片＋三尺寸小组件 | Apple Silicon / Intel |
| [Mac 实时监测](projects/mac-vitals) | 1.3.7 | 系统功率估算、CPU、内存、温度、物理网卡网速、小鸭冬装与统一开机启动 | 实时卡片＋三尺寸小组件 | Apple Silicon |
| [桌面工具箱](projects/desktop-toolbox) | 1.2.2 | 软件管理、统一开机启动、全套软件跨应用更新检查、自动排列与统一外观 | 独立工具箱应用 | Apple Silicon / Intel |

家庭概览已按作者授权重新公开，仅发布脱敏源码和通用安装包，旧私人历史仍保留私有。合集包含六款工具与桌面工具箱。

[家庭概览](projects/home-overview)：HA 家庭状态、原生/动画双皮肤、黄鸭/白天鹅、实时功率水面与生日天气互动。Apple Silicon，macOS 14+；首次需自行配置 HA。

## 安装

1. 在 Releases 下载所需 ZIP，解压后将应用移入 `~/Applications` 或“应用程序”。
2. 这些包采用本地临时签名，**未经过 Apple 公证**。首次打开可能被 Gatekeeper 阻止；确认来源后按 macOS 提示在“隐私与安全性”中允许，或自行从源码构建。不需要关闭全局安全保护。
3. Nikki 需填写自己的服务器地址与密钥；按提示允许本地网络。没有内置任何人的账户、订阅或密钥。
4. 除 VPN 卡片外，其余五款可在桌面右键 → 编辑小组件中添加。实时卡片可从应用打开；菜单栏中的“设置…”进入统一设置，调整尺寸、显示、锁定和外观。隐藏后可在设置中恢复，重启保留。

## 每款独立的统一设置

六款仍是独立应用，各自只有一个设置窗口，沿用各自的配置和钥匙串条目。菜单栏“设置…”或 ⌘, 打开同一入口，按适用功能分为通用、桌面、菜单栏、连接/数据、更新等页面。显示选项即时生效并自动保存；服务器地址与令牌仍需在连接页明确保存。完整概览、日历编辑和节点选择保留为业务窗口。

菜单栏内容、文字、图标、配色和悬浮窗风格集中管理；桌面卡片尺寸、位置锁定、置顶、隐藏、背景材质与明暗在桌面页调整。更改设置不会迁移用户数据，也不会替用户启停 VPN 或修改旁路由监听。

## 使用特点

- 蓝紫玻璃配色；VPN / Nikki 大号卡片展示六站点，两行三列；电脑监测大号显示功率曲线及额外硬件数据。
- Codex 重置有明确计划时显示粉红倒计时，无计划时显示荧光绿的上次重置经过天数和小时。数据来自社区站点，**不是个人账号额度，也不是 OpenAI 官方工具**。
- 万年历桌面组件停止点选 30 秒后返回今日，主窗口/菜单栏为 60 秒；实际 WidgetKit 显示由系统调度。节假日每天北京时间零点尝试更新，启动/唤醒补查。
- Nikki 右上角 ⇄ 打开策略组与节点选择；“设置 → 菜单栏”可自由组合图标、名称、延迟、套餐、剩余额度、节点、上传和下载。
- VPN 中/大号卡片的 ⇄ 左键切换显示来源并打开对应客户端，右键打开节点选择；小号从菜单栏进入。打开列表自动测速，只有明确点击可选节点才请求切换。Shadowrocket 仅展示当前订阅，拒绝重名与信息占位节点。

## 范围与限制


VPN 卡片依赖已安装客户端；Shadowrocket 数据读取可能需要系统授权，接口兼容性随客户端版本变化。FlClash 节点操作使用已启用的本机控制接口；Shadowrocket 使用客户端选择 URL，并在发出前复核节点身份。两者均不启停 VPN。Nikki 是独立控制端，需要开启已有控制接口，程序不会修改路由器监听或防火墙。测速结果不代表流媒体/账号解锁状态。

WidgetKit 刷新频率由 macOS 决定；桌面实时卡片需要应用进程保持运行。登录启动为应用内可选功能，没有额外维护定时任务。发布包没有 Apple Developer ID / 公证；Intel 仅完成构建，未真机验收。真实通讯录/日历写入、登录重启和 Nikki 真实节点切换未作为自动测试执行。

## 开发

各应用独立运行。请保留完整仓库和 [ToolboxKit](shared/ToolboxKit/README.md)，在项目目录中运行 `python3 build.py` 构建，默认不安装。测试使用本机模拟服务和合成数据，不需要生产账户。完整命令见 [BUILD.md](docs/BUILD.md)。

原创代码以 [MIT](LICENSE) 开源；第三方依赖与数据遵循各自声明。项目与 Apple、OpenAI、Home Assistant、FlClash、Shadowrocket、Nikki 及测速站点没有隶属关系。站点小图标采用项目自行绘制的文字标记，不分发第三方品牌 Logo。

## 菜单栏自定义

六款都支持自选显示项目、文字模板、固定文字、分隔符、字号、每项颜色及图标（系统图标或彩色表情）。文字模板中的 `{值}` 保留动态数值，也可改为固定文字。从“设置 → 菜单栏”进入，更改自动保存，重启保留；“恢复原来的显示”回到原来的布局。VPN / Nikki 原有颜色设置和剩余额度圆环仍可用。

Nikki 在“编辑小组件”里搜索“Nikki 实时卡片”。小/中/大号显示套餐、节点、连接数、流量；大号另有六站点延迟。点击节点栏打开应用的选择窗口，不自动切换。供数应用须保持运行；本机只读接口只绑定 127.0.0.1:18765，无控制密钥或订阅地址。过期快照明确标记缓存，并隐藏旧速度与延迟。自动套餐按策略组最终节点匹配 provider，兼容订阅节点不在顶层列表的情况；同名节点跨订阅时不猜测，仍可手选。Shadowrocket 未提供可靠连接计数时显示“—”。

Mac 实时监测采用 MIT 开源 macmon v0.10.0 采集器，CPU 活跃占比、内存、功率和温度已在 Apple M4 核验。系统功率为 SMC 估算，不是插座实测，不包含外接显示器；没有传感器时显示芯片功率。卡片每秒更新；小组件每分钟请求，系统可能延后。仅绑定本机只读端口 18766；不上传数据。

应用内自检：启动、唤醒及每 15 分钟检查自身小组件注册，只在发现旧临时副本或安装版本变化时修复。不删除文件、不清空全局缓存、不重启桌面服务、不增加维护启动项；主应用需运行。

## 最新更新

- Mac 实时监测：功率曲线末端辉光、连续弧线、轻量双向网速指示、原创五档温度表情与风扇 RPM；90°C 起进入红色档。
- Codex 重置：小号展示最近重置时间，X 图标直达原帖。
- 万年历：贴边霜纹、蒲公英大风、间歇雷雨闪电；日期、天气曲线及原设置保留。
- [桌面工具箱](projects/desktop-toolbox)：混合尺寸预览排列、确认后应用、统一透明度与明暗。工具箱更新方式见[更新机制](docs/UPDATES.md)。


本版已整合六款独立设置窗口、VPN 节点选择与测速、天气动效、家庭功率水波和桌面排列；详见 [更新记录](CHANGELOG.md)。

[v2026.10.25-r6](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.10.25-r6) 为六款加入每天自动检查、菜单栏更新提示和可选自动安装。未安装过带自动更新功能的版本时，先手动安装当前最新版，之后可从“软件更新”操作；详细说明见 [更新机制](docs/UPDATES.md)。

Mac 监测、Nikki、VPN、Codex 重置左键菜单栏显示单张悬浮卡片，点击外部或 Esc 收起；右键保留原设置菜单。Nikki/VPN 重开卡片复用站点测速结果，未到期不重复测速。重置卡片修正边框裁切。

新增 [iPhone/iPad Scriptable 重置组件](projects/codex-resets/scriptable)，支持手动确认更新、文件校验与备份。所有六款 Mac ZIP 均从脱敏公开源码重新构建，安装前后保留本机私人配置。完整记录见 [CHANGELOG](CHANGELOG.md)。

## 桌面工具箱

新增可选的 [桌面工具箱](projects/desktop-toolbox)：六款卡片仍独立运行，统一入口可打开设置、管理显示、混合尺寸排列。左侧先模拟，确认后才执行；支持统一毛玻璃、明暗、背景透明度，以及恢复上次位置。系统 WidgetKit 小组件不参与排列。

本轮：家庭概览 2.4.3、Mac 实时监测 1.3.5、万年历 1.4.9、Codex 重置 1.4.3、VPN 卡片 1.4.3、Nikki 1.3.3、桌面工具箱 1.0.2。Nikki 默认每小时更新当前匹配的订阅，可关闭或调整；Shadowrocket 点击网速会说明当前仅有隧道总速率。


## 2026-10-30 工具箱统一更新

[下载桌面工具箱 1.1.0 与 Nikki 1.4.0](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.10.30-suite1)。工具箱支持取消勾选后应用隐藏、避让保留原位卡片、全套检查与选择更新。[API 1.3.0](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.10.30-api3) 支持硅基网页登录缓存。其他工具使用原有完整合集下载。


## 2026-11-01

[下载 API 1.4.0、Nikki 1.4.1 与 VPN 1.4.4](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.11.01-r1)。API 新增自定义统计周期/手动额度，本版须手动安装，原更新签名公钥与旧清单保持不变；Nikki/VPN 新增同刻双范围曲线，支持原自动更新。


[VPN 1.4.5 节点与延迟修复](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.11.01-r2) 为单软件增量修复，包含此前双范围曲线；API与Nikki继续使用r1下载。
