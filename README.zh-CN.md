# Purrsor

[English](README.md) · **简体中文**

看到 [Cat cursor](https://cat-cursor-xi.vercel.app/#play) 后，我也想让自家的猫在 Mac 上追着鼠标跑，于是做了 Purrsor。

我先画了小黑，又从家里的猫咪里挑了三只加进来，分别是 **豆包、跳跳和熊熊**。

[**下载 Mac 安装包（DMG）**](https://github.com/Cicidz/Purrsor/releases/download/v1.0/Purrsor-1.0-macOS-universal.dmg) · [版本说明与校验文件](https://github.com/Cicidz/Purrsor/releases/tag/v1.0)

![小猫停步、拍爪、等待和拖动的动作回放](docs/desktop.gif)

## 安装

支持 macOS 14 及以上版本，需要支持 Metal 的 Mac。一个安装包同时包含 Apple 芯片和 Intel 版本，无需安装 Xcode。

1. 打开下载的 DMG，把 **Purrsor** 拖进 **Applications（应用程序）**。
2. 从「应用程序」打开 Purrsor，在屏幕顶部的菜单栏找到小猫图标。
3. 初次启动默认英文。点 **Open Dashboard…**，在面板底部的 **Language** 选择 **简体中文**，菜单和面板会立即切换，下次打开也会记住。
4. 在面板里选一只猫。毛线球的中心就是点击位置。想恢复箭头时，从菜单栏选择「暂停并恢复系统光标」或「退出并恢复系统光标」。

> 这个版本使用本地签名，尚未经过 Apple 公证。首次打开时 macOS 可能会拦截。请只从本仓库下载，确认来源和文件完整性后，按 [Apple 的安全打开说明](https://support.apple.com/zh-cn/102445) 操作。如果系统提示文件已损坏或可能危害电脑，请停止安装。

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
- 应用在本机读取鼠标位置、按键和滚轮变化，以及可用的系统输出音量。偏好通过 UserDefaults 保存在本机，运行时不需要联网。
- 替换模式依赖非公开的 WindowServer 接口。在部分系统版本、全屏应用或其他光标工具同时运行时，系统指针可能暂时恢复。遇到兼容性问题可以开启「保留系统箭头」。
- 本仓库使用内置合成音效。网页音频、其他项目的素材和私有工作文件都未随仓库提供。没有外部熟睡音频时，小猫会安静地睡觉。

## 从源码构建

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

## 灵感与许可

开发时也参考了 [brocketdesign/cat-cursor](https://github.com/brocketdesign/cat-cursor) 和 [DivXPro/PetCursor](https://github.com/DivXPro/PetCursor)。本项目独立维护，仓库截图和演示来自自己的渲染器。

Copyright © 2026 Cicidz. 本项目采用 [GNU GPL version 3](LICENSE)（`GPL-3.0-only`）。
