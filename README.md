# Purrsor

**小黑和朋友们，住在你鼠标上的四只猫。**

A tiny macOS menu bar app that turns your pointer into a ball of yarn with a cat in pursuit.

![小猫停步、拍爪、等待和拖动的动作回放](docs/desktop.gif)

Purrsor 是呼噜声 *purr* 和光标 *cursor* 拼在一起的名字。打开后，毛线球的球心就是点击位置。移动鼠标，小猫会跟上来。停一会儿，它会坐下，再把自己团成一团睡着。

## 在 Mac 上运行

需要 macOS 14 或更新版本、支持 Metal 的 Mac，以及带 Swift 工具链的 Xcode。已在 Apple 芯片上验证。应用名是 **Catio**，运行时请在菜单栏找小猫图标。

克隆仓库后在终端运行以下命令。如果你从 GitHub 下载源码 ZIP，解压后在项目根目录执行最后两行即可。

```sh
git clone https://github.com/Cicidz/Purrsor.git
cd Purrsor
bash macOS/build.sh
open Artifacts/macOS/Catio.app --args --dashboard
```

再次使用时，直接打开生成的 `Catio.app` 即可。可以将它拖到「应用程序」文件夹。要恢复系统箭头，点击菜单栏小猫，选择「暂停并恢复系统光标」或「退出并恢复系统光标」。

## 和它玩

| 你的操作 | 小猫的反应 |
| --- | --- |
| 移动鼠标 | 跟着毛线球走，快一点就跑起来 |
| 左键、右键、中键 | 换爪拍下，或两只前爪一起拍 |
| 拖动文件 | 前爪抓住毛线球，后腿继续迈步 |
| 滚动、轻轻摇动鼠标 | 打滚、呼噜转身 |
| 停下休息 | 坐下、趴下、蜷睡 |

控制面板可以切换小黑、豆包、跳跳、熊熊，预览 17 个动作，选择四档大小，调整音量和开关。想让小猫陪在系统指针旁边，可以开启「保留系统箭头」。

<img src="docs/dashboard.png" width="450" alt="Catio 控制面板，显示小黑、豆包、跳跳和熊熊">

## 运行方式与限制

- 小猫由 Swift 和 Metal 实时绘制。桌面覆盖窗口不接收点击，鼠标事件仍由下面的应用处理。
- 应用在本机读取鼠标位置、按键和滚轮变化，以及可用的系统输出音量。偏好通过 UserDefaults 保存在本机，运行时不需要联网。
- 替换模式依赖非公开的 WindowServer 接口。在部分系统版本、全屏应用或其他光标工具同时运行时，系统指针可能暂时恢复。遇到兼容性问题可以开启「保留系统箭头」。
- 本仓库使用内置合成音效。网页音频、其他项目的素材和私有工作文件都未随仓库提供。没有外部熟睡音频时，小猫会安静地睡觉。
- 构建脚本只做本地签名。这个源码版本没有经过 Apple 公证。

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

灵感来自 [Cat cursor](https://cat-cursor-xi.vercel.app/#play)。开发时也参考了 [brocketdesign/cat-cursor](https://github.com/brocketdesign/cat-cursor) 和 [DivXPro/PetCursor](https://github.com/DivXPro/PetCursor)。本项目独立维护，仓库截图和演示来自自己的渲染器。

Copyright © 2026 Cicidz. 本项目采用 [GNU GPL version 3](LICENSE)（`GPL-3.0-only`）。
