# Codex & 反重力重置 · iPhone 小组件

这是 Scriptable 脚本，不是需要自行签名的 IPA。手机独立读取公共数据，Mac 无需开机。支持 iPhone/iPad 主屏幕小、中、大尺寸，现已同步支持 **Codex 重置** 与 **Google Antigravity（反重力）重置** 双平台监测。本版未设计锁屏组件或 Android 组件。

## 安装

1. 在 iPhone 的 App Store 安装 [Scriptable](https://scriptable.app/)。把 `Codex重置.js` 或随包的 `Codex重置-复制用.txt` 通过隔空投送、文件或微信保存到手机。
2. 打开文件，复制全部代码。在 Scriptable 点右上角 `+`，粘贴代码，将脚本命名为「Codex 重置」。点运行，选择预览尺寸或显示模式；如系统询问是否访问 `codex-resets.com`、`antigravity-reset.org`、`resetgemini.com`，允许这些来源请求。
3. 回主屏幕，长按空白处 → 编辑/添加小组件 → Scriptable → 选择尺寸并添加。长按新组件 → 编辑小组件 → Script 选「Codex 重置」。

## 点击切换与 Parameter 设置

- **点击桌面小组件直接切换（`When Interacting: Run Script`）**：
  - 长按小组件 →「编辑小组件」→ 将 `When Interacting` 设为 **`Run Script`**，`Parameter` 填 **`toggle`**（推荐）。
  - 返回桌面点击小组件，无需弹出菜单即可按 **Codex 重置 → 反重力重置 → 双平台同屏** 循环切换并立即显示切换后的卡片预览；`Parameter` 留空则点击弹出快捷菜单，首项即「一键切换」。（中/大号底部的来源小字行支持单独点击跳转网页。）
  - 若想恢复“点击整张小组件直接打开官网”，可在 `Parameter` 填入 `url`（例如 `both,url` 或 `codex,url`）。
- **不填 Parameter（智能默认）**：
  - **小号**：显示主平台（默认 Codex，可直接点击桌面小组件或进 Scriptable 菜单切换）；当另一平台公布明确重置计划时，顶部自动亮起对应颜色的提醒条。
  - **中号 / 大号**：同卡双平台同屏，同时展示 Codex 与反重力两边的重置进度、统计或最近 3 次记录。
- **填写 Parameter 单独固定**：在主屏幕「编辑小组件 → Parameter」填入以下任一值，可在桌面同时摆多张不同平台的小组件：
  - `codex`：固定只显示 Codex 重置（另一平台有提醒时顶部高亮提示）。
  - `antigravity`（或 `ag`）：固定只显示反重力重置（另一平台有提醒时顶部高亮提示）。
  - `both`：在任意尺寸（含小号）强制同屏显示双平台。

## 显示

- **Codex 重置（霓虹粉红 `#FF59A3`）**：
  - 明确计划：粉红色系统倒计时，下面保留计划日期与时间。
  - 暂无计划：荧光绿「距上次重置 X 天 X 小时」，按最新公告时间计算完整天数和小时。
  - 计划到点：下次脚本运行显示「等待确认」，不擅自当作已重置。
  - 计划没有具体日期：显示「时间待定」。观察窗口不冒充明确计划。
- **反重力重置（电光青蓝 `#2ECCFF`）**：
  - 没有明确预告时显示未来 24 小时、3 天和 5 天的重置可能性与同轮催重置点赞速度。中大号可打开团队预告原帖。只有新鲜的明确公告会触发跨平台提醒。
- **失败与缓存**：网络失败时保留各自有效缓存并标记「缓存」，无缓存显示占位，不展示示例或虚构读数。

## 刷新与范围

数据申请每 5 分钟更新，计划到点或经过整小时会提前申请。实际唤醒由 iOS 决定，不能承诺固定 5 分钟到达；手机低电量等情况可能延后。系统日期计时控件在组件上自行更新时间差，不会每秒访问网络。

Scriptable 的系统计时控件在未来日期经过后可能继续正向计时；脚本只有被 iOS 再次运行后才能切换「等待确认」。因此界面保留绝对计划时间，到点不等于额度已到账。无计划或反重力经过天/小时文字也在下次刷新更新。

反重力公告取自 [ResetWhen RSS](https://resetwhen.com/rss.xml) 与 [NextReset](https://nextreset.net/zh/gemini/)，未来 24 小时、3 天、5 天的等级取自 [ResetWhen 中文页](https://resetwhen.com/zh)。爱心为 [ResetGemini](https://resetgemini.com/zh/) 的催重置计数。手机按系统唤醒时间采样，第一次读取显示「爱心采样中」。同轮有两个有效读数后显示增量，相隔约一小时后显示折算速度。满足历史样本条件时显示同频次日命中次数与样本数。Codex 读数来自 [Codex Resets 社区公开 API](https://codex-resets.com/api/docs)。

## 验证状态

已在 Mac 用 Node 离线验证 Codex 协议、反重力 RSS、预告 JSON、24 小时等级、点赞速度与备用历史来源、历史间隔与缓存静默、Parameter 切换、跨平台提醒条及三尺寸布局高度预算。布局预算使用近似字体尺寸，并非真实 iPhone 排版验收，实际显示与刷新频率需要手机端确认。

参考：[Scriptable 小组件与刷新](https://docs.scriptable.app/listwidget/)、[系统日期计时控件](https://docs.scriptable.app/widgetdate/)。

## 脚本更新

在 Scriptable 内运行本脚本，菜单中选择「检查脚本更新」。只连接本项目 GitHub，展示新版说明，经你确认才下载；校验版本、来源及 SHA256 后备份并替换当前脚本。取消、校验失败或替换失败保留/恢复旧脚本；多个同名脚本时停止，避免覆盖错误文件。备份在 Scriptable 的 `CodexResetsScriptBackups` 文件夹。手机端不在后台静默改代码。
