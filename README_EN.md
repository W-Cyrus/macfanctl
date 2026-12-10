# MacFanCtl — Free Open-Source Mac Fan Control for Apple Silicon (M1–M5)

<p align="center">
  <a href="README.md">简体中文</a> | <strong>English</strong> | <a href="https://w-cyrus.github.io/macfanctl/">Official Website</a>
</p>

<p align="center">
  <strong>Native Apple Silicon (M1 / M2 / M3 / M4 / M5) Mac Fan Control (MacFan) daemon, SwiftUI dashboard, menu bar popover, JSON CLI &amp; MCP server for macOS</strong>
</p>

<p align="center">
  <a href="https://w-cyrus.github.io/macfanctl/"><img src="https://img.shields.io/badge/website-macfanctl-0EA5E9.svg" alt="MacFanCtl Official Website" /></a>
  <a href="https://github.com/W-Cyrus/macfanctl/releases/latest"><img src="https://img.shields.io/badge/version-0.8.2-blue.svg" alt="MacFanCtl Version 0.8.2" /></a>
  <img src="https://img.shields.io/badge/platform-Apple%20Silicon%20(M1%E2%80%93M5)-black.svg" alt="Apple Silicon M1 M2 M3 M4 M5" />
  <img src="https://img.shields.io/badge/macOS-13%2B-007AFF.svg" alt="macOS 13 Ventura and later" />
  <img src="https://img.shields.io/badge/Swift-5%20%2F%206.1-F05138.svg" alt="Written in Swift and C" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green.svg" alt="MIT License" /></a>
</p>

