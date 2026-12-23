<div align="center">

# LocalAI Bar

**A tiny, zero-dependency native SwiftUI menu bar app for Apple Silicon local AI.**

Switch models, reclaim unified RAM in one click, watch live decode telemetry, and manage your agent gateways—all from a single Swift file that compiles in seconds.

<p>
  <img src="https://img.shields.io/badge/macOS-15%2B-black?logo=apple&logoColor=white" alt="macOS 15+" />
  <img src="https://img.shields.io/badge/Apple_Silicon-MLX-0A84FF" alt="Apple Silicon" />
  <img src="https://img.shields.io/badge/SwiftUI-Zero_Dependencies-F05138?logo=swift&logoColor=white" alt="SwiftUI Zero Dependencies" />
  <img src="https://img.shields.io/badge/License-MIT-green" alt="MIT License" />
</p>

<p>
  <img src="assets/screenshot.png" alt="LocalAI Bar macOS menu bar popover" width="420" />
</p>

</div>

---

## Why LocalAI Bar?

If you run 30B–100B+ local MLX models on an Apple Silicon Mac alongside heavy GPU and RAM apps—Unreal Engine, DaVinci Resolve, Blender, Xcode—you constantly juggle terminals just to swap models, kill a server to free unified memory, check decode speed, or restart an agent gateway.

**LocalAI Bar** puts all of that into a lightweight native popover:

- **One Swift file** (`~1,700` lines), zero external packages, no Electron, no Xcode project.
- **Compiles in seconds** via `swiftc` with `-O` directly to `/Applications/LocalAIBar.app`.
- **Zero-config auto-detection**—every backend and agent integration discovers itself and hides cleanly if it isn't installed.

## Features

- **Dynamic Model & Backend Switching ([`bot.dev/local`](https://bot.dev/local) + [`Splash`](https://github.com/incoai/splash))**
  - Lists installed and available `botdev` tiers via `botdev models`, with an inline **Install More Models** drawer to pull new models that fit your Mac's memory ceiling.
  - Auto-discovers any Splash LaunchAgent (`~/Library/LaunchAgents/*splash*.plist`) and its served model name.
  - Built-in context length picker (`64K` / `128K` / `256K`) for `botdev` launches.
- **One-Click RAM Recovery**
  - **Turn Off Active Backend** cleanly stops local inference and hands all unified memory back to creative and dev apps.
- **Live Usage & Performance Telemetry**
  - Rolling color-coded decode sparkline (`tok/s`) with peak speed readout.
  - 2×2 live metric tiles: **Avg Decode**, **Avg Prefill**, **Prefix Cache** hit rate & hot cache MB (switches to **Thermal / Mem** pressure on Splash), and **MTP** / **DFlash 2** accept rate (`tok/round`).
  - Recent turns breakdown (`prompt+gen`, cache %, prefill/decode `tok/s`, and stop reason including `tool_calls`) parsed straight from `mlx-serve.log`.
- **Agent Gateway Controls (Auto-Detected)**
  - **Hermes Agent:** Live PID-verified Running/Paused badge, Discord & WhatsApp connection dots, Pause / Start / Restart controls, and optional **Auto-sync** to keep `~/.hermes/config.yaml` matched on model switches.
  - **OpenClaw:** Auto-detected gateway status with Pause / Start / Restart controls.
  - **Custom Agent Names:** Automatically reads your agent's name from `~/.hermes/SOUL.md` or `~/.openclaw/IDENTITY.md` / `SOUL.md`.
- **Quick Workflow Shortcuts**
  - Opens `agents-dashboard`, `splash-top`, or `botdev logs -f` in Ghostty, iTerm, or Terminal.app (auto-detected).
  - Built-in **Login** toggle to manage `~/Library/LaunchAgents/io.github.localaibar.plist`.

## Quick Start

### Option 1: Download Prebuilt App (Apple Silicon, macOS 15+)

1. Download `LocalAIBar-v1.0.0-arm64.zip` from the [latest release](https://github.com/vidarrapp/local-ai-bar/releases/latest).
2. Unzip and move `LocalAIBar.app` to `/Applications`.
3. Clear the macOS quarantine flag once and launch:

```bash
xattr -cr /Applications/LocalAIBar.app
open /Applications/LocalAIBar.app
```

> **Why `xattr -cr`?** Prebuilt releases are ad-hoc signed and not Apple-notarized, so macOS Gatekeeper quarantines browser downloads until you clear the quarantine attribute.

### Option 2: Build from Source (~3s, no Gatekeeper prompt)

```bash
git clone https://github.com/vidarrapp/local-ai-bar.git
cd local-ai-bar
./build.sh
open /Applications/LocalAIBar.app
```

Toggle **Login** in the bottom right of the popover to launch LocalAI Bar automatically at login.

## Requirements

- macOS 15+ on Apple Silicon
- Xcode Command Line Tools (`swiftc`)
- Any combination of [`bot.dev/local`](https://bot.dev/local), [`Splash`](https://github.com/incoai/splash), [`Hermes Agent`](https://github.com/NousResearch/hermes-agent), or OpenClaw (unused sections hide automatically)

## Zero-Config Auto-Detection

No config file is required for standard installs. LocalAI Bar reads your environment and `~/.zshrc` exports and discovers installed services automatically:

| Setting | Auto-detected from | Optional config key |
| --- | --- | --- |
| API endpoint | `http://127.0.0.1:8080` | `endpoint` |
| `bot.dev/local` dir & CLI | `$BOTDEV_LOCAL_DIR`, `~/.zshrc`, `~/.botdev`, `~/.local/bin/botdev` | `botdev_dir`, `botdev_bin` |
| Hugging Face cache | `$HF_HOME`, `~/.zshrc`, `~/.cache/huggingface` | `hf_home` |
| Splash LaunchAgent & model | `~/Library/LaunchAgents/*splash*.plist` (`--served-model-name` / `--model`) | `splash_plist`, `splash_label`, `splash_model` |
| Hermes dir & agent name | `~/.hermes`, `*hermes.gateway*.plist`, `SOUL.md` | `hermes_dir`, `hermes_plist`, `hermes_agent_name` |
| OpenClaw dir & agent name | `~/.openclaw`, `*openclaw*.plist`, `IDENTITY.md` / `SOUL.md` | `openclaw_dir`, `openclaw_plist`, `openclaw_agent_name` |
| Terminal & CLI tools | Ghostty → iTerm → Terminal.app; `~/.local/bin/{agents-dashboard,splash-top}` | `terminal_app`, `agents_dashboard_bin`, `splash_top_bin` |

To override anything, copy [`config.example.json`](config.example.json) to `~/.config/local-ai-bar/config.json` and keep only the keys you want to change.

## License

[MIT](LICENSE)
