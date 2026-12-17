# API 用量卡片 1.5.5

[Mac 1.5.5 下载](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/api-usage-macos.zip) · [本次变更](../../CHANGELOG.md)

在 Mac 桌面查看 OpenAI 本期费用、Gemini 赠金与预付余额、DeepSeek 余额和硅基流动账单。底部用紫色和橙色并列展示 OpenAI 与 Gemini 的 Token 用量。每个平台都可以单独配置。

<p>
  <img src="Assets/Previews/gemini-sample.png" width="344" alt="模拟数据，Gemini 赠金和预付余额分别显示，底部是双色 Token 柱状图">
  <img src="Assets/Previews/debit-sample.png" width="344" alt="模拟数据，赠金归零后，红色负数表示已动用的预付款">
</p>

上图均为模拟数据。**Google Cloud Monitoring 提供项目用量。卡片根据用量和你确认的起始余额估算剩余金额。** 结算以 AI Studio 账单为准。卡片不会发起付费模型调用或拦截 API 请求。

当前小时图没有 Gemini 采样、近 7 天有记录时，点击 Gemini 旁的「7天」可查看周统计。统计按 UTC 对齐，缺失与明确上报 0 分开显示。软件内更新沿用独立签名，清单未同步期间请手动安装。

## 安装

适用于 Apple 芯片 Mac 和 macOS 14 及以上版本。[下载 1.5.5](https://github.com/SOSO-245/mac-desktop-widgets/releases/download/v2026.12.17-r1/api-usage-macos.zip)，退出旧版后解压并替换应用。首次启动见[仓库安装指南](../../README.md#安装)。应用采用本地签名，未经 Apple 公证。

右键菜单栏图标选择「设置与 API 连接…」，也可以直接点击桌面上的 Gemini 金额。桌面卡片随应用运行，退出后停止刷新。

## 首次连接 Google

1. 在 [AI Studio 项目页](https://aistudio.google.com/projects) 核对项目 ID。打开[账单](https://aistudio.google.com/billing)，核对结算账号、符合条件的 GCP 赠金和预付余额。多个项目可能共用一个结算账号。
2. 在「Google Gemini · AI Studio → 手动校准余额」选择日元或美元，填写同一时点的两笔金额，点「同时校准」。仅确认赠金耗尽时才填 0。只看手动余额可以跳过接下来的授权步骤。
3. 确认目标项目已启用 [Cloud Monitoring API](https://console.cloud.google.com/apis/library/monitoring.googleapis.com)，再从下表选择一种连接方式。两种方式仅请求 `monitoring.read`，无需提供生成用的 Gemini API Key。
4. 点「立即同步」并检查「用量最后同步」。之后每 5 分钟刷新一次。用量图提供 24 小时和 7 天两个窗口，按 UTC 对齐。悬停可查看具体计数，横线表示尚无统计。

| 连接方式 | 操作 |
| --- | --- |
| 专用服务账号 | 仅在目标项目授予 [Monitoring Viewer](https://docs.cloud.google.com/monitoring/access-control)。点「导入服务账号 JSON…」，项目 ID 留空时采用文件内的项目。卡片先验证只读连接，再保存到本机钥匙串。重启验证通过后请移除临时私钥文件。不要上传、转发或提交该 JSON。 |
| 桌面 OAuth | 填写目标项目 ID 或项目号，点「OAuth 授权…」，选择自己的 [Google Auth Platform 桌面客户端](https://console.cloud.google.com/auth/clients) JSON，在系统浏览器确认。处于外部测试模式时，刷新令牌[通常 7 天后过期](https://developers.google.com/identity/protocols/oauth2#expiration)。 |

「断开连接」会移除本机的授权和当前趋势，保留校准金额。换项目时请再次确认结算账号。撤销云端权限需要另行管理服务账号密钥或 [Google 账号连接](https://myaccount.google.com/connections)。

## 如何看余额

有正数预付余额时，符合条件的赠金按 [Google 抵扣规则](https://ai.google.dev/gemini-api/docs/billing#cloud-credits-prepay) 优先消耗。卡片先显示赠金，副行保留预付余额。赠金归零后，红色负数表示相对预付基准的净减少额。比如基准为 JP¥3,200，现余 JP¥3,000，主数字显示 **−JP¥200**。这表示已经使用 200 日元预付款。

- 首次同时校准时使用正的预付余额作为基准。充值后可勾选「充值后将本次预付余额设为新基准」。遇到退款、赠金到期或其他项目共享账单的情况，请重新校准。
- 根据 [GenerateContent 监测数据](https://docs.cloud.google.com/monitoring/api/metrics_gcp_d_h#generativelanguage) 和[模型标准价格](https://ai.google.dev/gemini-api/docs/pricing)估算输入、文本、图像等费用。「估算规则和汇率」可调整日元换算。缓存、长上下文、批量调用、搜索工具、税费等可能造成差异。
- 近期数据按小时与模型重算。重复配额不会叠加，迟报的数据可补入。超过 30 天的缺口需重新校准。只有免费档输入的时段不估扣余额，缺少价格或用量不完整时请查看设置提示。
- 在 AI Studio 网页生成内容时，请结合[当前会话的付费密钥选择](https://ai.google.dev/gemini-api/docs/billing#is-AI-Studio-free)和[项目用量页](https://aistudio.google.com/usage)判断是否计入项目。对话页显示的上下文 Token 不能直接当作账单。
- 日元赠金剩余不超过 JP¥1,000、赠金用尽或预付开始减少时有提示。监测和结算都可能延迟，提醒不能阻止扣费。

## 可选的本机日元导入

[导入官网余额.py](导入官网余额.py) 只将两笔已经核实的日元金额与时间写到本机。运行 `python3 导入官网余额.py --help` 查看参数。脚本无需登录，也不读取网页或凭据。卡片启动、手动刷新及运行期间每分钟检查一次文件，仅接受更新且完整的记录。导入后会从该时点重新估算。

## 其他平台

| 平台 | 连接与数据 |
| --- | --- |
| OpenAI | 用组织 Admin Key 分别读取[费用](https://developers.openai.com/api/reference/resources/admin/subresources/organization/subresources/usage/methods/costs)和 [Responses / Chat Completions 用量](https://developers.openai.com/api/reference/resources/admin/subresources/organization/subresources/usage/methods/completions)。输入 Token 已含缓存。可自定义 UTC 统计周期和到账额度，「估算余」按手动额度减本期费用计算。 |
| DeepSeek | 用普通 API Key 查询[账户余额](https://api-docs.deepseek.com/api/get-user-balance/)，按币种分列，历史用量请到官网查看。 |
| 硅基流动国内站 | 在应用的官网登录窗口登录并保存会话。余额可手动缓存，应用启动及运行期间约每 30 分钟核对北京时间的本月账单。 |

## 数据与构建

应用不会发起付费模型调用，也不会读取 ChatGPT 或 Codex 的订阅和会话。凭据保存在本机钥匙串，费用、余额和用量缓存留在本机。详情见[数据与权限](../../docs/PRIVACY.md)。

在本目录运行 `python3 test.py` 执行隔离测试，运行 `python3 build.py` 构建应用与 ZIP。估算逻辑见 [GeminiEstimate.swift](Sources/GeminiEstimate.swift)，余额和缓存见 [GeminiStore.swift](Sources/GeminiStore.swift)，用量读取见 [GoogleMonitoring.swift](Sources/GoogleMonitoring.swift)，双色图见 [UsageBars.swift](Sources/UsageBars.swift)。

设计参考 [CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/openai.md) 的数据分层和 [OpenUsage](https://github.com/janekbaraniewski/openusage) 的余额能力边界。硅基流动接口变更见[官方更新记录](https://docs.siliconflow.cn/docs/release-notes/overview)。

---

以下为历史版本记录。当前功能与配置请以上方 1.5.5 说明为准。

## 1.0.0 交付状态（2026-10-30）
- 已生成 Apple Silicon / macOS 14+ 应用和 ZIP；本机启动、设置窗口和中/大号切换已验证。
- 23 项隔离接口检查通过：UTC 月份、分页、币种隔离、精确金额求和、缓存 Token 不重复计数、权限/限流/重定向错误、缺字段拒绝、主机及 TLS 限制、缓存往返等。
- 三档示例图已渲染检查，金额仅为示例；首次真实运行显示待连接。
- 最终 ZIP 解压后通过完整签名检查。桌面云同步会添加扩展属性，构建脚本已在复制后清除并验证。
- 未配置真实账号，真实 API 数据、钥匙串实际授权、登录启动、桌面拖动手感和跨屏浮窗位置未做账号/人工验证。
- 本轮未安装到系统应用程序目录，未发布 GitHub，也未启用登录启动。可将应用拖入「应用程序」后开启登录启动。
- 左键点击菜单栏打开卡片，右键打开设置菜单。解锁后拖动卡片左上标题移动；刷新/锁定按钮保持可点击。
- 当前不是三家全功能接入：OpenAI 余额、DeepSeek 历史用量、硅基流动国内自动查询未提供。


## 1.1.0 · 趋势、官网入口与工具箱

- 本月费用与余额分别展示。OpenAI 使用官方 Costs API 日费用；柱状图为 Responses / Chat Completions 的 Token 消耗，不是小时费用。输入包含缓存，不重复累加。
- 点击 24小时 / 7天切换柱状图；前者按小时（含当前不完整小时），后者按 UTC 日（含今天），跨月也保持完整时间范围。切换只读取缓存，不重复请求。缺失统计不伪造为零。
- 点击 OpenAI 金额进入官方用量页；点击 DeepSeek 数据进入官方用量页；硅基流动进入国内控制台。链接不包含密钥，登录由用户完成。
- DeepSeek 本月费用与硅基流动余额/月费用暂没有可用官方接口，仅显示「官网查询」，不使用余额差额估算。OpenAI 余额仍不支持。
- 桌面工具箱 1.0.3 已加入本应用。支持 164×164、344×164、344×344、位置/显隐、毛玻璃、明暗、透明度、吸附和排列回执。仅分享布局元数据，不分享密钥或费用。
- 本地测试：31 项接口测试、11 项隔离桥接测试；工具箱 262 项布局、20 项选择/草稿测试通过。界面示例不代表实际账号用量。
- 应用与工具箱目前手动更新。没有宣称支持 WidgetKit 或三家完整自动账单查询。

- 最终横线采用与柱状图一致的紫色、1.2 pt 高度。本机已验证真实 API 读取、24小时/7天切换及工具箱识别；官网查询入口保留，不接入浏览器登录态。

## 2026-10-30 本机正式安装

已从本地最终 1.1.0 ZIP（build 20261030091215）干净解压安装到 `~/Applications/API用量卡片.app`，解压后和安装后完整严格签名检查通过。配套桌面工具箱升级到 1.0.3，真实界面已显示 API 用量入口与已运行状态。首次打开连接设置目前未连接账号；本次没有读取或搬运其他软件密钥，没有启用登录启动。安装步骤未改原草稿和排列，安装后用户自行操作不作回滚。

安装记录与旧工具箱备份见 `安装记录/20261030-104049/`。本轮只安装现有构建，未修改应用源码或上传 GitHub。

## 1.2.0 · 软件更新与当日费用

- 设置窗口新增“软件更新”。运行时默认每天检查；可手动检查，也可开启“自动下载并在退出时安装”（默认关闭）。没有额外后台任务。
- 使用 Sparkle 2.10.0、独立更新清单与公钥；XML 和安装包都要求验签，关闭系统信息上传。保留连接、卡片位置和外观。旧版需先手动安装一次 1.2.0。
- 修复 Costs 日桶请求截断当天费用的问题：费用查询结束时间对齐下一 UTC 零点，Token 查询仍截止当前时间。平台账单仍可能有延迟。
- 数据默认每 5 分钟刷新，可选 1/5/15/30 分钟；与软件版本检查分开。
- 41 项隔离 API 检查、11 项工具箱桥接检查通过，覆盖日/月边界。
- 发布签名使用 `scripts/sign_api_release.py`，仅操作 API 卡片；私钥留在发布者本机钥匙串。


发布与本机安装已完成：1.2.0 / 20261030110750。发布地址：https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.10.30-api2 。四个下载文件摘要、远端更新清单与安装包签名已核验，软件内检查更新确认当前最新版。原连接和外观保留。完整发布记录见同工作区 开源发布/2026-10-30-API自动更新/WORK_HANDOFF.md。


## 硅基流动网页登录与缓存（1.3.0，本机验证中）
设置中打开独立的官网登录窗口。WebKit 使用临时数据存储；用户完成登录后按“保存登录”，仅保留官网第一方 Secure/HttpOnly 会话 Cookie 到本应用钥匙串 `siliconflow.web.session.v1`，不读取密码、不导出到文件或日志。不访问浏览器凭据、localStorage、API 密钥页或非公开账单接口。

当前采用网页显示值缓存：进入“余额充值”读取余额，进入“费用明细”选择“按月”、无产品筛选，点击“缓存当前账单”。缓存分别保存余额、账单月份、币种和读取时间；来源是官网当前页面显示值，并非官方实时账单 API。字段重复、币种混杂、按天/筛选后的账单或登录失败均拒绝更新缓存。OpenAI/DeepSeek 原来的定时刷新不变，硅基首版手动读取。

“退出并清除登录”删除本应用硅基会话、替换临时网页存储，并清空对应数字缓存。每次保存/读取均使用代次标记，清除之后不接受旧回调。41 API、11 桥接、19 硅基缓存/歧义检查通过；安装包严格验签通过。旧应用回滚 ZIP 仍在本项目安装记录的硅基网页登录目录，此轮未发布 GitHub。

后续实机验收已完成：官网登录会话在重启后恢复；余额与按月账单均成功读取并缓存，缓存与登录凭据分离。1.3.0 同时采用 OpenAI 上方整行、DeepSeek/硅基流动下方左右两栏布局；大卡尺寸保持 344×344。底板、原生毛玻璃和宿主裁剪统一圆角，去除窗体阴影双轮廓；三尺寸示例预览已检查。数字缓存通过重装保留检查，11 项隔离登录策略检查通过且不访问真实钥匙串。此轮仅本机安装，尚未发布 GitHub。

最终布局补充：中号为 OpenAI 左栏，右栏上下展示 DeepSeek/硅基流动；两处余额统一 20pt medium rounded 与 24pt 固定行高。边框以 FlClash 当前实现为准，统一 28pt continuous、白色24%透明度0.65pt描边和原生阴影；宿主遮罩使用与 SwiftUI 完全相同的连续圆角路径，覆盖前述临时圆形圆角/无阴影方案。


2026-10-30 本轮按重写版本重新安装：1.3.0 / 20261030142337。安装前旧版分别为 API 1.1.0、Nikki 1.3.3；以本轮实际安装元数据为准。ZIP 解压及安装后严格验签通过，原连接与布局保留；桌面工具箱尺寸、位置和外观命令实测通过，测试后恢复原布局。本轮未发布。

2026-10-30 登录未显示问题核验：登录会话正常；原版本保存登录不会自动缓存余额/账单。已在应用内官网余额页执行缓存，并进入无产品过滤的按月费用页缓存当月账单；本机缓存两字段存在。数据为官网页面最近手动读取值，非自动实时余额。未改变登录实现，本轮未发布。

## 1.4.0 · 自定义统计周期与手动额度

OpenAI 设置新增“统计周期与到账额度”：每月起始日（1–31，短月自动取月末）、之后每期美元额度、首次实际到账日和首次额度。保存后重新查询本期 Costs 和 Token；24小时/7天柱状图仍保持原有滚动范围。首次额度只在首次周期生效，下一周期自动使用常规额度，不自动累计未用额度。共享源码和安装包没有预置用户个人到账记录；个人设置只保存在本应用偏好。

Costs 按 UTC 日分桶，无法精确切开到账当日的小时，界面明确注明。费用与“额度−本期费用”的估算剩余分别显示；估算不是官方账户余额，不推算抵扣顺序、其他余额或退款。项目筛选下不估算全账户剩余。未读到费用时显示未知，切换周期隔离旧缓存。

2026-11-01 官方文档复核：Costs 提供组织费用，API credits 指南引导在 API Platform Billing / Credit grants 查看额度，当前未找到受支持的公开余额查询端点。保留官网额度入口，没有向未记录的账单内部接口发送密钥。

- https://developers.openai.com/api/reference/resources/admin/subresources/organization/subresources/usage/methods/costs
- https://developers.openai.com/api/docs/guides/chatgpt-api-credits

26项新增周期/首次到账/跨年与短月/精确金额回归通过；原41项API、11项桥接、19项硅基缓存测试通过，全部使用隔离响应。示例三尺寸已渲染检查。新版在临时目录构建、严格验签；本轮不发布 GitHub。安装状态见 `安装记录/自定义统计周期-20261101/`，其中包含个人偏好备份，不得进入分享包。

本轮安装完成：1.4.0 / 20261101103722。本机按用户确认规则保存周期；真实 Costs 与 Token 缓存的周期一致且已重新查询。个人具体额度与到账日期只留安装记录/偏好，不写入公共默认值。GUI 自动检查未获该应用许可，实机数据通过安装元数据和只读缓存核验；排版使用纯示例渲染核验。未发布。


2026-11-02：本机接入桌面工具箱统一开机启动管理。新增 SuiteStartupBridge，注册/注销由本应用自行执行 SMAppService 并回传真实状态，连接配置不参与通信。已安装并验签；备份见本项目“统一启动管理前”目录，整体验收记录见桌面工具箱/README.md。

## 1.4.2 · 显示桌面时固定卡片（2026-11-09）

桌面面板补上与其他卡片一致的 stationary 和 ignoresCycle 标记。macOS 显示桌面时，桌面面板应留在原位。工具箱继续负责保存位置。

本机已安装并核验签名，重开后卡片显示，工具箱保存的坐标与实时坐标均保持一致。电脑操作工具无法完成桌面双击复现，手势效果待实机点击确认。旧应用保存在备份/桌面防飞走修复前-20261109-195943。

已发布 v2026.11.09-api，远端四项资源 SHA-256 核对通过。API 用量卡片 1.4.2 采用手动下载更新。

## 1.4.3 · 硅基流动本月账单自动同步（2026-12-07）

- 保存硅基流动官网登录后，应用启动时尝试同步，运行期间约每 30 分钟检查一次。设置面板与官网登录窗口显示最近同步状态，手动刷新可立即尝试。
- 硅基流动账单按北京时间核对当前月份。后台账单页沿用应用内已保存的安全会话。网页明确显示登录过期时，提示重新登录并保存。网络失败、月份不符或字段未就绪时保留缓存。桌面卡片的本月账单仅显示月份吻合的实读金额。
- 官网余额与其他月份仍可通过“缓存当前账单”读取。设置里显示缓存时间和所属月份。
- 41 项 API、11 项工具箱、27 项硅基流动缓存与金额判断、26 项统计周期检查通过。另用模拟网页验证按月切换、加载等待、筛选与未登录状态。官方账户内的自动读取待真实登录验证。
- 2026-12-09 补齐 [v2026.12.09-r1](https://github.com/SOSO-245/mac-desktop-widgets/releases/tag/v2026.12.09-r1) 标准发行包 `api-usage-macos.zip` 并签署发布 `updates/api-usage.xml`，恢复应用内与桌面工具箱对 `1.4.3` 的自动更新检测。
