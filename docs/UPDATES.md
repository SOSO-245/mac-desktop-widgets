# 软件更新

首次从独立应用转入统一版时，请按[首页](../README.md)手动安装。此后右键点击菜单栏方格，选择「检查更新…」。默认每天检查一次，安装需用户确认。若没有新版本，Sparkle 会提示已是最新版。

统一版使用独立应用标识 `local.homeatlas.DesktopSuite` 和[专用清单](../updates/desktop-suite.xml)。不覆盖旧应用清单，不给旧版推送其他应用。公开版不附带开发者私钥。Sparkle 校验清单及安装包的 EdDSA 签名，和 macOS 开发者签名、公证各自独立。

## 发布维护

1. 递增 `projects/desktop-toolbox/Unified/build.py` 中的 VERSION，复核构建号也大于上一版。按[构建说明](BUILD.md)编译、测试和扫描。更新首页唯一下载和变更记录。
2. 用 `python3 -B scripts/desktop_suite_release.py --app "$app" --assets "$assets"` 打包到新的空目录，使用 `--assets "$assets" --check-only` 离线验包。
3. 用原套件签名工具和匹配的本机钥匙串条目签署最终 ZIP 与新清单。命令参数为 `--assets "$assets" --tag "$tag" --account "$account" --feed-output "$xml"`。清单先写在仓库外。使用 `--assets "$assets" --check-only --tag "$tag" --feed-output "$xml"` 验签。不要重打包或更换旧公钥。
4. 核对源码标签、草稿中的三个附件和 SHA-256 后发布为 Latest。匿名下载核对字节，再提交专用清单。检查线上签名、安装包链接及较低构建能发现更新、当前构建无需重复更新。缺少正确签名时不得改写更新源。
