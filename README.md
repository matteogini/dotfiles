<h1 align="center">☁️ Sway Dotfiles</h1>

<p align="center">A clean, functional Linux setup centered around <b>Sway</b>.</p>

<div align="center">

![Arch Linux](https://img.shields.io/badge/Arch%20Linux-1793D1?logo=arch-linux&logoColor=fff&style=for-the-badge)
![Sway](https://img.shields.io/badge/Sway-1793D1?logo=sway&logoColor=fff&style=for-the-badge)
![Fish](https://img.shields.io/badge/Fish-000?logo=fish&logoColor=fff&style=for-the-badge)
![AGS](https://img.shields.io/badge/AGS-4B32C3?logo=gnome&logoColor=fff&style=for-the-badge)

</div>

## 📸 Overview

<details open>
<summary><b>Click to expand screenshots</b></summary>

| Clean Desktop | Tiled Windows |
| :---: | :---: |
| <img src="preview/desktop.png" width="400"/> | <img src="preview/windows.png" width="400"/> |

| Terminal | App Launcher |
| :---: | :---: |
| <img src="preview/terminal.png" width="400"/> | <img src="preview/app-launcher.png" width="400"/> |

| Clipboard Manager | Power Menu |
| :---: | :---: |
| <img src="preview/clipboard.png" width="400"/> | <img src="preview/power-menu.png" width="400"/> |

| Control Center (Quick Settings) | Control Center (Advanced Settings) |
| :---: | :---: |
| <img src="preview/cc-quick.png" width="400"/> | <img src="preview/cc-advanced.png" width="400"/> |

| Light |  |
| :---: | :---: |
| <img src="preview/cc-light.png" width="400"/> | |

</details>

## ✨ Features

- **Window Manager**: [Sway](https://swaywm.org/) - A dynamic tiling Wayland compositor that's a drop-in replacement for i3.
- **Terminal Emulator**: [Ghostty](https://github.com/mitchellh/ghostty) - A fast, feature-rich, and modern Wayland terminal emulator.
- **Application Launcher**: [Tofi](https://github.com/philj56/tofi) - A very fast and simple dmenu/rofi replacement for Wayland.
- **Shell**: [Fish](https://fishshell.com/) - With custom prompts, frozen key bindings, and useful aliases.
- **Control Center**: [AGS](https://github.com/Aylur/ags) - A heavily customized GTK4/Astal widget providing a centralized hub for ASUS hardware controls (Aura, Slash lighting, Power profiles), Media playback, and system toggles.
- **System Fetch**: [Fastfetch](https://github.com/fastfetch-cli/fastfetch)
- **Bar/OSD**: [Wob](https://github.com/francma/wob) - A lightweight overlay volume/backlight/progress/anything bar for Wayland.

## ⚙️ Structure

```text
.
├── ags/          # Custom Control Center (GTK4/Astal)
├── bin/          # Custom scripts and binaries
├── fastfetch/    # Fastfetch config
├── fish/         # Fish shell config and functions
├── ghostty/      # Ghostty terminal config
├── nano/         # Nano editor config
├── sway/         # Sway configs and scripts
├── swaylock/     # Swaylock configuration
├── tofi/         # Tofi menus (app launcher, wifi, power)
├── wallpapers/   # System wallpapers
├── watt/         # Power limit configuration (setwatt)
└── wob/          # Wob (overlay bar) configuration
```

## 🛠️ Utilities
- `tofi-wifi.sh`, `tofi-bluetooth.sh`, `tofi-slash.sh`: Tofi-based GUIs to easily connect to networks, bluetooth devices, and set ASUS Slash lighting animations.
- `pack_workspaces.py`: Custom script to organize Sway workspaces.
- `autoscale_outputs.sh`: Sway only picks a 2x scale above ~192 DPI, so 4K TVs and big 4K monitors come up at 1x with tiny text. When an external screen is plugged in, this gives it the integer scale that leaves at least 1080 logical lines (4K -> 2x, 8K -> 4x, 1080p and 1440p stay at 1x). Screens with a `scale` in the sway config are left alone, and a scale changed by hand stays until the screen is unplugged. Needs `jq`.
- `smart_clipboard.sh`: Quick clipboard management via wl-clipboard and tofi.
- `mon`: Minimal terminal monitor (CPU, temperature, RAM, swap, network, CPU and battery watts) with history graphs. Left click on the swaybar clock opens or closes it in a small floating window.
- `swaybar-mode`: switches the swaybar between three modes, also from the Control Center's "Swaybar" row: `standard` (agents, stats, battery and clock), `minimal` (battery and clock) and `trader` (standard plus the quotes below). `toggle` cycles them; the choice is kept in `~/.config/swaybar-mode`.
- Swaybar quotes, trader mode only: `[BTC $61,462 -3.9%] [MSTR $83.60 -2.9% pre] [ANT $86.29 -11.2% pre] [SP500 7,140 -0.5%]` left of the system stats, refreshed every 2 minutes from the Yahoo Finance chart API (no key). Stocks show the change since the previous close, crypto since 00:00 UTC; a crypto pair is labelled by its coin (`BTC-USD` -> `BTC`). Outside the regular session a stock shows its latest pre-market or after-hours price against the last close, tagged `pre`/`post`. Rises show in green. Left click refetches a quote. A quote is dimmed when its last good fetch is over 10 minutes old. Outside trader mode nothing is fetched. Indices show points, without a currency. The list is `QUOTES=(btc-usd mstr ant ^gspc:SP500)` at the top of `sway/status.sh`, as Yahoo symbols with an optional `:LABEL` (e.g. add `nvda`, `eni.mi`, `eth-eur`). Needs `curl` and `jq`.

## 🚀 Installation
*(Assuming Arch Linux / Pacman-based distribution)*

1. Ensure the core packages are installed (`sway`, `swaylock`, `ghostty`, `fish`, `tofi`, `fastfetch`, `wob`, `wl-clipboard`, `ags`).
2. Clone this repository into your `~/.config` or use the included `ricesync` script from `bin/` to sync the dotfiles.
3. Reload Sway.

> **Note**: This config relies on certain system tools like `brightnessctl`, `playerctl`, `nmcli`, `bluetoothctl`, and `wpctl`. The AGS control center specifically relies on `asusctl`, `supergfxctl`, and `ryzenadj` for deep ASUS hardware integration.
