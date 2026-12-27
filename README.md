# Purrsor

**English** · [简体中文](README.zh-CN.md)

The original idea comes from [Cat cursor](https://cat-cursor-xi.vercel.app/#play), a paid app by [Bitan (@bitan_builds)](https://x.com/bitan_builds/status/2136567937263882269). You can [buy the original directly from Bitan](https://www.catcursor.space/).

Watching the cat in Bitan’s demo chase the mouse made me want to bring my own cats to my Mac. I made Purrsor as an independent fan project. I drew Xiaohei first, then picked three of my cats to join in. Meet **Doubao, Tiaotiao, and Xiongxiong**.

[**Download Purrsor 1.0 for Mac**](https://github.com/Cicidz/Purrsor/releases/download/v1.0/Purrsor-1.0-macOS-universal.dmg) · [Release notes and checksum](https://github.com/Cicidz/Purrsor/releases/tag/v1.0)

![A cat following the cursor, tapping a paw, waiting, and dragging](docs/desktop.gif)

## Get started

Purrsor is a menu bar app for Macs running macOS 14 or later with Metal support. The same download works on Apple silicon and Intel.

1. Open the DMG and drag **Purrsor** into **Applications**.
2. Launch Purrsor from Applications. Click the cat in the menu bar and choose **Open Dashboard…**.
3. Pick a cat. Aim with the center of the yarn ball. To bring back the usual pointer, choose **Pause and Restore Cursor** or **Quit and Restore Cursor** in the menu.

**Updates** · Select **Auto-check** to check once a day, or choose **Check for Updates…** at any time. When an update is available, choose **Install and Relaunch** to download it, verify it and reopen Purrsor with your settings. Choose **Later** to keep using the app without downloading anything. Choose **About Purrsor** at the bottom of the menu for the build number, credits, and a link to GitHub.

English is the default. To switch to Simplified Chinese, select **简体中文** under **Language** at the bottom of the dashboard. The change takes effect immediately and stays on this Mac.

**Purrsor 1.0 (build 5)** is signed with Developer ID and notarized by Apple. If you already have 1.0, choose **Check for Updates…** in the dashboard. If your copy has no updater, quit Purrsor and replace the app in Applications once.

## Try it out

| What you do | What the cat does |
| --- | --- |
| Move the mouse | Walks after the ball, then runs as you speed up |
| Left, right, or middle click | Taps with one paw, the other, or both |
| Drag a file | Holds on with the front paws and steps with the back paws |
| Scroll or gently shake the mouse | Rolls over or spins and purrs |
| Take a break | Sits, lies down, then curls up for a nap |

Preview 17 actions, pick one of four sizes, or adjust the sound. Turn on **Keep System Cursor** if you want the cat to follow the usual pointer.

<img src="docs/dashboard-en.png" width="450" alt="Purrsor Dashboard with four cats, an action preview, and language settings">

## How it works

- Swift and Metal draw the cat in real time. The overlay passes clicks through to the app underneath.
- Purrsor reads pointer position, button state, scrolling, and system output volume when available. Near the Dock or during a pointer conflict, it checks which app owns the window under the pointer. It does not save window titles or screen contents. Preferences stay on the Mac. Cursor and sound features work offline. Update checks fetch a signed feed from GitHub. They do not send your cat, pointer activity, preferences, or a system profile.
- Cursor replacement uses a private WindowServer interface. In the Dock area, or when a file dialog keeps the system pointer visible, the cat moves aside and the yarn ball disappears. Purrsor automatically tries to restore the ball when you leave. Some protected system dialogs may hide the cat.
- The v1.0 DMG includes 14 sound effects from the [Cat cursor web demo](https://cat-cursor-xi.vercel.app/#play). You’ll hear six different meows, seven action sounds, and a soft sound when your cat falls asleep. It fades out on waking or after 14 seconds. The recordings are separate from the GPL license for Purrsor’s code. A default build from source uses synthesized sounds.

## Build from source

The first build downloads [Sparkle](https://sparkle-project.org/) 2.11.1 and verifies the pinned SHA-256 checksum. The updater uses the Purrsor release feed and public key. Forks should set their own update URL, bundle identifier and public key before distributing a build. With Xcode installed, run the following commands for a native build.

```sh
git clone https://github.com/Cicidz/Purrsor.git
cd Purrsor
bash macOS/build.sh
open Artifacts/macOS/Purrsor.app --args --dashboard
```

Run `bash macOS/release.sh` to create a universal DMG and a SHA-256 checksum in `Artifacts/macOS/`. The menu bar app lives in `macOS/Sources/`. Shared pose and rendering code lives in `Catio/`.

## Tests

```sh
bash macOS/build.sh test
bash macOS/Tests/Audio/run.sh
bash macOS/Tests/Dashboard/run.sh
bash macOS/Tests/Pointer/run.sh
```

Tests need a graphical session and Metal. Dashboard tests open a temporary window. Pointer tests simulate cursor ownership, and audio tests run silently. Look in `Artifacts/macOS/` for previews and `Local/` for test logs and build caches.

## Development references and license

I also looked at [brocketdesign/cat-cursor](https://github.com/brocketdesign/cat-cursor) and [DivXPro/PetCursor](https://github.com/DivXPro/PetCursor) while building Purrsor. The screenshots and animation above come from Purrsor’s own renderer.

Bitan retains the rights to Cat cursor, including its artwork, animations, and code. The license below applies to my work on Purrsor.

Copyright © 2026 Cicidz. Licensed under [GNU GPL version 3](LICENSE) (`GPL-3.0-only`).
