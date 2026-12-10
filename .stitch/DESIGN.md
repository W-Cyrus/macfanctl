---
name: MacFanCtl — Machined Thermal Precision
colors:
  surface: '#f5f7fa'
  surface-dim: '#e9eef5'
  surface-bright: '#ffffff'
  surface-container-lowest: '#ffffff'
  surface-container-low: '#f2f5f9'
  surface-container: '#eceff5'
  surface-container-high: '#e2e8f0'
  surface-container-highest: '#d4dce7'
  on-surface: '#111827'
  on-surface-variant: '#475569'
  inverse-surface: '#0f1219'
  inverse-on-surface: '#f5f7fa'
  outline: '#64748b'
  outline-variant: '#cbd5e1'
  surface-tint: '#0ea5e9'
  primary: '#0ea5e9'
  on-primary: '#ffffff'
  primary-container: '#e0f2fe'
  on-primary-container: '#0369a1'
  inverse-primary: '#38bdf8'
  secondary: '#6366f1'
  on-secondary: '#ffffff'
  secondary-container: '#eef2ff'
  on-secondary-container: '#4338ca'
  tertiary: '#14b8a6'
  on-tertiary: '#ffffff'
  tertiary-container: '#ccfbf1'
  on-tertiary-container: '#0f766e'
  error: '#dc2626'
  on-error: '#ffffff'
  error-container: '#fee2e2'
  on-error-container: '#991b1b'
  background: '#ffffff'
  on-background: '#111827'
  surface-variant: '#eceff5'
  dark-canvas: '#0f1219'
  dark-surface: '#181c26'
  dark-surface-subtle: '#141822'
  dark-on-surface: '#f5f7fa'
  dark-on-surface-variant: '#94a3b8'
  thermal-cool: '#3b82f6'
  thermal-normal: '#0ea5e9'
  thermal-warm: '#f59e0b'
  thermal-hot: '#ef4444'
  thermal-critical: '#dc2626'
  status-running: '#10b981'
typography:
  hero-display:
    fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "Inter", sans-serif'
    fontSize: 72px
    fontWeight: '700'
    lineHeight: 74px
    letterSpacing: -0.04em
  section-heading:
    fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "Inter", sans-serif'
    fontSize: 40px
    fontWeight: '600'
    lineHeight: 46px
    letterSpacing: -0.03em
  body-base:
    fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Inter", sans-serif'
    fontSize: 17px
    fontWeight: '400'
    lineHeight: 27px
    letterSpacing: -0.01em
  ui-compact:
    fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Inter", sans-serif'
    fontSize: 14px
    fontWeight: '500'
    lineHeight: 20px
    letterSpacing: '0'
  code-mono:
    fontFamily: '"SF Mono", ui-monospace, Menlo, monospace'
    fontSize: 13.5px
    fontWeight: '400'
    lineHeight: 22px
    letterSpacing: '0'
rounded:
  sm: 0.5rem
  DEFAULT: 0.75rem
  md: 1.125rem
  lg: 1.5rem
  xl: 1.75rem
  full: 9999px
spacing:
  unit: 8px
  xs: 8px
  sm: 16px
  md: 24px
  lg: 40px
  xl: 64px
  section: 112px
  gutter: 24px
  margin-mobile: 20px
  margin-desktop: 48px
---

# Design System: MacFanCtl

## 1. Visual Theme & Atmosphere

MacFanCtl embodies the theatrical precision of Apple Silicon Pro hardware: opening on a deep **Space Black anodized studio canvas (`#000000`)** with sculpted cool-titanium specular lighting and machined metallic display gradients, then transitioning seamlessly into **Apple Gallery Light (`#F5F5F7` / `#FFFFFF`)** interactive Bento modules before returning to Space Black engineering theater. Derived directly from the application's SwiftUI dashboard (`menubar/DashboardStyle.swift`) and procedural brushed-aluminum turbine icon (`scripts/make-icon.swift`), surfaces rely on optical glass translucency, continuous `24px–28px` super-ellipse radii, and crisp `1px` top-edge specular hairlines rather than heavy borders or decorative chrome.

