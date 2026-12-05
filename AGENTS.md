# Repository Guidelines

## Project Structure

- `src/` contains the Swift daemon and CLI. `Control.swift` computes fan targets, `Engine.swift` runs the control loop, and `smc.c` and `smc.h` bridge to AppleSMC through IOKit.
- `menubar/` contains the AppKit status item and SwiftUI dashboard. `shared/` holds the socket client and models, and `mcp/` holds the MCP adapter.
- `tests/` holds the Swift test executables. `scripts/` builds the DMG and generates app icons. `probe/` contains hardware diagnostic sources. `config.example.json` documents the configuration shape.

## Build and Development

Use an Apple Silicon Mac with macOS 13 or later, Xcode Command Line Tools, and Swift 6.1 or later to build MCP.

- `make` builds `build/macfanctl` and `build/MacFanCtlMenuBar`.
- `make test` runs the Swift control, configuration, and socket interface checks.
- `make preview` renders the menu-bar variants to `build/status-preview.png`.
- `make dmg` packages the app under `dist/`.
- `make mcp` builds the stdio MCP server. Open MacFanCtl from the menu bar to test the native window.

## Coding Style

Use four-space indentation in Swift and C. Follow `UpperCamelCase` for Swift types, `lowerCamelCase` for Swift members, and the `smc_` prefix for C bridge functions. Preserve `snake_case` configuration keys. Keep the native app, CLI, and MCP on the shared socket client.

## Testing

Add deterministic `check` cases to `ControlTests.swift` for fan policy changes and `ConfigTests.swift` for validation and compatibility changes. These standalone Swift executables run without root or SMC access. For native UI changes, check light, dark, and narrow layouts.

## Commits and Pull Requests

Use short, imperative Conventional Commit subjects such as `fix(console): prevent chart label overlap`. In pull requests, describe the behavior change, list the checks you ran, link any related issue, and include screenshots for visible changes.
