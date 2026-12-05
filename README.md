# MacFanCtl

<p align="center">
  <strong>Native Apple Silicon fan control daemon, SwiftUI dashboard, menu bar popover, CLI &amp; MCP server for macOS</strong><br/>
  <sub>原生 Apple Silicon 阶梯 / 线性温控守护进程、SwiftUI 控制台、菜单栏快捷面板、JSON CLI 与本地 MCP 服务</sub>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-0.7.0-blue.svg" alt="Version 0.7.0" />
  <img src="https://img.shields.io/badge/platform-Apple%20Silicon-black.svg" alt="Apple Silicon Only" />
  <img src="https://img.shields.io/badge/macOS-13%2B-007AFF.svg" alt="macOS 13+" />
  <img src="https://img.shields.io/badge/Swift-5%20%2F%206.1-F05138.svg" alt="Swift" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green.svg" alt="MIT License" /></a>
</p>

**Author / 作者：** [W-Cyrus](https://github.com/W-Cyrus)

**MacFanCtl** 直接通过 IOKit 读写 `AppleSMC`，在 Apple Silicon Mac 上实现高可靠性风扇闭环控制、实时温度/功耗/负载遥测与 AI Agent 协同控制，完全独立运行，不依赖或修改商业风扇工具。

> **硬件与系统要求：仅支持 Apple Silicon（M1 / M2 / M3 / M4 / M5 及后续），macOS 13 及以上。**  
> Intel Mac 的 SMC 键编码与风扇布局不同，本工具未做适配，请勿在 Intel Mac 上安装。

---

## 界面预览 / Screenshots

### 菜单栏快捷面板（浅色 / 深色）

| 浅色模式 Light | 深色模式 Dark |
| :---: | :---: |
| <img src="docs/screenshots/popover-light.png" width="336" alt="Menu Bar Popover Light" /> | <img src="docs/screenshots/popover-dark.png" width="336" alt="Menu Bar Popover Dark" /> |

### 原生控制窗口（浅色 / 深色）

| 实时监控 Overview (Light) | 实时监控 Overview (Dark) |
| :---: | :---: |
| <img src="docs/screenshots/overview-light.png" width="460" alt="Dashboard Overview Light" /> | <img src="docs/screenshots/overview-dark.png" width="460" alt="Dashboard Overview Dark" /> |

| 策略曲线编辑 Profiles | 24 小时昼夜定时 Schedule |
| :---: | :---: |
| <img src="docs/screenshots/profiles.png" width="460" alt="Profiles Editor" /> | <img src="docs/screenshots/schedule.png" width="460" alt="24-Hour Schedule" /> |

| 全传感器热力图 Sensors Heatmap | 外观、菜单栏与双语设置 Settings |
| :---: | :---: |
| <img src="docs/screenshots/sensors.png" width="460" alt="Sensor Heatmap" /> | <img src="docs/screenshots/settings.png" width="460" alt="Appearance Settings" /> |

---

## 核心特性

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
- **异常自愈与防冲突**：温度传感器连续 3 次读取失败、连续写 SMC 失败或收到 `SIGTERM/SIGINT` 时立即退回系统自动；检测到外部改写 `F*Tg` 漂移时日志告警并重新校准；启动前检查是否与 `Macs Fan Control` 同时运行。
- **紧急满转保护**：无论当前处于何种模式或定时规则，只要任意 CPU (`TPD*/TRD*`) 或 GPU (`Tg*`) 传感器达到 `emergency_temp_c`（默认 `95°C`），立即全速散热。

### 3. 原生 SwiftUI 控制台与菜单栏 Popover
- **Apple Watch 复杂度圆环遥测**：Popover 集成 `CPU`、`GPU`（通过 IOKit `IOAccelerator` 实时采集）、`功耗` 3 个动态复杂度圆环、内存占用进度条与固定槽位防抖动的 `R / W` 磁盘及网络速率读数。
- **三款动态涡轮图标 & 菜单栏定制**：
  - 主面板与 Popover 支持 **精工涡轮 / 霜白液态玻璃 / 哑光银翼四叶** 三种风扇视觉样式。
  - 菜单栏支持 **仅图标 / 图标 + 单值 / 紧凑双行 / 仅文字** 四种排布，六款模板图标（**精工六叶 / 四叶轻风 / 护环涡轮 / 三叶旋翼 / 动态温控环 / 极简温度计**），支持按实时转速动态旋转，并随浅色/深色菜单栏自动适应。
  - **告警自动升格**：仅图标模式下，触发紧急满转或后台离线会自动升格显示文字告警，确保关键告警不被隐藏。
- **极速接管与 24 小时昼夜时间轴**：Popover 一键切换「跟随定时 / 系统自动 / 指定策略」，并提供「极速散热 5m / 专注静音 1h / 手动定速」快捷入口；主窗口「定时」页支持可视化拖拽调节全天规则；「传感器」页展示全探头热力矩阵与热点追踪。
- **实时中英文切换**：在「设置 → 外观与菜单栏」支持 **跟随系统 / 简体中文 / English** 秒级无重启热切换，内置策略与状态文案全面双语适配。
- **外接多显示器锚定优化**：针对 macOS 多屏幕空间切换优化了菜单栏 Popover 的异步定位与自动重锚逻辑。

### 4. 结构化 JSON CLI 与 MCP Server（10 个工具）
通过 `/var/run/macfanctl.sock` 本地管理员 Unix socket 提供完整闭环控制，供脚本与 Claude Desktop / Cursor / Antigravity 等 AI Agent 直接调用。

---

## 构建 / Build

依赖 **Apple Silicon Mac**、**macOS 13+**、**Xcode Command Line Tools** 与 **Swift 6.1+**（编译 MCP 工具必需）：

```bash
make            # 编译 build/macfanctl 与 build/MacFanCtlMenuBar
make test       # 运行 5 套确定性单元测试（无需 root 或真实 SMC）
make preview    # 生成菜单栏全模式预览图 build/status-preview.png
make mcp        # 编译本地 stdio MCP 服务 build/macfanctl-mcp
make dmg        # 一键打包 dist/macfanctl-0.7.0.dmg（自动预检架构、minOS 与签名）
```

---

## 安装与使用 / Installation

### 方式一：DMG 安装包（推荐）
1. 通过 `make dmg` 打包或从 Release 获取 `macfanctl-0.7.0.dmg`。
2. 双击打开 DMG，将 **MacFanCtl.app** 拖入 `Applications`（应用程序）文件夹。
3. 从「应用程序」启动 `MacFanCtl`，首次运行会弹窗引导安装 `root` 后台守护进程与 Watchdog，点击「安装」并输入管理员密码即可生效。

> 安装包采用 ad-hoc 本地签名（未经过 Apple 公证）。若初次打开出现 Gatekeeper 拦截，可在访达右键点击应用选择「打开」，或在 **系统设置 → 隐私与安全性** 中点击「仍要打开」。

### 方式二：源码安装后台服务
```bash
make
sudo ./build/macfanctl install --config ./config.example.json
```

### 卸载与升级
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

## 配置文件说明

系统安装后配置文件位于 `/Library/Application Support/macfanctl/config.json`（`root:wheel 0644`），完整示例见 [`config.example.json`](config.example.json)。

- 推荐通过原生窗口或 CLI/MCP 修改策略、定时与参数（会经过严格校验、原子写盘并通过 `NSCondition` 毫秒级热加载，不重启控制循环）。
- 仅 `sensors`、`gpu_sensors`、`fan_indices` 等硬件发现字段在守护进程启动时固定；若修改了硬件发现字段，热加载会提示需要重启服务（`sudo launchctl kickstart -k system/com.local.macfanctl`）。
- 若需单独微调某个策略的算法或防抖参数，可在该策略下配置 `control` 对象（如 `{"strategy": "linear", "linear_smoothing_seconds": 8}`），省略项自动继承全局默认值。

---

## 安全模型

1. **最小写权限面**：后台守护进程仅读写风扇模式键（`F%dMd` / `F%dmd`）与目标转速键（`F%dTg`），不修改与风扇无关的 SMC 状态；所有目标值钳制在硬件读回的安全范围内。
2. **文件与 IPC 防护**：`/usr/local/bin/macfanctl`、LaunchDaemons plist 与 `config.json` 均锁定为 `root:wheel`；控制 socket `/var/run/macfanctl.sock` 为 `root:admin 0660`，仅限本地管理员组成员访问，单帧限制 `256 KiB` 并严格过滤非法 Unicode / Bidi 伪造字符。
3. **日志路径白名单**：`log_path` 仅允许 `/var/log`（或 `/private/var/log`）与 `/Library/Logs` 下以 `macfanctl` 开头、`.log` 结尾的普通文件，校验每一级父目录归属 `root` 且非符号/硬链接，防止提权追加任意文件。

---

## 目录结构

```
src/            C AppleSMC IOKit 桥接 + Swift 守护进程、控温引擎、IPC 与 CLI
menubar/        AppKit 状态栏驻留与 SwiftUI 原生仪表盘 / 快捷 Popover / 设置窗口
shared/         共用策略模型与 Unix socket 客户端（DaemonClient）
mcp/            本地 stdio MCP 服务端（基于 Swift MCP SDK）
tests/          5 套独立 Swift 测试可执行文件（Control / Config / Interface / MenuBar / Dashboard）
scripts/        DMG 构建脚本与程序化 App Icon 生成器
probe/          底层 AppleSMC 键值探测与硬件诊断 C 源码参考
config.example.json  完整的默认 5 策略配置文件示例
```

---

## 已知限制

- 仅面向 Apple Silicon 架构与 SMC 键命名规范，未做 Intel Mac 兼容或 Universal Binary。
- 不同型号 Apple Silicon Mac 的传感器键前缀可能不同（默认 `TPD` / `TRD` / `Tg`）；安装前会自动预检，若新机型不匹配可通过 `macfanctl probe` 探测后调整 `sensors`。
- 如菜单栏图标过多导致被 macOS 隐藏至左侧收起区，可按住 `Command` 键将 MacFanCtl 图标拖回可见区；推荐开启「控制中心 → 菜单栏」合理精简常驻项。

---

## 开源协议 / License

本项目基于 [MIT License](LICENSE) 开源。