Every major chapter is built as a tactile, playable hardware instrument: visitors can click the live macOS menu bar popover in the hero, wipe a titanium divider across native Dark and Light app screenshots, drag real fan-curve control points with magnetic snapping, customize menu bar icons and impeller styles, scrub a 24-hour circadian dial, inspect live AppleSMC die probes, and inject real watchdog and thermal faults to watch hardware fail-safes respond in real time.

## 2. Color Palette & Roles

### Primary Foundation
- **Gallery White (`#FFFFFF`)**: Primary editorial canvas and elevated instrument surfaces in Light mode, delivering clean negative space around hardware screenshots and curves.
- **Silver Mist (`#F2F5F9`)**: Native app canvas (`InterfaceTint.canvasBackground`) and subtle alternating page sections, giving gentle cool architectural depth without visual heaviness.
- **Machined Cloud (`#ECEFF5`)**: Recessed input tracks, segmented control wells, and secondary comparison surfaces (`InterfaceTint.cardSubtle`).
- **Anodized Obsidian (`#0F1219`)**: Dark-mode native canvas and dedicated engineering/architecture web showcase bands, creating dramatic contrast for dark-mode screenshots, turbine gauges, and CLI/MCP code stages.
- **Graphite Instrument (`#181C26`)**: Dark-mode elevated panel surface (`InterfaceTint.cardSurface`), framed by hairline `rgba(255,255,255,0.085)` strokes and subtle top-edge light reflections.

### Accent & Interactive
- **Coolant Sky (`#0EA5E9` light / `#38BDF8` dark)**: Signature interactive accent (`InterfaceTint.accent`) used for primary actions, active curve lines, selected segmented tabs, and focus rings.
- **Deep Arctic (`#0369A1`)**: High-contrast light-mode link and status text tone guaranteeing WCAG AA+ legibility over pale blue tints.
- **Silicon Indigo (`#6366F1` light / `#818CF8` dark)**: Secondary data accent (`InterfaceTint.alternate`) reserved for GPU telemetry overlays and secondary ambient radial glints.
- **Precision Mint (`#14B8A6` light / `#2DD4BF` dark)**: Tertiary accent (`InterfaceTint.mint`) used for balanced fan curve interpolation and secondary telemetry rings.

### Typography & Text Hierarchy
- **Carbon Ink (`#111827`)**: Primary headlines, display readouts, and high-contrast light-mode copy.
- **Slate Instrument (`#334155` / `#475569`)**: Primary body prose and telemetry labels (`InterfaceTint.telemetryLabel`), softened slightly from pure black for comfortable long-form reading.
- **Muted Pewter (`#556378` light / `#94A3B8` dark)**: Captions, axis ticks, and secondary metadata (`InterfaceTint.mutedLabel`), calibrated to maintain `>= 4.5:1` WCAG AA contrast.
- **Frost White (`#F5F7FA`)**: Primary text over Anodized Obsidian dark bands.

### Functional States
- **Daemon Active Emerald (`#10B981` light / `#34D399` dark)**: Live daemon running status and verification confirmations (`InterfaceTint.emerald`).
- **Thermal Idle Blue (`#3B82F6`)**: Cool silicon states (`<= 55°C`), system-auto hand-back region.
- **Thermal Normal Teal (`#0EA5E9` -> `#14B8A6`)**: Everyday load band (`55°C–72°C`).
- **Thermal Warm Amber (`#F59E0B` / `#B45309` ink)**: Elevated thermal load (`72°C–85°C`) and downshift-hold countdowns.
- **Thermal Critical Crimson (`#DC2626` / `#EF4444`)**: High heat (`>= 85°C`) and mandatory `95°C` emergency full-speed safety threshold.

## 3. Typography Rules

### Hierarchy & Weights
The typography system uses a single crisp sans-serif system stack (`-apple-system, BlinkMacSystemFont, "SF Pro Display" / "SF Pro Text", "PingFang SC", "Inter", sans-serif`) paired exclusively with a monospace stack (`"SF Mono", ui-monospace, Menlo, monospace`) inside genuine CLI commands and JSON MCP configuration blocks. Every numerical readout (temperatures, RPM values, timers, power watts) applies `font-variant-numeric: tabular-nums` so live readouts never jitter horizontally.

