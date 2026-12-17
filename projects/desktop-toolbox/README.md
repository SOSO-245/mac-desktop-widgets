# 桌面工具箱统一版

[桌面工具箱统一版](../../README.md) · [构建与测试](../../docs/BUILD.md) · [变更记录](../../CHANGELOG.md)

当前维护入口为 [Unified](Unified)。应用统一管理家庭概览、Mac 实时监测、Nikki、FlClash、Codex 重置、万年历和 API 用量。首次使用时在「桌面排列与外观」里选择卡片，之后仅启动所选模块。

- [Host](Unified/Host) 管理 NSPanel、设置、菜单栏及登录项。
- [Core](Unified/Core) 定义卡片接口、独立偏好域、跨卡片共享状态和动画调度。
- [Tests](Unified/Tests) 对实际应用进行隔离测试。宿主使用 [Sparkle 独立清单](../../docs/UPDATES.md)。
- 当前目录旧版 Sources 和 build.py 用于历史追溯。请使用 [统一版构建脚本](Unified/build.py)。
