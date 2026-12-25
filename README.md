# Openterface KVM MCP 简体中文版

基于 Openterface 官方 v2.2 的改版：界面为简体中文，并加入 MCP，让本机的 AI 能通过 KVM 直接查看和操作另一台电脑。目标机上不需要安装任何软件。

各版本的更新内容见 [Releases](https://github.com/iamyouryyds/Openterface_MacOS/releases)。官方原版说明在本页[下半部分](#welcome-to-openterface-kvm-macos-app)。

## 安装

1. 从[最新版](https://github.com/iamyouryyds/Openterface_MacOS/releases/latest)下载 `Openterface-<版本>-macos-arm64.zip`，解压后把 `openterface.app` 拖进「应用程序」。需要 Apple 芯片的 Mac，已签名并通过苹果公证。
2. 打开 Openterface，进入「设置 → MCP 服务器」，点「安装 AI (MCP) 连接器」。它会自动接入本机已安装的 AI 客户端，没装的跳过，原有的其他配置会保留。再点一次即可卸载。
3. 在 AI 客户端里新开一个会话；Claude Desktop 需要重启。每次升级后也要这样做一次，否则已经打开的会话可能报 401。

支持的客户端：Claude Code、Claude Desktop、Codex、Copilot、ZCode (GLM)、Antigravity、Grok Build、Kimi Code、Kimi Desktop。

## 在 AI 里使用

| 客户端 | 方式 |
| --- | --- |
| Codex | 输入 `$openterface-kvm`，后面写要做的事 |
| Claude Code 等支持技能的客户端 | 输入 `/openterface-kvm`，后面写要做的事 |
| Claude Desktop | 没有斜杠命令，直接说「用 Openterface KVM 看一下目标机」 |

- 使用时 Openterface 要开着，并已连接目标机。
- AI 的操作会直接执行，Openterface 不弹确认框；AI 客户端自己可能会询问是否允许调用。
- AI 开始操作时会自动进入观察模式（工具栏上的橙色眼睛），你的键鼠不会传到目标机，防止误触。要介入就点一下眼睛切回控制模式，AI 正在输入的内容会停下。AI 停手一分钟后自动切回。
- 画面顶部会显示 AI 当前在做哪一步、用了多久。
- 服务只监听本机 `127.0.0.1:8765`。

全部工具和参数见 [docs/mcp-server.md](docs/mcp-server.md)（英文）。

---

# Welcome to Openterface KVM MacOS App

[![Watch the video](https://img.youtube.com/vi/r3HNUflWGOY/0.jpg)](https://www.youtube.com/watch?v=r3HNUflWGOY)

[Openterface KVM](https://openterface.com/quick-start/) allows you to control a headless target device, such as a mini PC, kiosk, or server, directly from your laptop or desktop without the need for an extra keyboard, mouse, and monitor.

It's a plug-and-play tool that connects via HDMI for display and USB for emulated keyboard/mouse (HID) signals. It requires minimal setup: install our host application on your host computer, and you're ready to have on-the-go headless control.

Whether you're an IT professional needing to troubleshoot a server, a developer managing multiple tests on edge computing machines, a tech enthusiast hacking single-board computers, or simply someone looking to declutter their desk, Openterface KVM is the solution.

Check out [use cases](https://openterface.com/use-cases/) and some early [demos](https://openterface.com/basic-testing/) demonstrating the basic operation of our host application.

![use-case-demo-industrial-pc](https://openterface.com/images/product/use-case-demo-industrial-pc.jpg)

## Order on CrowdSupply!

Our Openterface KVM crowdfunding was successed and now already for order on [Crowd Supply](https://www.crowdsupply.com/techxartisan/openterface-mini-kvm)! Check it out and please consider supporting us by backing our project. Thanks a lot!

## Openterface MacOS version
### Current and future features
 - [x] Basic KVM operations
 - [x] Mouse control absolute mode
 - [x] Mouse control relative mode
 - [x] Audio playing from target
 - [x] Paste text to Target device (Host Paste)
 - [x] OCR text from Target device (Local Paste)
 - [x] HDMI, K/M connnection indicators [Required Hardward 1.9] 
 - [x] Special keys support (F1 - F12, Del, Ctrl+Alt+Del)
 - [X] Keystrokes marco support
 - [X] Custom keyboard layout support
 - [ ] Audio bypass from target to host (required additonal hardward)
 - [ ] Other feature request? Please join the [Discord channel](https://discord.gg/sFTJD6a3R8) and tell me


## 🚀 **Let's shake things up in KVM technology together!**

We're hard at work developing [the host applications](https://openterface.com/quick-start/#install-host-application) for this handy gadget. Our team is coding away and tweaking these tools to boost their performance and functionality.

Admittedly, this is an early stage of development, which means the code might be a bit messy and full of bugs 😅. We're all ears for any criticism and constructive suggestions on code, software framework, current feature design flaws, and potential new features.

Moreover, if you are interested in joining our dev team and [contributing](https://openterface.com/contributing/), you can drop me an email at: info@techxartisan.com

We keep our community updated on all things Openterface KVM on our Reddit: [r/Openterface_miniKVM/](https://www.reddit.com/r/Openterface_miniKVM/). You can also join us on Discord [TechxArtisan](https://discord.gg/sFTJD6a3R8), especially for development-related discussions! Cheers!

## AI Prompt System

OS-specific AI agent definitions now live under `docs/ai`.

- Index: [docs/ai/README.md](docs/ai/README.md)
- Registry: [docs/ai/registry.md](docs/ai/registry.md)
- Agents: [docs/ai/agents](docs/ai/agents)

Each OS agent uses a five-file contract:
- `soul.md`
- `tool.md`
- `skills.md`
- `memory.md`
- `session.md`

Supported target agents:
- `macos`
- `windows`
- `linux`
- `iphone`
- `ipad`
- `android`

## Firmware Upgrade

The hardware firmware update tool (Video + Keyboard & Mouse) lives in a
standalone window accessible from the Settings menu. See
[docs/firmware-upgrade.md](docs/firmware-upgrade.md) for details on supported
chipsets, the upgrade workflow for each tab, and the underlying backend
modules.

### CH32V208 (Keyboard & Mouse) — Flashing Guide

This applies to all three product lines that use a CH32V208 control chip:
**Openterface KeyMod**, **Openterface Mini-KVM** (newer revisions), and
**Openterface KVM-GO** (USB 2.0 & 3.0). The BOOT-button hardware steps are
the same for all three; the only difference is which software you use:

- **Mini-KVM / KVM-GO** → use this app (Openterface MacOS)
- **KeyMod** → use the **Openterface KeyCmd** app instead

Flashing the CH32V208 control chip requires putting the device into **ISP
(bootloader) mode** by holding the **BOOT** button while plugging in USB —
the chip boots into HID mode by default and cannot be flashed otherwise.

👉 Full instructions (supported products, prerequisites, step-by-step,
troubleshooting, FAQ):
**[docs/ch32-flashing-guide.md](docs/ch32-flashing-guide.md)**

Quick summary (identical hardware steps for KeyMod / Mini-KVM / KVM-GO):

| Step | Action |
|------|--------|
| 1 | Unplug the device from the host USB port. |
| 2 | Press and **hold** the **BOOT** button. |
| 3 | While holding BOOT, **plug** the USB cable back in. |
| 4 | Release BOOT — the CH32V208 now enumerates as a WCH ISP device. |
| 5 | **Mini-KVM / KVM-GO:** Open this app → **Settings → Firmware Upgrade → Keyboard & Mouse** → **Scan → Connect → Flash Firmware**. |
| 5' | **KeyMod:** Open **Openterface KeyCmd** → follow its flashing workflow. |

> ⚠️ If the device is not detected at step 5, repeat steps 2–4. A normal
> plug-in (without holding BOOT) leaves the chip in HID mode, which the ISP
> backend cannot see.