**Author:** [W-Cyrus](https://github.com/W-Cyrus) · **[Official Website](https://w-cyrus.github.io/macfanctl/)** · **[Download Latest DMG](https://github.com/W-Cyrus/macfanctl/releases/latest)**

**MacFanCtl (MacFan)** is a free, open-source, native **Mac fan control** utility built specifically for **Apple Silicon Macs** (M1, M2, M3, M4, M5 MacBook Pro, Mac Studio, Mac mini, and iMac). It communicates directly with `AppleSMC` via IOKit to deliver quiet, anti-hunting closed-loop fan curves, an optional live telemetry dashboard, a native menu bar popover, a structured JSON CLI, and a 10-tool **MCP Server** for AI agents — making it a lightweight, open-source alternative to Macs Fan Control and TG Pro.

> **Requirements:** Apple Silicon (`arm64`) Mac with fans · **macOS 13 Ventura or later**.  
> Intel Macs use different SMC key encodings and are not supported.

---

## Screenshots

### Menu Bar Popover (Light / Dark)

| Light Mode | Dark Mode |
| :---: | :---: |
| <img src="docs/screenshots/popover-light.png" width="336" alt="MacFanCtl Menu Bar Fan Control Popover Light Mode on macOS" /> | <img src="docs/screenshots/popover-dark.png" width="336" alt="MacFanCtl Menu Bar Fan Control Popover Dark Mode on macOS" /> |

### Native SwiftUI Console

| Live Overview (Light) | Live Overview (Dark) |
| :---: | :---: |
| <img src="docs/screenshots/overview-light.png" width="460" alt="MacFanCtl Apple Silicon Thermal Dashboard Light Theme" /> | <img src="docs/screenshots/overview-dark.png" width="460" alt="MacFanCtl Apple Silicon Thermal Dashboard Dark Theme" /> |

| Custom Fan Curve Editor | 24-Hour &amp; Overnight Schedule |
| :---: | :---: |
| <img src="docs/screenshots/profiles.png" width="460" alt="MacFanCtl Interactive Fan Curve Editor for M1 M2 M3 M4 MacBook Pro" /> | <img src="docs/screenshots/schedule.png" width="460" alt="MacFanCtl 24-Hour Overnight Fan Schedule Timeline" /> |

| All-Sensor Thermal Heatmap | Appearance, Menu Bar &amp; Language Settings |
| :---: | :---: |
| <img src="docs/screenshots/sensors.png" width="460" alt="MacFanCtl AppleSMC CPU and GPU Thermal Sensor Heatmap" /> | <img src="docs/screenshots/settings.png" width="460" alt="MacFanCtl Light Dark System Theme and Menu Bar Settings" /> |

---

## Key Features

### 1. Five Tuned Profiles + Anti-Hunting Dual Controllers
MacFanCtl ships with five Apple Silicon thermal profiles, each customizable with interactive drag-and-drop curve editing (`0.5°C / 50 RPM` snapping):

| Profile ID | Name | Algorithm | Auto Hand-Back | Best For |
| :--- | :--- | :--- | :--- | :--- |
| `quiet` | Quiet | Linear smooth curve | `< 64°C` | Whisper-quiet daily work |
| `balanced` | Balanced | Stepped curve | `< 58°C` | Everyday coding, browsing, and burst loads |
| `performance` | Performance | Linear smooth curve | `< 52°C` | Proactive cooling for sustained CPU/GPU workloads |
| `sustained` | Sustained | Stepped curve | `< 55°C` | Low idle floor with steady high-load acoustics |
| `max` | Max Cooling | Full speed | None | Continuous `6800+ RPM` maximum cooling |

- **Stepped (`step`) & Linear (`linear`) anti-hunting control**: combines hysteresis deadbands (`step_hysteresis_c`, `hysteresis_rpm`), downshift hold timers (`downshift_hold_seconds`), first-order smoothing, slew-rate limiting, and automatic return to macOS fan control below `auto_below_c`.

### 2. Multi-Layer Hardware Safety & Watchdog
- **Strict hardware clamping**: every target RPM is bounded inside the live hardware `F%dMn .. F%dMx` range read from AppleSMC.
- **Independent Watchdog daemon**: `com.local.macfanctl.watchdog` verifies the main daemon heartbeat every 5 seconds and automatically restores macOS auto fan control if the heartbeat goes stale for 30 seconds.
- **Sleep / Wake safe**: subscribes to `IORegisterForSystemPower` to hand fans back to macOS before sleep and resets filters cleanly on wake.
- **Fail-safe recovery**: returns fans to system auto on 3 consecutive sensor or SMC write failures or `SIGTERM/SIGINT`, filters power-gated idle GPU thermal diode dropouts, detects external SMC contention, and enforces a 95°C emergency full-speed override across all modes.

### 3. Native SwiftUI Dashboard, Optional Telemetry & Menu Bar App
- **Light / Dark / Follow System appearance** plus instant **English / Simplified Chinese** switching without restart.
- **Optional system telemetry**: toggle CPU Load, GPU Utilization (`IOAccelerator`), Memory (matching macOS Activity Monitor's `App + Wired + Compressed` formula), Power, Disk I/O, and Network independently — and separately choose visibility for the Menu Bar Popover and Console Overview. When hidden or disabled, background sampling stops completely.
- **Customizable menu bar**: 4 display modes (`Icon Only`, `Icon + Value`, `Compact Stack`, `Text Only`) and 6 template icons. Stationary by default, with optional RPM-responsive animation.
- **24-hour & overnight schedules**: drag bars or edge handles cleanly in 15-minute increments, including cross-midnight overnight rules (e.g. `22:00 – 08:00`).

### 4. Structured JSON CLI & 10-Tool MCP Server
Control fan policies, temporary RPM overrides, and schedules from shell scripts or AI coding assistants (**Claude Desktop**, **Cursor**, **Antigravity**) over `/var/run/macfanctl.sock`:

```json
{
  "mcpServers": {
    "macfanctl": {
      "command": "/Applications/MacFanCtl.app/Contents/Resources/macfanctl-mcp",
      "args": []
    }
  }
}
```

**Exposed MCP Tools:** `get_status`, `get_policy`, `validate_policy`, `save_policy`, `set_profile`, `set_temporary_override`, `clear_override`, `follow_schedule`, `restore_auto`, `resume`.

---

## Installation

### Option 1: DMG Package (Recommended)
1. Download `macfanctl-0.8.2.dmg` from **[GitHub Releases](https://github.com/W-Cyrus/macfanctl/releases/latest)**.
2. Open the DMG and drag **MacFanCtl.app** into **Applications**.
3. Launch **MacFanCtl** and approve the one-time administrator prompt to install the background LaunchDaemon and Watchdog.

> The release DMG is ad-hoc signed (not Apple-notarized). If Gatekeeper warns on first launch, right-click **MacFanCtl.app → Open**, or allow it under **System Settings → Privacy & Security**.

### Option 2: Build from Source
Requires an Apple Silicon Mac, macOS 13+, Xcode Command Line Tools, and Swift 6.1+ (for `macfanctl-mcp`):

```bash
make            # Build build/macfanctl and build/MacFanCtlMenuBar
make test       # Run all 5 deterministic unit test suites (no root/SMC needed)
make mcp        # Build stdio MCP server build/macfanctl-mcp
make dmg        # Build dist/macfanctl-0.8.2.dmg with preflight verification

sudo ./build/macfanctl install --config ./config.example.json
```

### Uninstall
```bash
sudo /usr/local/bin/macfanctl uninstall          # Remove daemons and restore system auto (keeps config)
sudo /usr/local/bin/macfanctl uninstall --purge  # Remove daemons and delete config
```

---

## CLI Quick Reference

```bash
macfanctl status [--json]
macfanctl profiles [--json]
macfanctl probe
sudo macfanctl run [--once]
sudo macfanctl restore

# Admin socket commands (no sudo needed for local admin users)
macfanctl control status --json
macfanctl control set-profile performance --json
macfanctl control set-override --rpm 4200 --duration 300 --label "Build" --json
macfanctl control clear-override --json
macfanctl control follow-schedule --json
macfanctl control restore-auto --json
```

---

## Frequently Asked Questions (FAQ)

### Which Macs are supported?
All Apple Silicon Macs with internal fans — including M1 / M1 Pro / M1 Max / M1 Ultra, M2 / M2 Pro / M2 Max / M2 Ultra, M3 / M3 Pro / M3 Max, M4 / M4 Pro / M4 Max, and M5 MacBook Pro, Mac Studio, Mac mini, and iMac running macOS 13 Ventura or newer. Fanless MacBook Air models have no fans to control.

### Is MacFanCtl a free alternative to Macs Fan Control or TG Pro?
Yes. MacFanCtl is 100% free and MIT open-source, written natively in Swift, SwiftUI, and C for Apple Silicon, with built-in curves, overnight schedules, watchdog safety, CLI, and MCP automation.

### Can I hide CPU, GPU, and memory monitors and use it only for fan control?
Yes. Open **Settings → Monitors** (or click the grid icon in the Console Overview header) to toggle individual telemetry items or disable telemetry separately in the Menu Bar Popover and Console Overview.

### Does it match macOS Activity Monitor memory usage?
Yes. MacFanCtl uses the exact same `App Memory (internal − purgeable) + Wired + Compressed` calculation as macOS Activity Monitor, with a hover breakdown tooltip.

---

## License

Released under the [MIT License](LICENSE).
