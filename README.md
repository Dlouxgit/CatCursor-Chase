# CatCursor Chase · 猫猫光标

[English](README.en.md)

这是基于 [SpaceX-Vision/CatCursor](https://github.com/SpaceX-Vision/CatCursor) 修改的 macOS 版本。小动物会跟随鼠标移动，点击标记指示实际点击位置。本仓库记录我们自行编译和使用的改动。

## 我们的改动

- **追逐模式**：小动物可以与鼠标保持更远距离，停下后再跑近；拖动时恢复普通跟随。可在设置或菜单栏切换。
- **黑色圆点**：默认使用带白色外圈的黑色圆点标示点击位置，也可在设置中选择红色激光点或系统指针。
- **30 帧选项**：动画上限可选 30、60 或 120 FPS，按需要调整资源消耗。
- **全屏静止淡出**：前台显示全屏内容、鼠标静止约 2 秒后，小动物和点击点会在约 0.45 秒内淡出；移动鼠标立即恢复。可在设置中关闭。
- **临时隐藏快捷键**：按 **⌃⇧C**（Control + Shift + C）隐藏小动物和点击标记，恢复系统光标；再按一次恢复。菜单栏也能切换。如果快捷键注册失败，菜单会提示不可用。

## 构建与使用

需要 macOS 14 或更新版本，以及 Xcode 命令行工具。在仓库根目录运行：

```sh
zsh build.sh --keep-app
"dist/猫猫光标.app/Contents/MacOS/CatCursor" --self-test
```

构建脚本会在 `dist/` 中生成当前 Mac 架构的 ZIP；`--keep-app` 还会保留可直接运行的应用。首次启动时，macOS 可能要求确认打开自行签名的应用。

本版本不自动检查或提示上游更新。

## 来源与许可

**素材来源**　[@bitan_builds](https://x.com/bitan_builds)

**上游项目**　[SpaceX-Vision/CatCursor](https://github.com/SpaceX-Vision/CatCursor)

程序代码沿用上游的 [MIT 许可证](LICENSE)。
