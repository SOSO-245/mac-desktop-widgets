# 构建和测试桌面工具箱统一版

在 Apple Silicon Mac 上安装 macOS 14 或更高版本、Swift 工具链、macOS SDK 和 Python 3。在仓库根目录执行以下命令。首次构建会下载 Sparkle 2.10.0 并校验归档摘要。

```sh
python3 -B projects/desktop-toolbox/Unified/build.py --release
app="projects/desktop-toolbox/Unified/build/arm64/release/桌面工具箱统一版.app"
codesign --verify --strict --deep "$app"
python3 -B projects/desktop-toolbox/Unified/Tests/run.py "$app"
python3 -B scripts/test_all.py
python3 -B scripts/check_public.py
```

构建只产生一个应用，不安装或登记登录项。集成测试使用隔离目录与模拟数据，检查按需启动、七张卡片的三档尺寸、设置切换、布局及关闭释放。2.0.11 新增菜单栏分段配色、图标覆盖、重复绘制、偏好恢复与重置测试。附加 `--bench all --seconds 30` 可观察隐藏模拟卡片的资源消耗。这个数字不代表真实网络或桌面动画负载。

另可在构建后验证角色的运动范围、方向、水波和停帧策略。

```sh
base=projects/desktop-toolbox/Unified
out="$base/build/arm64/release"
xcrun swiftc -target arm64-apple-macosx14.0 -swift-version 5 -parse-as-library -I "$out" "$base/Tests/WaterMotionTests.swift" "$out/libDeskCore.a" "$out/libToolboxKit.a" -o "$out/water-tests"
"$out/water-tests"
```

## 源码入口

- `projects/desktop-toolbox/Unified/Host` 管理设置窗口、菜单、卡片生命周期与布局。`Core` 提供模块间共享状态。
- 各项目的 `Hosted/Module.swift` 将业务逻辑接入统一版。构建脚本启用 `UNIFIED_DESK`，根据模块的 include.txt 和 exclude.txt 选择依赖。保留旧入口用于追溯，独立版停止发布。
- 2.0.9 起，ToolboxKit 中单品专用的布局与水面通信由 `#if !UNIFIED_DESK` 排除。构建器生成的 ModuleDefaults.swift 在卡片模块内部定义 `UserDefaults.standard` 访问器。每个模块的显式引用和默认参数都使用该卡片的偏好域。宿主测试会核对七个模块与主程序的偏好互相独立。
- `shared/ToolboxKit` 提供公共类型、排列算法和 Sparkle 接口。实时监测按需使用随包的 arm64 版 macmon。

发布请参阅[更新说明](UPDATES.md)。旧版多应用打包脚本不用于统一版。