- **Hero Display (`<h1>`)**: `clamp(3rem, 6.2vw, 5rem)`, weight `700`, tight `1.04` line-height, `-0.04em` letter-spacing. Commands the top viewport with monumental architectural proportion.
- **Section Heading (`<h2>`)**: `clamp(2rem, 3.6vw, 2.75rem)`, weight `600`, `1.12` line-height, `-0.03em` letter-spacing. Every section opens directly with a benefit-led heading—never preceded by uppercase eyebrow kickers.
- **Body Scale (Strict 3-Step Discipline below Hero)**:
  - `--text-heading` (`clamp(1.75rem, 3.2vw, 2.5rem)`): Major section titles.
  - `--text-body` (`1.0625rem` / `17px`, line-height `1.6`): Consistent across all body paragraphs, feature descriptions, FAQ answers, and list items (`max-width: 62ch`). Subheadings (`<h3>`) stay at body/compact prominence differentiated through `600` weight and Carbon Ink color rather than inventing extra intermediate sizes.
  - `--text-sm` (`0.875rem` / `14px`, line-height `1.45`): Navigation links, segmented control labels, table headers, code labels, and footers. Zero text below `13px` appears above the fold.

### Spacing Principles
- Display headings tighten tracking (`-0.03em` to `-0.04em`) to echo Apple hardware keynotes; Chinese (`PingFang SC`) headlines inherit balanced optical tracking (`-0.015em`) so CJK glyphs never collide.
- Sentence case is used across all English UI controls, segmented toggles, and comparison table headers.

## 4. Component Stylings

### Buttons
- **Primary Action Pill**: Full capsule radius (`9999px`), filled in high-contrast Carbon Ink (`#111827` with `#FFFFFF` text on light surfaces) or Coolant Sky (`#0EA5E9` / `#FFFFFF` on dark surfaces), generous horizontal padding (`24px` x `12px`), brisk `180ms cubic-bezier(0.22, 1, 0.36, 1)` hover elevation and background shift. Maximum one primary CTA per marketing section.
- **Secondary Text Link**: Clean Coolant Sky / Deep Arctic inline link with subtle chevron nudge (`transform: translateX(3px)` on hover), avoiding redundant button walls.

### Instrument Panels & Showcase Frames
- Derived from SwiftUI `PanelSurface`: continuous `18px–24px` border radius, crisp `1px` translucent hairline stroke (`rgba(15, 23, 42, 0.08)` light / `rgba(255, 255, 255, 0.1)` dark), top-edge specular sheen, and soft layered ambient drop shadows (`0 20px 50px rgba(15, 23, 42, 0.08)`).
- Real macOS window screenshots are framed cleanly without nested card-in-card cages—using negative space and delicate elevation so the native SwiftUI chrome speaks for itself.

### Navigation
- Single-line floating sticky header (`height: 56px`), borderless and transparent over the hero at scroll `y = 0`, transitioning smoothly into frosted translucent glass (`backdrop-filter: blur(18px) saturate(180%)`) with a `1px` hairline bottom divider once scrolled.
- Brand mark (`MacFanCtl` with machined mini-turbine emblem) carries noticeably stronger weight (`600`, `16px`) than menu anchors (`14px`, medium). Includes a crisp `EN / 中文` path switcher connecting `/` and `/zh/` for full bilingual SEO parity.

### Segmented Controls & Interactive Workbench
- Directly modeled on `SpringSegmentedTabs` from `DashboardStyle.swift`: recessed pill track (`Machined Cloud` / `rgba(255,255,255,0.06)`), sliding elevated white/graphite indicator pill, keyboard-accessible `role="tablist"` / radio semantics, and crisp hover feedback.
- Used for switching live app screenshots (Overview Light/Dark, Curve Editor, 24h Schedule, Sensor Heatmap, Settings, Menu Bar Popover), testing all 5 built-in fan profiles (`Quiet`, `Balanced`, `Performance`, `Sustained`, `Max Cooling`) on an interactive Canvas/SVG thermal curve simulator, and switching between DMG Install / Source Build / CLI / MCP setup views.

