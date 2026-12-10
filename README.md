# MacFanCtl — Free Open-Source Mac Fan Control / 苹果电脑风扇控制 (Apple Silicon)

<p align="center">
  <strong>简体中文</strong> | <a href="README_EN.md">English</a> | <a href="https://w-cyrus.github.io/macfanctl/zh/">官网 / Website</a>
</p>

<p align="center">
  <strong>Native Apple Silicon (M1 / M2 / M3 / M4 / M5) Mac Fan Control (MacFan) daemon, SwiftUI dashboard, menu bar app, CLI &amp; MCP server for macOS</strong><br/>
  <sub>免费开源的苹果风扇控制与 Mac 温控工具（Apple Silicon M1–M5 专属）· 原生 SwiftUI 控制台、菜单栏面板、JSON CLI 与本地 MCP 服务</sub>
</p>

<p align="center">
  <a href="https://w-cyrus.github.io/macfanctl/zh/"><img src="https://img.shields.io/badge/website-macfanctl-0EA5E9.svg" alt="MacFanCtl Official Website" /></a>
  <a href="https://github.com/W-Cyrus/macfanctl/releases/latest"><img src="https://img.shields.io/badge/version-0.8.2-blue.svg" alt="MacFanCtl Version 0.8.2" /></a>
  <img src="https://img.shields.io/badge/platform-Apple%20Silicon%20(M1%E2%80%93M5)-black.svg" alt="Apple Silicon M1 M2 M3 M4 M5 Only" />
  <img src="https://img.shields.io/badge/macOS-13%2B-007AFF.svg" alt="macOS 13 Ventura, 14 Sonoma, 15 Sequoia and newer" />
  <img src="https://img.shields.io/badge/Swift-5%20%2F%206.1-F05138.svg" alt="Built with Swift and SwiftUI" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green.svg" alt="MIT Open Source License" /></a>
</p>

