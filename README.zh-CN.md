# Purrsor

[English](README.md) · **简体中文**

最初的创意来自 [Bitan（@bitan_builds）](https://x.com/bitan_builds/status/2136567937263882269) 的付费应用 [Cat cursor](https://cat-cursor-xi.vercel.app/#play)。喜欢原作的话，可以去 [Cat cursor 官网](https://www.catcursor.space/) 购买，支持原作者。

看到原作里追着鼠标跑的小猫，我就想让自家的猫也在 Mac 上跑起来，于是做了 Purrsor。这是我个人做的非官方项目。我先画了小黑，又从家里的猫咪里挑了三只加进来，分别是 **豆包、跳跳和熊熊**。

[**下载 Mac 安装包（DMG）**](https://github.com/Cicidz/Purrsor/releases/download/v1.0/Purrsor-1.0-macOS-universal.dmg) · [版本说明与校验文件](https://github.com/Cicidz/Purrsor/releases/tag/v1.0)

![小猫停步、拍爪、等待和拖动的动作回放](docs/desktop.gif)

## 安装

支持 macOS 14 及以上版本，需要支持 Metal 的 Mac。一个安装包同时包含 Apple 芯片和 Intel 版本，无需安装 Xcode。

1. 打开下载的 DMG，把 **Purrsor** 拖进 **Applications（应用程序）**。
2. 从「应用程序」打开 Purrsor，在屏幕顶部的菜单栏找到小猫图标。
3. 初次启动默认英文。点 **Open Dashboard…**，在面板底部的 **Language** 选择 **简体中文**，菜单和面板会立即切换，下次打开也会记住。
4. 在面板里选一只猫。毛线球的中心就是点击位置。想恢复箭头时，从菜单栏选择「暂停并恢复系统光标」或「退出并恢复系统光标」。

勾选控制面板底部的 **自动检查**，Purrsor 会每天检查一次更新。也可以随时点 **检查更新…**。发现新版后，点 **安装并重新打开** 即可下载、校验并完成更新，原有设置会保留。选择 **稍后** 不会下载。在菜单栏小猫的菜单最下方，点 **关于 Purrsor** 可查看构建号、版权、创意来源和 GitHub 项目入口。

**Purrsor 1.0（构建 5）** 已使用 Developer ID 签名并通过 Apple 公证。已安装 1.0 的用户可以在控制面板点「检查更新…」。如果面板里没有这个按钮，请先退出 Purrsor，再用下载的应用替换「应用程序」里的旧副本。

## 和它玩

| 你的操作 | 小猫的反应 |
| --- | --- |
| 移动鼠标 | 跟着毛线球走，快一点就跑起来 |
| 左键、右键、中键 | 换爪拍下，或两只前爪一起拍 |
| 拖动文件 | 前爪抓住毛线球，后腿继续迈步 |
| 滚动、轻轻摇动鼠标 | 打滚、呼噜转身 |
| 停下休息 | 坐下、趴下、蜷睡 |

控制面板可以切换小黑、豆包、跳跳、熊熊，预览 17 个动作，选择四档大小，调整音量和开关。想让小猫陪在系统指针旁边，可以开启「保留系统箭头」。

<img src="docs/dashboard.png" width="450" alt="Purrsor 控制面板，显示小黑、豆包、跳跳和熊熊">

## 运行方式与限制

- 小猫由 Swift 和 Metal 实时绘制。桌面覆盖窗口不接收点击，鼠标事件仍由下面的应用处理。
- 应用在本机读取鼠标位置、按键和滚轮变化，以及可用的系统输出音量。在 Dock 附近或发生光标冲突时，会在本机判断指针下的窗口属于哪个应用，不保存窗口标题或屏幕内容。偏好通过 UserDefaults 保存在本机，指针和音效均可离线使用。检查更新时会从 GitHub 读取带签名的更新清单，不发送猫咪选择、鼠标活动、偏好或系统配置报告。
- 替换模式依赖非公开的 WindowServer 接口。在 Dock 预留区域或文件弹窗强制显示系统指针时，毛线球暂时隐藏，小猫让到旁边。离开后会自动尝试恢复。系统权限提示出现时，小猫可能暂时隐藏。
- v1.0 安装包随附来自 [Cat cursor 网页演示](https://cat-cursor-xi.vercel.app/#play) 的 14 段音效，包括 6 段喵叫、7 段动作声和 1 段熟睡声。小猫醒来或睡满 14 秒后，熟睡声会逐渐淡出。项目代码的 GPL 许可不涵盖这些录音。直接从源码构建时默认使用合成音效。

## 从源码构建

首次构建会下载 [Sparkle](https://sparkle-project.org/) 2.11.1 并核对固定的 SHA-256。默认使用 Purrsor 的更新地址和公钥。分支项目独立发布前请替换更新地址、应用标识和公钥。

开发需要 Xcode 和 Swift 工具链。在终端运行以下命令即可构建本机架构的版本。

```sh
git clone https://github.com/Cicidz/Purrsor.git
cd Purrsor
bash macOS/build.sh
open Artifacts/macOS/Purrsor.app --args --dashboard
```

需要制作双架构安装包时运行 `bash macOS/release.sh`。生成的 DMG 和 SHA-256 校验文件位于 `Artifacts/macOS/`。

## 开发与测试

`macOS/Sources` 包含菜单、控制面板、输入、动画、音频和渲染代码。`Catio/` 中的三个 Swift 文件提供姿态和 Metal 绘制支持。项目无需安装第三方包。

```sh
bash macOS/build.sh test
bash macOS/Tests/Audio/run.sh
bash macOS/Tests/Dashboard/run.sh
bash macOS/Tests/Pointer/run.sh
```

测试需要可用的图形桌面和 Metal 设备。面板测试会打开临时窗口，指针测试使用模拟光标，音频测试不会出声。动作回放输出到 `Artifacts/macOS/`，构建缓存和测试日志位于 `Local/`。

## 开发参考与许可

开发时也参考了 [brocketdesign/cat-cursor](https://github.com/brocketdesign/cat-cursor) 和 [DivXPro/PetCursor](https://github.com/DivXPro/PetCursor)。本项目独立维护，仓库截图和演示来自自己的渲染器。

Cat cursor 的美术、动画和代码等权利归 Bitan 所有。下方许可仅适用于我在 Purrsor 中创作的内容。

Copyright © 2026 Cicidz. 本项目采用 [GNU GPL version 3](LICENSE)（`GPL-3.0-only`）。