### Interactive Thermal Curve & Safety Simulator (Domain-Specific)
- Mirrors `CurveCanvasView.swift`: renders the exact step and linear profiles from `config.example.json` (`auto_below_c`, `step_hysteresis_c`, `downshift_hold_seconds`, `95°C` emergency full-speed wall), with an interactive temperature slider (`35°C–100°C`) that computes live target RPM, acoustic whisper level (`Silent`, `Whisper Quiet`, `Very Quiet`, `Gentle Breeze`, `Audible`, `Full Blast`), and animates a precision turbine SVG proportional to real RPM (paused when `prefers-reduced-motion: reduce`).

## 5. Layout Principles

### Grid & Structure
- **Container Max-Width**: `1160px` for editorial grids and interactive stages, `1280px` for full-width product window showcases, with full-bleed (`100%`) surface bands alternating between Gallery White, Silver Mist, and Anodized Obsidian.
- **Breakpoints**: Mobile-first fluid layout scaling cleanly at `640px`, `900px`, and `1160px`.
- **Opening Screen Composition**: Full-width centered monumental headline + crisp single-line benefit subcopy + primary DMG download action above a wide, elevated native macOS MacFanCtl showcase stage visible above the fold (with live Light/Dark appearance toggle right on the product stage). No 50/50 split hero template and no hero bottom KPI strip.

### Whitespace Strategy
- Built on an `8px` spatial unit (`16px` / `24px` component gaps, `96px–128px` vertical section breathing room on desktop, `64px–80px` on mobile).
- Sections vary rhythm deliberately: monumental centered product showcase -> interactive curve & anti-hunting simulator -> full-bleed dark-mode architecture & hardware safety stage -> tabbed native interface gallery -> clean installation / CLI / MCP developer workbench -> editorial comparison table & semantic `<details>` FAQ.

### Responsive Behavior & Touch
- Desktop nav collapses cleanly into a lightweight accessible native popover/disclosure sheet on narrow screens (`<= 768px`) with `>= 44px` tap targets.
- Code blocks scroll cleanly inside contained horizontal regions with one-click Copy buttons so mobile viewports (`390x844`) maintain zero horizontal page overflow.

## 6. Design System Notes for Stitch Generation

### Language to Use
Describe the interface as "Apple Silicon industrial minimalism," "machined aluminum and frosted glass instrument panels," "crisp gallery-white whitespace alternating with anodized obsidian hardware showcase stages," and "calm precision telemetry with tabular numbers and restrained thermal spectrum highlights."

### Color References
Anchor light layouts on Gallery White (`#FFFFFF`) and Silver Mist (`#F2F5F9`) with Carbon Ink (`#111827`) headlines and Slate Instrument (`#475569`) copy. Anchor dark engineering bands on Anodized Obsidian (`#0F1219`) and Graphite Instrument (`#181C26`). Reserve Coolant Sky (`#0EA5E9` / `#38BDF8`) for active controls and curve accents, and apply the Thermal Spectrum (`#3B82F6` -> `#14B8A6` -> `#F59E0B` -> `#DC2626`) strictly to temperature zones and safety thresholds.

### Component Prompts
- **Hero Product Stage**: Centered monumental Apple-style display headline over a luminous Gallery White backdrop transitioning softly into Silver Mist, with one crisp Carbon Ink pill download CTA hovering above a wide floating macOS SwiftUI console window that lets visitors toggle seamlessly between native Light and Dark mode screenshots.
- **Interactive Fan Curve Workbench**: Two-column interactive instrument panel featuring a pill segmented selector for the five thermal profiles (`Quiet`, `Balanced`, `Performance`, `Sustained`, `Max`), a clean interactive temperature-to-RPM chart showing the shaded System Auto zone and red `95°C` emergency line, and a real-time temperature slider updating RPM readout and acoustic noise tier in tabular numerals.
- **Anodized Obsidian Safety & Developer Stage**: Full-bleed `#0F1219` section presenting multi-layer AppleSMC hardware safeguards alongside a crisp tabbed terminal/JSON workbench for CLI automation and the 10-tool MCP server configuration.

### Incremental Iteration
Prioritize visual calm and typography hierarchy first; strip away any decorative badges, eyebrow kickers, or nested card borders before tuning spacing. Verify both `1440x900` desktop and `390x844` mobile viewports with Chrome DevTools to confirm single-line desktop navigation, smooth scrolled header glass separation, crisp screenshot legibility, and zero layout shifts.