**Author / 作者：** [W-Cyrus](https://github.com/W-Cyrus) · **[官方宣传页 / Official Website](https://w-cyrus.github.io/macfanctl/zh/)** · **[下载最新版 DMG / Download Latest Release](https://github.com/W-Cyrus/macfanctl/releases/latest)**

**MacFanCtl（MacFan）** 是一款免费开源的**苹果风扇控制 / Mac 风扇控制（Mac Fan Control）**与散热管理工具，也是 Macs Fan Control 与 TG Pro 的 Apple Silicon 原生开源替代方案。它直接通过 IOKit 读写 `AppleSMC`，在 M1 / M2 / M3 / M4 / M5 系列苹果电脑（MacBook Pro、Mac Studio、Mac mini 与 iMac）上实现高可靠性闭环风扇控温、按需开启的硬件遥测，以及面向自动化脚本与 AI Agent 的 CLI / MCP 控制接口。

> **硬件与系统要求 / Requirements：仅支持 Apple Silicon（M1 / M2 / M3 / M4 / M5 及后续芯片），macOS 13 Ventura 及以上。**  
> Intel Mac 的 SMC 键编码与风扇布局不同，本工具未做适配，请勿在 Intel Mac 上安装。

---

## 为什么选择 MacFanCtl / Highlights

| 特性维度 | MacFanCtl (MIT 开源免费) | 传统商业风扇工具 |
| :--- | :--- | :--- |
| **Apple Silicon 原生支持** | 直接通过 IOKit 读写 `AppleSMC`，原生 `arm64` 编译 | 多为跨代架构兼容 |
| **控温算法** | 五套精调策略 + 阶梯/线性双算法 + 滞回防抖 + 降档保持 + 双向限速 | 常见简单线性插值，边界易拉锯 |
| **安全兜底** | 硬件 `F*Mn..F*Mx` 限幅 + 独立 Watchdog 看门狗 + 休眠自动归还 + 95°C 紧急满转 | 依赖主进程常驻 |
| **原生界面与主题** | SwiftUI 控制台 + 菜单栏 Popover，支持 **浅色 / 深色 / 跟随系统** 与中英热切换 | 部分为 Qt/旧框架界面 |
| **可选项系统监控** | CPU / GPU / 内存（对齐 macOS 活动监视器）/ 功耗 / 磁盘 / 网络均支持按需开关，关闭即停采 | 常强制捆绑常驻监控 |
| **自动化与 AI 接入** | 内置结构化 JSON CLI 与 **10 工具 MCP Server**（Claude / Cursor / Antigravity） | 无原生 CLI / MCP |

---

## 界面预览 / Screenshots

### 菜单栏快捷面板（浅色 / 深色）

| 浅色模式 Light | 深色模式 Dark |
| :---: | :---: |
| <img src="docs/screenshots/popover-light.png" width="336" alt="MacFanCtl macOS Apple Silicon Fan Control Menu Bar Popover Light Mode" /> | <img src="docs/screenshots/popover-dark.png" width="336" alt="MacFanCtl macOS Apple Silicon Fan Control Menu Bar Popover Dark Mode" /> |

### 原生控制窗口（浅色 / 深色）

| 实时监控 Overview (Light) | 实时监控 Overview (Dark) |
| :---: | :---: |
| <img src="docs/screenshots/overview-light.png" width="460" alt="MacFanCtl SwiftUI Fan Control Dashboard Overview Light Theme" /> | <img src="docs/screenshots/overview-dark.png" width="460" alt="MacFanCtl SwiftUI Fan Control Dashboard Overview Dark Theme" /> |

| 策略曲线编辑 Profiles | 24 小时昼夜与跨天定时 Schedule |
| :---: | :---: |
| <img src="docs/screenshots/profiles.png" width="460" alt="MacFanCtl Custom Fan Curve Editor for Apple Silicon Mac" /> | <img src="docs/screenshots/schedule.png" width="460" alt="MacFanCtl 24-Hour Overnight Fan Schedule Timeline" /> |

| 全传感器热力图 Sensors Heatmap | 外观主题、菜单栏与双语设置 Settings |
| :---: | :---: |
| <img src="docs/screenshots/sensors.png" width="460" alt="MacFanCtl Apple Silicon CPU GPU Thermal Sensor Heatmap" /> | <img src="docs/screenshots/settings.png" width="460" alt="MacFanCtl Appearance Theme Light Dark System and Menu Bar Settings" /> |

---

## 核心特性 / Core Features

### 1. 五套专业调优策略 + 双控制算法
内置五套针对 Apple Silicon 热特征精调的温控策略，均支持在「策略」页可视化拖拽控制点（`0.5°C / 50 RPM` 步进）与高级防抖参数自定义：

| 策略 ID | 中文 / 英文名称 | 控制方式 | 自动交还 | 特点 |
| :--- | :--- | :--- | :--- | :--- |
| `quiet` | 静音优先 / Quiet | 线性平滑曲线 | `< 64°C` | 日常静音优先，缓慢降温防拉锯 |
| `balanced` | 日常均衡 / Balanced | 阶梯控温 | `< 58°C` | 默认推荐，兼顾静音与负载响应 |
| `performance` | 性能释放 / Performance | 线性平滑曲线 | `< 52°C` | 提前积极散热，持续释放性能 |
| `sustained` | 持续高载 / Sustained | 阶梯控温 | `< 55°C` | 更强低负载底噪抑制与高负载降噪稳态 |
| `max` | 全速散热 / Max Cooling | 全速直驱 | `无` | `6800+ RPM` 持续满转压制高热 |

- **阶梯控制（`step`）**：升温立即响应下一档；降温需低于当前档位边界 `step_hysteresis_c` 并持续 `downshift_hold_seconds` 才降档，彻底消除边界反复跳变。
- **线性平滑（`linear`）**：按相邻控制点分段线性插值并配合一阶低通滤波、RPM 双向死区（`hysteresis_rpm`）、受控回落保持及高热旁路（接近紧急阈值时绕过平滑直拉高转）。
- **自动交还滞回**：低于 `auto_below_c` 将风扇交还 macOS 系统控制（允许风扇按原厂策略停转），温度回升超过 `auto_hysteresis_c` 后才重新接管。
- **双向限速（Slew Limiting）**：限制非紧急状态下的升降速斜率（默认降速上限 `800 RPM/s`），避免轴承启停冲击声。

### 2. 多层硬件安全与休眠兜底
- **硬件限幅**：所有写入 RPM 在进 `SMC` 前严格钳制在当前风扇真实读取到的 `F%dMn .. F%dMx` 硬件区间内，永不越界。
- **独立 Watchdog 看门狗**：`com.local.macfanctl.watchdog` 每 5 秒巡检主守护进程心跳；若心跳超时 30 秒，立即自动将风扇归还系统控制。
- **休眠 / 唤醒保护**：通过 IOKit `IORegisterForSystemPower` 监听系统休眠事件——进入休眠前主动把风扇归还 macOS，唤醒后重置滞回与滤波状态，避免跨休眠时段状态错乱。
- **异常自愈与防冲突**：温度传感器连续 3 次读取失败、连续写 SMC 失败或收到 `SIGTERM/SIGINT` 时立即退回系统自动；自动过滤 GPU 深度休眠断电时的异常低温探头读数；检测到外部改写 `F*Tg` 漂移时日志告警并重新校准；启动前检查是否与 `Macs Fan Control` 同时运行。
- **紧急满转保护**：无论当前处于何种模式或定时规则，只要任意 CPU (`Tp*/Te*`) 或 GPU (`Tg*`) 传感器达到 `emergency_temp_c`（默认 `95°C`），立即全速散热。

### 3. 原生 SwiftUI 控制台、可选项遥测与菜单栏 Popover
- **可选项系统监控（零闲置开销）**：`CPU 负载`、`GPU 负载`（IOAccelerator）、`内存占用`、`实时功耗`、`磁盘读写`、`网络速率` 均可在「设置 → 监控模块」或控制台右上角快捷菜单按需开启/隐藏，支持分别控制**菜单栏面板**与**控制台状态页**显示；关闭或隐藏时自动停止后台采样。
- **对齐 macOS 活动监视器的内存统计**：内存占用严格采用与系统「活动监视器」一致的计算口径（`App 内存 (internal − purgeable) + 联动内存 (wired) + 被压缩内存 (compressed)`），悬停可查看完整明细。
- **外观风格与双语热切换**：在「设置 → 外观与菜单栏」支持 **浅色 / 深色 / 跟随系统** 三种显示风格与 **跟随系统 / 简体中文 / English** 双语秒级无重启切换。
- **三款动态涡轮图标 & 菜单栏定制**：
  - 主面板与 Popover 支持 **精工涡轮 / 霜白液态玻璃 / 哑光银翼四叶** 三种风扇视觉样式。
  - 菜单栏支持 **仅图标 / 图标 + 单值 / 紧凑双行 / 仅文字** 四种排布与六款模板图标，默认保持静止图标（可在设置中按需开启随转速动态旋转），并随浅色/深色菜单栏自动适应。
  - **告警自动升格**：仅图标模式下，触发紧急满转或后台离线会自动升格显示文字告警。
- **跨天 24 小时定时 & 双向实时同步**：Popover 与控制台状态页/策略页双向即时同步当前生效策略（即使处于低温自动交还期也清晰标示）；「定时」页支持平滑拖拽与**跨天时段**（如 `22:00 – 次日 08:00`）。

### 4. 结构化 JSON CLI 与 MCP Server（10 个工具）
通过 `/var/run/macfanctl.sock` 本地管理员 Unix socket 提供完整闭环控制，供脚本与 Claude Desktop / Cursor / Antigravity 等 AI Agent 直接调用。

---

## 安装与使用 / Installation

### 方式一：下载 DMG 安装包（推荐）
1. 前往 **[GitHub Releases](https://github.com/W-Cyrus/macfanctl/releases/latest)** 下载 `macfanctl-0.8.2.dmg`（或本地执行 `make dmg` 构建）。
2. 双击打开 DMG，将 **MacFanCtl.app** 拖入 `Applications`（应用程序）文件夹。
3. 从「应用程序」启动 `MacFanCtl`，首次运行会弹窗引导安装 `root` 后台守护进程与 Watchdog，点击「安装」并输入管理员密码即可生效。

> 安装包采用 ad-hoc 本地签名（未经过 Apple 公证）。若初次打开出现 Gatekeeper 拦截，可在访达右键点击应用选择「打开」，或在 **系统设置 → 隐私与安全性** 中点击「仍要打开」。

### 方式二：源码编译安装
依赖 **Apple Silicon Mac**、**macOS 13+**、**Xcode Command Line Tools** 与 **Swift 6.1+**（编译 MCP 工具必需）：

```bash
make            # 编译 build/macfanctl 与 build/MacFanCtlMenuBar
make test       # 运行 5 套确定性单元测试（无需 root 或真实 SMC）
make preview    # 生成菜单栏全模式预览图 build/status-preview.png
make mcp        # 编译本地 stdio MCP 服务 build/macfanctl-mcp
make dmg        # 一键打包 dist/macfanctl-0.8.2.dmg（自动预检架构、minOS 与签名）

sudo ./build/macfanctl install --config ./config.example.json
```

### 升级与卸载
- **升级**：替换 `/Applications/MacFanCtl.app` 后，右键菜单栏图标选择 **「重启 / 修复后台服务…」** 即可原子更新 `/usr/local/bin/macfanctl` 与 LaunchDaemons，现有配置默认保留。
- **卸载**：
  ```bash
  sudo /usr/local/bin/macfanctl uninstall          # 卸载服务并还原风扇至系统自动（保留配置）
  sudo /usr/local/bin/macfanctl uninstall --purge  # 彻底卸载并删除配置文件
  ```

---

## CLI 与 MCP 接入

### CLI 常用命令

```bash
macfanctl status [--json]            # 查询状态（优先走守护进程 socket，离线时直读 SMC）
macfanctl profiles [--json]          # 查看当前配置的所有策略
macfanctl probe                      # 探测机器上的风扇参数与 CPU/GPU 传感器前缀
sudo macfanctl run [--once]          # 前台运行（--once 试运行 5 秒后自动归还系统）
sudo macfanctl restore               # 紧急一键还原系统自动控扇

# 面向自动化的管理员控制接口（无需 sudo，通过 /var/run/macfanctl.sock 鉴权）
macfanctl control status --json
macfanctl control policy get --json > policy.json
macfanctl control policy validate --file policy.json --json
macfanctl control policy save --file policy.json --json
macfanctl control set-profile performance --json
macfanctl control set-override --rpm 4200 --duration 300 --label "Build" --json
macfanctl control clear-override --json
macfanctl control follow-schedule --json
macfanctl control restore-auto --json
```

### MCP Server 配置
将以下配置添加到 **Claude Desktop** (`~/Library/Application Support/Claude/claude_desktop_config.json`)、**Cursor** (`~/.cursor/mcp.json`) 或 **Antigravity** (`~/.gemini/config/mcp_config.json`)——也可在应用 **设置 → CLI 与 MCP** 一键复制：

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

**已暴露的 10 个 MCP Tools：**
- `get_status` — 读取温度、风扇转速、实时功耗、热状态、激活模式与接管倒计时
- `get_policy` / `validate_policy` / `save_policy` — 乐观锁 revision 校验、策略与 24h 定时热更新
- `set_profile` — 手动切换策略
- `set_temporary_override` / `clear_override` — 限时固定转速、临时策略或临时系统自动
- `follow_schedule` / `restore_auto` / `resume` — 恢复定时、交还系统自动或恢复守护控温

---

## 配置文件与安全模型

- **配置文件位置**：`/Library/Application Support/macfanctl/config.json`（`root:wheel 0644`），完整示例见 [`config.example.json`](config.example.json)。通过原生窗口或 CLI/MCP 修改会经过校验、原子写盘并通过 `NSCondition` 毫秒级热加载。
- **最小写权限面**：后台守护进程仅读写风扇模式键（`F%dMd` / `F%dmd`）与目标转速键（`F%dTg`），所有目标转速钳制在硬件 `F*Mn..F*Mx` 安全范围内。
- **文件与 IPC 防护**：`/usr/local/bin/macfanctl`、LaunchDaemons plist 与 `config.json` 锁定为 `root:wheel`；控制 socket `/var/run/macfanctl.sock` 为 `root:admin 0660`，单帧上限 `256 KiB` 并过滤非法 Unicode / Bidi 字符；`log_path` 仅允许 `/var/log` 或 `/Library/Logs` 下 `root` 所有的 `macfanctl*.log` 普通文件。

---

## 常见问题 / FAQ

### 支持哪些苹果电脑（Apple Silicon Mac）机型？
支持所有配备内置风扇的苹果电脑（Apple Silicon Mac），包括 M1 / M1 Pro / M1 Max / M1 Ultra、M2 / M2 Pro / M2 Max / M2 Ultra、M3 / M3 Pro / M3 Max、M4 / M4 Pro / M4 Max、M5 系列 MacBook Pro、Mac Studio、Mac mini 与 iMac，要求 macOS 13 Ventura 及以上系统。无风扇的 MacBook Air 无法控制风扇。

### MacFanCtl 与 Macs Fan Control、TG Pro 等苹果风扇软件有何区别？
MacFanCtl 100% 免费且 MIT 开源，专为 Apple Silicon 使用原生 Swift / SwiftUI / C 编写，无商业版功能锁。除了可视化曲线与 24 小时跨天定时，还内置阶梯防抖、独立 5 秒 Watchdog 看门狗、休眠自动交还、按需零开销监控，以及面向脚本与 AI Agent 的 JSON CLI 和 10 工具 MCP 服务。详细对比可访问 [MacFanCtl 官网](https://w-cyrus.github.io/macfanctl/zh/)。

### 退出菜单栏应用或系统休眠后风扇会卡在高速吗？
不会。后台守护进程独立运行，并在监听到系统休眠事件时主动将风扇归还 macOS 系统自动控制；同时独立 Watchdog 看门狗每 5 秒检测主进程心跳，异常退出或超时 30 秒也会自动恢复系统控扇。

### 只想做纯风扇控制，可以关闭 CPU / GPU / 内存等系统监控吗？
可以。在 **设置 → 监控模块** 或控制台状态页右上角的快捷按钮中，可分别开关菜单栏面板与控制台的遥测显示，或单独隐藏 CPU、GPU、内存、功耗、磁盘、网络等任意项目；全部关闭后采样定时器自动暂停。

### 支持夜间跨天定时（例如 22:00 到次日 08:00 静音）吗？
支持。在「定时」页直接拖动时间条或边缘手柄跨越午夜，或在规则列表输入如 `22:00` – `08:00` 即可自动识别为「跨天」规则并生效。

---

## 目录结构 / Project Structure

```
src/                 C AppleSMC IOKit 桥接 + Swift 守护进程、控温引擎、IPC 与 CLI
menubar/             AppKit 状态栏驻留与 SwiftUI 原生仪表盘 / 快捷 Popover / 设置窗口
shared/              共用策略模型与 Unix socket 客户端（DaemonClient）
mcp/                 本地 stdio MCP 服务端（基于 Swift MCP SDK）
tests/               5 套独立 Swift 测试可执行文件（Control / Config / Interface / MenuBar / Dashboard）
scripts/             DMG 构建脚本与程序化 App Icon 生成器
probe/               底层 AppleSMC 键值探测与硬件诊断 C 源码参考
config.example.json  完整的默认 5 策略配置文件示例
site/                GitHub Pages 中英双语宣传官网与 SEO 静态资源（sitemap / robots / OG）
docs/                界面截图与 Google 搜索收录优化 SOP（docs/SEO_SOP.md）
```

---

## 开源协议 / License

本项目基于 [MIT License](LICENSE) 开源。
