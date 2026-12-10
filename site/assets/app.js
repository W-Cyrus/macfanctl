/* MacFanCtl v3 — Native-Faithful Canvas2D Fan Renderer & Interactive Labs
 * Direct Canvas2D port of menubar/ThermalComponents.swift (drawTurbine, drawFrostGlassFan, drawAeroFourFan),
 * PopoverView.swift, CurveCanvasView.swift, ScheduleTimelineView.swift, and SensorHeatmapView.swift.
 */

const isZh = document.documentElement.lang.toLowerCase().startsWith("zh");
const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

const T = isZh
  ? {
      autoZone: "自动",
      emergencyLine: "满转 95°",
      systemAuto: "系统自动",
      emergencyStatus: "95°C 紧急满转保护",
      steppedStatus: "阶梯防抖接管",
      linearStatus: "线性平滑接管",
      maxStatus: "全速直驱散热",
      autoStatus: "交还 macOS 自动停转",
      autoNone: "不交还",
      belowTemp: (t) => `< ${t}°C`,
      pauseMotion: "暂停",
      playMotion: "转动",
      burstStart: "模拟突发高载",
      burstStop: "停止模拟",
      copied: "已复制",
      copy: "复制",
      nowPrefix: "现在",
      noise: [
        [1000, "停转静默"],
        [2400, "几乎静音"],
        [3200, "轻柔耳语"],
        [4200, "轻风拂过"],
        [5400, "明显风声"],
        [Infinity, "强劲全速"],
      ],
      scenarios: {
        idle: { temp: 48.0, cpu: 46.8, gpu: 48.0, rpm: 2316, label: "静息", glow: "56, 189, 248", summary: "48.0°C · 2,316 RPM · 系统自动静息" },
        xcode: { temp: 76.4, cpu: 76.4, gpu: 68.2, rpm: 4200, label: "温热负载", glow: "245, 158, 11", summary: "76.4°C · 4,200 RPM · 阶梯防抖稳态" },
        llm: { temp: 89.2, cpu: 82.6, gpu: 89.2, rpm: 6150, label: "高热释放", glow: "249, 115, 22", summary: "89.2°C · 6,150 RPM · 性能释放线性曲线" },
        emergency: { temp: 95.6, cpu: 95.6, gpu: 91.4, rpm: 6800, label: "过热告警", glow: "239, 68, 68", summary: "95.6°C · 6,800 RPM · 触发 95°C 紧急满转" },
      },
      profiles: {
        quiet: { name: "静音优先", sub: "平滑曲线", desc: "低于 64°C 交还系统停转，8 秒低通平滑搭配 450 RPM/s 缓降，几乎听不到切换。" },
        balanced: { name: "日常均衡", sub: "阶梯控制", desc: "高于 58°C 阶梯介入，结合 3.5°C 降档回差与 30 秒降档保持，彻底消除拉锯抖动。" },
        performance: { name: "性能释放", sub: "平滑曲线", desc: "52°C 提前介入的线性曲线，适合代码编译、视频导出与本地 AI 推理持续高载。" },
        sustained: { name: "持续高载", sub: "阶梯控制", desc: "55°C 起步并采用 4.0°C 滞回与 45 秒长保持，面向多小时渲染维持稳定声学底噪。" },
        max: { name: "全速散热", sub: "全速直驱", desc: "6,800+ RPM 持续满转压制高热，写入严格钳制在当前硬件 AppleSMC 安全区间内。" },
      },
      impellers: {
        turbine: "精工涡轮 · 阳极铝框与 9 叶金属叶片（实时光照渲染）",
        glass: "霜白液态玻璃 · 透光玻璃环与 7 叶珠白扇叶",
        aero: "哑光银翼四叶 · 哑光铝壳与 4 叶宽翼设计",
      },
      circadian: [
        { end: 480, rule: "00:00 至 08:00 · 命中「系统自动」夜间静默停转" },
        { end: 1320, rule: "08:00 至 22:00 · 命中「日常均衡」阶梯控温策略" },
        { end: 1441, rule: "22:00 至 次日 08:00 · 命中「跨夜静音优先」跨午夜规则" },
      ],
      dieInspect: (k, v, group) => `热点追踪：${k} (${group})  ·  ${v.toFixed(1)}°C  ·  距 95°C 保护 ${(95 - v).toFixed(1)}°C`,
      faults: {
        watchdog: {
          steps: [
            { daemon: "无响应 (SIGKILL)", watchdog: "心跳超时 30s", owner: "MacFanCtl (滞留)", rpm: "4,200 RPM", cls: ["is-alert", "is-warn", "is-warn", ""], log: "[00:00.0] fault injected: main daemon heartbeat lost" },
            { daemon: "离线 (等待重启)", watchdog: "触发保护接管", owner: "正在释放 F*Md", rpm: "归还系统", cls: ["is-alert", "is-warn", "is-warn", "is-warn"], log: "[00:01.2] com.local.macfanctl.watchdog: stale heartbeat (>30s)" },
            { daemon: "离线 (安全状态)", watchdog: "已还原 macOS 自动", owner: "macOS 系统接管", rpm: "系统自动", cls: ["is-warn", "is-safe", "is-safe", "is-safe"], log: "[00:01.6] AppleSMC: wrote F0Md=0, F1Md=0 -> system auto restored" },
          ],
        },
        sleep: {
          steps: [
            { daemon: "运行中 (收到合盖信号)", watchdog: "正常 (5s 巡检)", owner: "MacFanCtl", rpm: "3,600 RPM", cls: ["is-warn", "is-safe", "", ""], log: "[00:00.0] IORegisterForSystemPower: kIOMessageSystemWillSleep" },
            { daemon: "休眠前归还控权", watchdog: "暂停巡检", owner: "macOS 系统接管", rpm: "系统自动", cls: ["is-safe", "is-safe", "is-safe", "is-safe"], log: "[00:00.3] AppleSMC: handed fans back before sleep, allowing power down" },
            { daemon: "唤醒重置滤波器", watchdog: "正常 (5s 巡检)", owner: "MacFanCtl (平滑冷启动)", rpm: "2,300 RPM", cls: ["is-safe", "is-safe", "is-safe", ""], log: "[00:02.0] kIOMessageSystemHasPoweredOn: hysteresis & EMA state reset" },
          ],
        },
        emergency: {
          steps: [
            { daemon: "静音优先 (Quiet)", watchdog: "正常 (5s 巡检)", owner: "MacFanCtl", rpm: "2,400 RPM", cls: ["", "is-safe", "", ""], log: "[00:00.0] peak sensor TPD7 spiked: 74.2°C -> 95.4°C" },
            { daemon: "触发 95°C 紧急旁路", watchdog: "正常 (高热监控)", owner: "MacFanCtl (紧急)", rpm: "6,800 RPM", cls: ["is-alert", "is-safe", "is-alert", "is-alert"], log: "[00:00.1] EMERGENCY OVERRIDE: bypassing Quiet smoothing & slew limits" },
            { daemon: "全速压制成功", watchdog: "正常 (5s 巡检)", owner: "MacFanCtl (降温回落)", rpm: "6,800 RPM (钳制 F*Mx)", cls: ["is-safe", "is-safe", "is-safe", "is-warn"], log: "[00:01.4] F0Tg/F1Tg clamped to hardware F*Mx (6800 RPM), temp dropping" },
          ],
        },
        dropout: {
          steps: [
            { daemon: "运行中 (均衡)", watchdog: "正常 (5s 巡检)", owner: "MacFanCtl", rpm: "3,000 RPM", cls: ["is-safe", "is-safe", "", ""], log: "[00:00.0] AppleSMC read Tg04 = -127.0°C (GPU power-gated idle)" },
            { daemon: "异常低温探头拦截", watchdog: "正常 (5s 巡检)", owner: "MacFanCtl", rpm: "3,000 RPM (稳态保持)", cls: ["is-warn", "is-safe", "is-safe", "is-safe"], log: "[00:00.2] sensor guard: rejected sub-zero dropout Tg04, using valid Tp*/Tg* max" },
            { daemon: "零抖动持续运行", watchdog: "正常 (5s 巡检)", owner: "MacFanCtl", rpm: "3,000 RPM", cls: ["is-safe", "is-safe", "is-safe", "is-safe"], log: "[00:00.8] control loop steady: 0 false RPM drops" },
          ],
        },
      },
      cliPresets: {
        status: {
          cmd: "macfanctl control status --json",
          res: `{\n  "online": true,\n  "active_profile": "balanced",\n  "mode": "profile",\n  "temp_cpu": 58.4,\n  "temp_gpu": 54.1,\n  "fans": [{ "id": 0, "rpm": 2318 }, { "id": 1, "rpm": 2496 }],\n  "watchdog_ok": true\n}`,
        },
        override: {
          cmd: 'macfanctl control set-override --rpm 4600 --duration 300 --label "Xcode Build" --json',
          res: `{\n  "ok": true,\n  "override": { "kind": "rpm", "target_rpm": 4600, "remaining_seconds": 300, "label": "Xcode Build" },\n  "clamped_range": "1500..6800"\n}`,
        },
        profile: {
          cmd: "macfanctl control set-profile performance --json",
          res: `{\n  "ok": true,\n  "active_profile": "performance",\n  "strategy": "linear",\n  "auto_below_c": 52.0\n}`,
        },
        auto: {
          cmd: "macfanctl control restore-auto --json",
          res: `{\n  "ok": true,\n  "mode": "system_auto",\n  "smc_fan_mode": [0, 0]\n}`,
        },
      },
      mcpPresets: {
        status: {
          call: `// AI Agent 调用 MCP Tool: get_status\n{ "tool": "get_status", "arguments": {} }`,
          res: `{\n  "chip": "Apple Silicon",\n  "peak_temp_c": 64.2,\n  "thermal_band": "normal",\n  "active_profile": "balanced",\n  "fans_rpm": [2320, 2504]\n}`,
        },
        precool: {
          call: `// AI Agent 在跑本地大模型前主动预冷\n{ "tool": "set_temporary_override", "arguments": { "rpm": 5000, "duration_seconds": 600, "label": "Local LLM Inference" } }`,
          res: `{\n  "status": "applied",\n  "target_rpm": 5000,\n  "expires_in_seconds": 600,\n  "fallback": "follow_schedule"\n}`,
        },
        policy: {
          call: `// AI Agent 读取策略版本号与 24h 定时规则\n{ "tool": "get_policy", "arguments": {} }`,
          res: `{\n  "revision": 14,\n  "active_profile": "balanced",\n  "emergency_temp_c": 95,\n  "schedule_rules": 2\n}`,
        },
      },
    }
  : {
      autoZone: "Auto",
      emergencyLine: "Max 95°",
      systemAuto: "Auto",
      emergencyStatus: "95°C emergency full-speed override",
      steppedStatus: "Stepped anti-hunting control",
      linearStatus: "Linear smooth interpolation",
      maxStatus: "Continuous maximum cooling",
      autoStatus: "Handed back to macOS auto control",
      autoNone: "Off",
      belowTemp: (t) => `< ${t}°C`,
      pauseMotion: "Pause",
      playMotion: "Spin",
      burstStart: "Run thermal burst",
      burstStop: "Stop burst",
      copied: "Copied",
      copy: "Copy",
      nowPrefix: "Now",
      noise: [
        [1000, "Silent (Off)"],
        [2400, "Whisper Quiet"],
        [3200, "Very Quiet"],
        [4200, "Gentle Breeze"],
        [5400, "Audible"],
        [Infinity, "Full Blast"],
      ],
      scenarios: {
        idle: { temp: 48.0, cpu: 46.8, gpu: 48.0, rpm: 2316, label: "Idle", glow: "56, 189, 248", summary: "48.0°C · 2,316 RPM · System Auto hand-back" },
        xcode: { temp: 76.4, cpu: 76.4, gpu: 68.2, rpm: 4200, label: "Warm", glow: "245, 158, 11", summary: "76.4°C · 4,200 RPM · Stepped anti-hunting lock" },
        llm: { temp: 89.2, cpu: 82.6, gpu: 89.2, rpm: 6150, label: "Hot", glow: "249, 115, 22", summary: "89.2°C · 6,150 RPM · Performance linear ramp" },
        emergency: { temp: 95.6, cpu: 95.6, gpu: 91.4, rpm: 6800, label: "Critical", glow: "239, 68, 68", summary: "95.6°C · 6,800 RPM · 95°C emergency override" },
      },
      profiles: {
        quiet: { name: "Quiet", sub: "Linear curve", desc: "Returns fans to macOS auto below 64°C with 8s smoothing and a 450 RPM/s descent cap." },
        balanced: { name: "Balanced", sub: "Stepped curve", desc: "Engages above 58°C in discrete steps with 3.5°C hysteresis and a 30s downshift hold." },
        performance: { name: "Performance", sub: "Linear curve", desc: "Proactive cooling starting at 52°C for heavy Xcode builds, exports, and local AI inference." },
        sustained: { name: "Sustained", sub: "Stepped curve", desc: "Starts at 55°C with 4.0°C hysteresis and a 45s hold window for multi-hour acoustic stability." },
        max: { name: "Max Cooling", sub: "Full speed", desc: "Continuous 6,800+ RPM airflow strictly clamped within live hardware F*Mn to F*Mx limits." },
      },
      impellers: {
        turbine: "Precision Turbine · Anodized bezel & 9 CNC blades (live studio light)",
        glass: "Frosted Liquid Glass · Luminous halo & 7 pearl blades",
        aero: "Matte Aero · Bead-blasted alloy & 4 wide swept blades",
      },
      circadian: [
        { end: 480, rule: "00:00 to 08:00 · System Auto (Silent Overnight)" },
        { end: 1320, rule: "08:00 to 22:00 · Balanced (Stepped Everyday)" },
        { end: 1441, rule: "22:00 to 08:00 · Cross-Midnight Quiet Rule" },
      ],
      dieInspect: (k, v, group) => `Probe ${k} (${group})  ·  ${v.toFixed(1)}°C  ·  ${(95 - v).toFixed(1)}°C below 95°C wall`,
      faults: {
        watchdog: {
          steps: [
            { daemon: "Unresponsive (SIGKILL)", watchdog: "Stale heartbeat (30s)", owner: "MacFanCtl (Stalled)", rpm: "4,200 RPM", cls: ["is-alert", "is-warn", "is-warn", ""], log: "[00:00.0] fault injected: main daemon heartbeat lost" },
            { daemon: "Offline (awaiting restart)", watchdog: "Engaging fail-safe", owner: "Releasing F*Md", rpm: "Handing back", cls: ["is-alert", "is-warn", "is-warn", "is-warn"], log: "[00:01.2] com.local.macfanctl.watchdog: heartbeat stale (>30s)" },
            { daemon: "Offline (safe state)", watchdog: "macOS Auto restored", owner: "macOS System", rpm: "System Auto", cls: ["is-warn", "is-safe", "is-safe", "is-safe"], log: "[00:01.6] AppleSMC: wrote F0Md=0, F1Md=0 -> system auto restored" },
          ],
        },
        sleep: {
          steps: [
            { daemon: "Active (Sleep signal)", watchdog: "Healthy (5s poll)", owner: "MacFanCtl", rpm: "3,600 RPM", cls: ["is-warn", "is-safe", "", ""], log: "[00:00.0] IORegisterForSystemPower: kIOMessageSystemWillSleep" },
            { daemon: "Released before sleep", watchdog: "Suspended cleanly", owner: "macOS System", rpm: "System Auto", cls: ["is-safe", "is-safe", "is-safe", "is-safe"], log: "[00:00.3] AppleSMC: fans returned to macOS prior to sleep" },
            { daemon: "Filters reset on wake", watchdog: "Healthy (5s poll)", owner: "MacFanCtl (Fresh state)", rpm: "2,300 RPM", cls: ["is-safe", "is-safe", "is-safe", ""], log: "[00:02.0] kIOMessageSystemHasPoweredOn: hysteresis & EMA zeroed" },
          ],
        },
        emergency: {
          steps: [
            { daemon: "Quiet profile active", watchdog: "Healthy (5s poll)", owner: "MacFanCtl", rpm: "2,400 RPM", cls: ["", "is-safe", "", ""], log: "[00:00.0] peak sensor TPD7 spiked: 74.2°C -> 95.4°C" },
            { daemon: "95°C Emergency Bypass", watchdog: "Healthy (Thermal watch)", owner: "MacFanCtl (Emergency)", rpm: "6,800 RPM", cls: ["is-alert", "is-safe", "is-alert", "is-alert"], log: "[00:00.1] EMERGENCY OVERRIDE: bypassing Quiet smoothing & slew cap" },
            { daemon: "Thermal surge contained", watchdog: "Healthy (5s poll)", owner: "MacFanCtl (Clamped)", rpm: "6,800 RPM (F*Mx)", cls: ["is-safe", "is-safe", "is-safe", "is-warn"], log: "[00:01.4] F0Tg/F1Tg clamped to hardware F*Mx (6800 RPM), cooling rapidly" },
          ],
        },
        dropout: {
          steps: [
            { daemon: "Active (Balanced)", watchdog: "Healthy (5s poll)", owner: "MacFanCtl", rpm: "3,000 RPM", cls: ["is-safe", "is-safe", "", ""], log: "[00:00.0] AppleSMC read Tg04 = -127.0°C (GPU power-gated idle)" },
            { daemon: "Sub-zero probe filtered", watchdog: "Healthy (5s poll)", owner: "MacFanCtl", rpm: "3,000 RPM (Steady)", cls: ["is-warn", "is-safe", "is-safe", "is-safe"], log: "[00:00.2] sensor guard: dropped bogus Tg04, tracking valid Tp*/Tg* max" },
            { daemon: "Zero acoustic stutter", watchdog: "Healthy (5s poll)", owner: "MacFanCtl", rpm: "3,000 RPM", cls: ["is-safe", "is-safe", "is-safe", "is-safe"], log: "[00:00.8] control loop steady: 0 false RPM drops" },
          ],
        },
      },
      cliPresets: {
        status: {
          cmd: "macfanctl control status --json",
          res: `{\n  "online": true,\n  "active_profile": "balanced",\n  "mode": "profile",\n  "temp_cpu": 58.4,\n  "temp_gpu": 54.1,\n  "fans": [{ "id": 0, "rpm": 2318 }, { "id": 1, "rpm": 2496 }],\n  "watchdog_ok": true\n}`,
        },
        override: {
          cmd: 'macfanctl control set-override --rpm 4600 --duration 300 --label "Xcode Build" --json',
          res: `{\n  "ok": true,\n  "override": { "kind": "rpm", "target_rpm": 4600, "remaining_seconds": 300, "label": "Xcode Build" },\n  "clamped_range": "1500..6800"\n}`,
        },
        profile: {
          cmd: "macfanctl control set-profile performance --json",
          res: `{\n  "ok": true,\n  "active_profile": "performance",\n  "strategy": "linear",\n  "auto_below_c": 52.0\n}`,
        },
        auto: {
          cmd: "macfanctl control restore-auto --json",
          res: `{\n  "ok": true,\n  "mode": "system_auto",\n  "smc_fan_mode": [0, 0]\n}`,
        },
      },
      mcpPresets: {
        status: {
          call: `// AI Agent invokes MCP Tool: get_status\n{ "tool": "get_status", "arguments": {} }`,
          res: `{\n  "chip": "Apple Silicon",\n  "peak_temp_c": 64.2,\n  "thermal_band": "normal",\n  "active_profile": "balanced",\n  "fans_rpm": [2320, 2504]\n}`,
        },
        precool: {
          call: `// AI Agent pre-cools Mac before local LLM inference\n{ "tool": "set_temporary_override", "arguments": { "rpm": 5000, "duration_seconds": 600, "label": "Local LLM Inference" } }`,
          res: `{\n  "status": "applied",\n  "target_rpm": 5000,\n  "expires_in_seconds": 600,\n  "fallback": "follow_schedule"\n}`,
        },
        policy: {
          call: `// AI Agent reads optimistic revision and 24h schedule\n{ "tool": "get_policy", "arguments": {} }`,
          res: `{\n  "revision": 14,\n  "active_profile": "balanced",\n  "emergency_temp_c": 95,\n  "schedule_rules": 2\n}`,
        },
      },
    };

const FACTORY_PROFILES = {
  quiet: { strategy: "linear", autoBelow: 64, stepHysteresis: 4.0, downshiftHold: 40, slewDown: 450, points: [[64, 2200], [75, 2700], [84, 3700], [91, 5200], [95, 6800]] },
  balanced: { strategy: "step", autoBelow: 58, stepHysteresis: 3.5, downshiftHold: 30, slewDown: 650, points: [[58, 2300], [68, 3000], [78, 4200], [86, 5600], [92, 6800]] },
  performance: { strategy: "linear", autoBelow: 52, stepHysteresis: 3.0, downshiftHold: 25, slewDown: 800, points: [[52, 2500], [62, 3600], [72, 4900], [82, 6100], [89, 6800]] },
  sustained: { strategy: "step", autoBelow: 55, stepHysteresis: 4.0, downshiftHold: 45, slewDown: 600, points: [[55, 2800], [65, 3900], [75, 5100], [84, 6200], [90, 6800]] },
  max: { strategy: "max", autoBelow: 0, stepHysteresis: 2.0, downshiftHold: 15, slewDown: 1000, points: [[55, 6800], [75, 6800], [92, 6800]] },
};

/* ==========================================================================
   Direct Retina Canvas2D Port of SkeuomorphicTurbineView (ThermalComponents.swift)
   ========================================================================== */

const fanRegistry = [];

function thermalPalette(temp) {
  if (temp >= 94) return { p: "#dc2626", s: "#f43f5e", h: "#fda4af" };
  if (temp >= 85) return { p: "#ef4444", s: "#f97316", h: "#fca5a5" };
  if (temp >= 72) return { p: "#f59e0b", s: "#fb923c", h: "#fde68a" };
  if (temp >= 55) return { p: "#0ea5e9", s: "#14b8a6", h: "#99f6e4" };
  return { p: "#3b82f6", s: "#60a5fa", h: "#bae6fd" };
}

function drawFanFrame(entry) {
  const { canvas, style, rpm, temp, isDark, angle } = entry;
  const dpr = Math.min(2, window.devicePixelRatio || 1);
  const cssSize = canvas.clientWidth || 80;
  if (canvas.width !== Math.round(cssSize * dpr)) {
    canvas.width = Math.round(cssSize * dpr);
    canvas.height = Math.round(cssSize * dpr);
  }
  const ctx = canvas.getContext("2d");
  if (!ctx) return;

  ctx.save();
  ctx.scale(dpr, dpr);
  ctx.clearRect(0, 0, cssSize, cssSize);

  const dim = cssSize;
  const cx = dim / 2;
  const cy = dim / 2;
  const outerR = dim * 0.48;
  const housingR = outerR * 0.80;
  const pal = thermalPalette(temp);

  // 1. 270-degree outer RPM progress arc (start 135 deg, sweep 270 deg)
  const ringR = outerR * 0.94;
  const lineW = Math.max(2.2, dim * 0.036);
  const startRad = (135 * Math.PI) / 180;
  const totalSweep = (270 * Math.PI) / 180;

  ctx.beginPath();
  ctx.arc(cx, cy, ringR, startRad, startRad + totalSweep, false);
  ctx.strokeStyle = isDark ? "rgba(255,255,255,0.11)" : "rgba(0,0,0,0.085)";
  ctx.lineWidth = lineW;
  ctx.lineCap = "round";
  ctx.stroke();

  const frac = Math.min(1, Math.max(0, rpm / 6800));
  if (frac > 0.01) {
    const grad = ctx.createLinearGradient(cx - ringR, cy + ringR, cx + ringR, cy - ringR);
    grad.addColorStop(0, pal.p);
    grad.addColorStop(1, pal.s);
    ctx.beginPath();
    ctx.arc(cx, cy, ringR, startRad, startRad + totalSweep * frac, false);
    ctx.strokeStyle = grad;
    ctx.lineWidth = lineW;
    ctx.lineCap = "round";
    ctx.stroke();

    // Target dot marker on arc
    const dotAng = startRad + totalSweep * frac;
    ctx.beginPath();
    ctx.arc(cx + Math.cos(dotAng) * ringR, cy + Math.sin(dotAng) * ringR, Math.max(1.8, dim * 0.024), 0, Math.PI * 2);
    ctx.fillStyle = isDark ? "#ffffff" : "#0f172a";
    ctx.fill();
  }

  // 2. Machined outer bezel
  ctx.save();
  ctx.shadowColor = isDark ? "rgba(0,0,0,0.52)" : "rgba(15,23,42,0.16)";
  ctx.shadowBlur = dim * 0.06;
  ctx.shadowOffsetY = dim * 0.02;
  const bezelGrad = ctx.createLinearGradient(cx - housingR, cy - housingR, cx + housingR, cy + housingR);
  if (style === "glass") {
    if (isDark) {
      bezelGrad.addColorStop(0, "rgba(255,255,255,0.28)");
      bezelGrad.addColorStop(0.5, "rgba(100,116,139,0.38)");
      bezelGrad.addColorStop(1, "rgba(30,41,59,0.84)");
    } else {
      bezelGrad.addColorStop(0, "#ffffff");
      bezelGrad.addColorStop(0.5, "#eaf1fa");
      bezelGrad.addColorStop(1, "#cfdceb");
    }
  } else if (style === "aero") {
    bezelGrad.addColorStop(0, isDark ? "#414856" : "#f9fbfd");
    bezelGrad.addColorStop(0.5, isDark ? "#2d333f" : "#eaeef5");
    bezelGrad.addColorStop(1, isDark ? "#1e222c" : "#d3dce7");
  } else {
    bezelGrad.addColorStop(0, isDark ? "#515a6b" : "#ffffff");
    bezelGrad.addColorStop(0.5, isDark ? "#2c323f" : "#dde4ee");
    bezelGrad.addColorStop(1, isDark ? "#181c24" : "#aeb9c9");
  }
  ctx.beginPath();
  ctx.arc(cx, cy, housingR, 0, Math.PI * 2);
  ctx.fillStyle = bezelGrad;
  ctx.fill();
  ctx.restore();

  // Specular rim stroke
  ctx.beginPath();
  ctx.arc(cx, cy, housingR - 0.6, 0, Math.PI * 2);
  ctx.strokeStyle = isDark ? "rgba(255,255,255,0.22)" : "rgba(15,23,42,0.12)";
  ctx.lineWidth = 1;
  ctx.stroke();

  // 3. Recessed airflow cavity & blades
  const wellR = housingR * (style === "glass" ? 0.86 : 0.875);
  ctx.save();
  ctx.beginPath();
  ctx.arc(cx, cy, wellR, 0, Math.PI * 2);
  ctx.clip();

  const wellGrad = ctx.createRadialGradient(cx - wellR * 0.18, cy - wellR * 0.18, wellR * 0.06, cx, cy, wellR);
  if (style === "glass" && !isDark) {
    wellGrad.addColorStop(0, "#cad6e6");
    wellGrad.addColorStop(0.75, "#aebdce");
    wellGrad.addColorStop(1, "#94a6bc");
  } else if (style === "aero") {
    wellGrad.addColorStop(0, isDark ? "#191e28" : "#3b4454");
    wellGrad.addColorStop(1, isDark ? "#11151d" : "#28303e");
  } else {
    wellGrad.addColorStop(0, isDark ? "#1f2633" : "#2d3648");
    wellGrad.addColorStop(0.72, isDark ? "#131822" : "#1e2534");
    wellGrad.addColorStop(1, isDark ? "#0a0d13" : "#141925");
  }
  ctx.fillStyle = wellGrad;
  ctx.fillRect(cx - wellR, cy - wellR, wellR * 2, wellR * 2);

  // High-RPM velocity airflow streaks (exact from ThermalComponents.swift)
  if (rpm > 2400 && style === "turbine") {
    const intensity = Math.min(1, (rpm - 2400) / 4400);
    for (let rIdx = 0; rIdx < 4; rIdx++) {
      const arcR = wellR * (0.58 + rIdx * 0.095);
      const a0 = angle * 1.4 + rIdx * 1.57;
      ctx.beginPath();
      ctx.arc(cx, cy, arcR, a0, a0 + 1.35, false);
      ctx.strokeStyle = pal.s;
      ctx.globalAlpha = intensity * (0.18 - rIdx * 0.03);
      ctx.lineWidth = Math.max(1, wellR * 0.035);
      ctx.stroke();
    }
    ctx.globalAlpha = 1;
  }

  // Swept aerodynamic blades with fixed top-left studio key light (-2.35 rad)
  const lightDir = -2.35;
  const bladeCount = style === "glass" ? 7 : style === "aero" ? 4 : 9;
  const hubR = wellR * (style === "aero" ? 0.27 : 0.31);
  const tipR = wellR * 0.94;

  for (let i = 0; i < bladeCount; i++) {
    const theta = angle + i * ((Math.PI * 2) / bladeCount);
    const lit = 0.5 + 0.5 * Math.cos(theta - lightDir);

    ctx.save();
    ctx.translate(cx, cy);
    ctx.rotate(theta);
    ctx.beginPath();

    if (style === "glass") {
      ctx.moveTo(hubR * 0.78, -hubR * 0.25);
      ctx.bezierCurveTo(wellR * 0.44, -wellR * 0.48, wellR * 0.80, -wellR * 0.36, tipR, -wellR * 0.04);
      ctx.bezierCurveTo(tipR * 1.01, wellR * 0.08, tipR * 0.97, wellR * 0.21, tipR * 0.89, wellR * 0.26);
      ctx.bezierCurveTo(wellR * 0.66, wellR * 0.30, wellR * 0.44, wellR * 0.22, hubR * 0.80, hubR * 0.28);
      ctx.closePath();
      const bg = ctx.createLinearGradient(hubR, -wellR * 0.22, tipR, wellR * 0.24);
      bg.addColorStop(0, `rgba(255,255,255,${(isDark ? 0.6 + lit * 0.32 : 0.9 + lit * 0.1).toFixed(2)})`);
      bg.addColorStop(1, isDark ? `rgba(159,177,200,${(0.42 + lit * 0.24).toFixed(2)})` : `rgba(221,231,244,${(0.78 + lit * 0.16).toFixed(2)})`);
      ctx.fillStyle = bg;
      ctx.fill();
      ctx.strokeStyle = `rgba(255,255,255,${(0.38 + lit * 0.45).toFixed(2)})`;
      ctx.lineWidth = 0.8;
      ctx.stroke();
    } else if (style === "aero") {
      ctx.moveTo(hubR * 0.72, -hubR * 0.34);
      ctx.bezierCurveTo(wellR * 0.42, -wellR * 0.58, wellR * 0.78, -wellR * 0.50, tipR, -wellR * 0.18);
      ctx.bezierCurveTo(tipR * 1.03, wellR * 0.06, tipR * 0.94, wellR * 0.34, tipR * 0.80, wellR * 0.44);
      ctx.bezierCurveTo(wellR * 0.56, wellR * 0.44, wellR * 0.38, wellR * 0.32, hubR * 0.78, hubR * 0.36);
      ctx.closePath();
      const hi = Math.round(215 + lit * 38);
      const lo = Math.round(135 + lit * 55);
      const bg = ctx.createLinearGradient(hubR, -wellR * 0.25, tipR, wellR * 0.28);
      bg.addColorStop(0, `rgb(${hi},${Math.min(255, hi + 4)},${Math.min(255, hi + 9)})`);
      bg.addColorStop(1, `rgb(${lo},${Math.min(255, lo + 6)},${Math.min(255, lo + 14)})`);
      ctx.fillStyle = bg;
      ctx.fill();
      ctx.strokeStyle = `rgba(255,255,255,${(0.28 + lit * 0.45).toFixed(2)})`;
      ctx.lineWidth = 0.8;
      ctx.stroke();
    } else {
      // Exact 9-blade precision turbine geometry from ThermalComponents.swift
      ctx.moveTo(hubR * 0.78, -hubR * 0.22);
      ctx.bezierCurveTo(wellR * 0.50, -wellR * 0.39, wellR * 0.84, -wellR * 0.24, tipR, wellR * 0.08);
      ctx.bezierCurveTo(wellR * 0.89, wellR * 0.28, wellR * 0.58, wellR * 0.18, hubR * 0.78, hubR * 0.24);
      ctx.closePath();
      const hi = Math.round(218 + lit * 37);
      const mid = Math.round(158 + lit * 56);
      const lo = Math.round(88 + lit * 58);
      const bg = ctx.createLinearGradient(hubR, -wellR * 0.20, tipR, wellR * 0.20);
      bg.addColorStop(0, `rgb(${hi},${Math.min(255, hi + 3)},${Math.min(255, hi + 7)})`);
      bg.addColorStop(0.55, `rgb(${mid},${Math.min(255, mid + 5)},${Math.min(255, mid + 11)})`);
      bg.addColorStop(1, `rgb(${lo},${Math.min(255, lo + 8)},${Math.min(255, lo + 16)})`);
      ctx.fillStyle = bg;
      ctx.fill();
      ctx.strokeStyle = `rgba(255,255,255,${(0.24 + lit * 0.52).toFixed(2)})`;
      ctx.lineWidth = 0.75;
      ctx.stroke();
    }
    ctx.restore();
  }
  ctx.restore();

  // 4. CNC Spun-Metal Bearing Hub Cap
  ctx.save();
  ctx.shadowColor = "rgba(0,0,0,0.4)";
  ctx.shadowBlur = wellR * 0.1;
  ctx.shadowOffsetY = wellR * 0.025;
  const hubGrad = ctx.createRadialGradient(cx - hubR * 0.35, cy - hubR * 0.35, 0, cx, cy, hubR);
  if (style === "glass") {
    hubGrad.addColorStop(0, "#ffffff");
    hubGrad.addColorStop(0.55, "#eaf1fa");
    hubGrad.addColorStop(1, "#bccbdd");
  } else {
    hubGrad.addColorStop(0, "#ffffff");
    hubGrad.addColorStop(0.42, "#dce3ec");
    hubGrad.addColorStop(0.85, "#8e9bae");
    hubGrad.addColorStop(1, "#5b677a");
  }
  ctx.beginPath();
  ctx.arc(cx, cy, hubR, 0, Math.PI * 2);
  ctx.fillStyle = hubGrad;
  ctx.fill();
  ctx.restore();

  // CNC micro-ring groove & dimple
  ctx.beginPath();
  ctx.arc(cx, cy, hubR * 0.66, 0, Math.PI * 2);
  ctx.strokeStyle = "rgba(255,255,255,0.65)";
  ctx.lineWidth = 0.75;
  ctx.stroke();

  if (style !== "glass") {
    ctx.beginPath();
    ctx.arc(cx, cy, hubR * 0.24, 0, Math.PI * 2);
    ctx.fillStyle = "rgba(15,23,42,0.16)";
    ctx.fill();
  }

  ctx.restore();
}

function registerFan(canvas, opts) {
  if (!canvas) return null;
  const entry = {
    canvas,
    style: opts.style || "turbine",
    rpm: opts.rpm ?? 2500,
    temp: opts.temp ?? 52,
    isDark: Boolean(opts.isDark),
    paused: Boolean(opts.paused),
    angle: opts.angle ?? 0.35,
  };
  fanRegistry.push(entry);
  drawFanFrame(entry);
  return entry;
}

function startFanLoop() {
  let last = performance.now();
  function frame(now) {
    const dt = Math.min(0.05, Math.max(0, (now - last) / 1000));
    last = now;
    for (const entry of fanRegistry) {
      if (!reducedMotion && !entry.paused && entry.rpm > 0) {
        const omega = (entry.rpm / 6800) * 14.5;
        entry.angle = (entry.angle + dt * omega) % (Math.PI * 2);
      }
      if (entry.canvas.offsetParent !== null) {
        drawFanFrame(entry);
      }
    }
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
}

function noiseFor(rpm) {
  for (const [limit, label] of T.noise) {
    if (rpm < limit) return label;
  }
  return T.noise[T.noise.length - 1][1];
}

function thermalColor(temp) {
  if (temp >= 95) return "#dc2626";
  if (temp >= 85) return "#ef4444";
  if (temp >= 72) return "#f59e0b";
  if (temp >= 55) return "#0ea5e9";
  return "#3b82f6";
}

/* ==========================================================================
   1. Responsive Popover Navbar + Scroll Glass Fallback
   ========================================================================== */

function initNavbar() {
  const header = document.querySelector(".site-header");
  const inner = header?.querySelector(".header-inner");
  const menu = document.getElementById("site-menu");
  if (!header || !inner || !menu) return;

  let lastCollapsedWidth = 0;

  function syncLayout() {
    const isWide = header.classList.contains("is-wide");
    if (!isWide && header.clientWidth <= lastCollapsedWidth && lastCollapsedWidth > 0) return;

    const wasOpen = !isWide && menu.matches(":popover-open");
    header.classList.add("is-measuring", "is-wide");
    menu.removeAttribute("popover");

    const fits = inner.scrollWidth <= inner.clientWidth + 1;
    if (fits) {
      lastCollapsedWidth = 0;
    } else {
      header.classList.remove("is-wide");
      menu.setAttribute("popover", "auto");
      lastCollapsedWidth = header.clientWidth;
      if (wasOpen && typeof menu.showPopover === "function") {
        try { menu.showPopover(); } catch (_) {}
      }
    }
    requestAnimationFrame(() => header.classList.remove("is-measuring"));
  }

  menu.addEventListener("click", (e) => {
    const link = e.target.closest("a[href^='#']");
    if (link && !header.classList.contains("is-wide") && typeof menu.hidePopover === "function") {
      try { menu.hidePopover(); } catch (_) {}
    }
  });

  if (typeof ResizeObserver === "function") {
    const ro = new ResizeObserver(() => syncLayout());
    ro.observe(header);
    ro.observe(menu);
  } else {
    window.addEventListener("resize", syncLayout);
  }
  syncLayout();

  if (!CSS.supports("(animation-timeline: scroll()) and (animation-range: 0% 100%)")) {
    const onScroll = () => header.classList.toggle("is-scrolled", window.scrollY > 18);
    window.addEventListener("scroll", onScroll, { passive: true });
    onScroll();
  }
}

/* ==========================================================================
   2. Hero Unified Console Crossfade + Floating Authentic Popover
   ========================================================================== */

function initHeroStage() {
  const root = document.documentElement;
  const bezel = document.getElementById("hero-bezel");
  const shotDark = document.getElementById("hero-shot-dark");
  const shotLight = document.getElementById("hero-shot-light");
  const themeGroup = document.querySelector("[data-hero-theme]");
  const scenarioGroup = document.querySelector("[data-hero-scenarios]");
  const trigger = document.getElementById("hero-mb-trigger");
  const floatPop = document.getElementById("hero-popover-float");
  const floatCard = document.getElementById("hero-np-card");
  const closeBtn = document.getElementById("hero-pop-close");
  const mbTemp = document.getElementById("hero-mb-temp");
  const mbRotor = document.getElementById("hero-mb-rotor");
  const teleLine = document.getElementById("hero-telemetry-line");

  const popTemp = document.getElementById("hero-pop-temp");
  const popSub = document.getElementById("hero-pop-sub");
  const popState = document.getElementById("hero-pop-state");
  const popRpm1 = document.getElementById("hero-pop-rpm1");
  const popRpm2 = document.getElementById("hero-pop-rpm2");

  const fan1 = registerFan(document.getElementById("hero-fan-1"), { style: "turbine", rpm: 2316, temp: 48, isDark: true });
  const fan2 = registerFan(document.getElementById("hero-fan-2"), { style: "turbine", rpm: 2502, temp: 48, isDark: true, angle: 1.4 });

  let isLight = false;

  function setAppearance(mode) {
    isLight = mode === "light";
    bezel?.classList.toggle("is-light-mode", isLight);
    shotLight?.classList.toggle("is-hidden", !isLight);
    shotDark?.classList.toggle("is-hidden", isLight);
    floatCard?.classList.toggle("is-dark", !isLight);
    if (fan1) fan1.isDark = !isLight;
    if (fan2) fan2.isDark = !isLight;
    themeGroup?.querySelectorAll("button").forEach((b) => {
      const active = b.dataset.theme === mode;
      b.setAttribute("aria-checked", String(active));
      b.tabIndex = active ? 0 : -1;
    });
  }

  function applyScenario(key) {
    const sc = T.scenarios[key];
    if (!sc) return;
    root.style.setProperty("--hero-glow-rgb", sc.glow);
    floatCard?.style.setProperty("--pop-glow-rgb", sc.glow);
    if (mbTemp) mbTemp.textContent = `${sc.temp.toFixed(0)}°`;
    if (popTemp) popTemp.textContent = `${sc.temp.toFixed(1)}°`;
    if (popSub) popSub.textContent = `CPU ${sc.cpu.toFixed(1)}° · GPU ${sc.gpu.toFixed(1)}°`;
    if (popState) popState.textContent = sc.label;
    if (popRpm1) popRpm1.textContent = String(sc.rpm);
    if (popRpm2) popRpm2.textContent = String(Math.min(6800, sc.rpm + 140));
    if (teleLine) teleLine.textContent = sc.summary;

    if (fan1) { fan1.rpm = sc.rpm; fan1.temp = sc.temp; }
    if (fan2) { fan2.rpm = Math.min(6800, sc.rpm + 140); fan2.temp = sc.temp; }

    if (mbRotor) {
      const dur = Math.max(0.28, 2.1 - (sc.rpm / 6800) * 1.75);
      mbRotor.style.setProperty("--spin-dur", `${dur.toFixed(2)}s`);
      mbRotor.classList.add("is-spinning");
    }

    scenarioGroup?.querySelectorAll("button").forEach((b) => {
      const active = b.dataset.scenario === key;
      b.setAttribute("aria-checked", String(active));
      b.tabIndex = active ? 0 : -1;
    });
  }

  themeGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-theme]");
    if (btn) setAppearance(btn.dataset.theme);
  });

  scenarioGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-scenario]");
    if (btn) applyScenario(btn.dataset.scenario);
  });

  function setPop(open) {
    if (!floatPop || !trigger) return;
    floatPop.hidden = !open;
    trigger.setAttribute("aria-expanded", String(open));
  }

  trigger?.addEventListener("click", () => setPop(floatPop.hidden));
  closeBtn?.addEventListener("click", () => setPop(false));

  floatCard?.addEventListener("click", (e) => {
    const btn = e.target.closest("[data-hero-quick]");
    if (!btn) return;
    const act = btn.dataset.heroQuick;
    const rpm = act === "turbo" ? 6800 : act === "quiet" ? 2200 : 2316;
    if (fan1) fan1.rpm = rpm;
    if (fan2) fan2.rpm = Math.min(6800, rpm + 80);
    if (popRpm1) popRpm1.textContent = String(rpm);
    if (popRpm2) popRpm2.textContent = String(Math.min(6800, rpm + 80));
    floatCard.querySelectorAll("[data-hero-quick]").forEach((b) => b.setAttribute("aria-pressed", String(b === btn)));
  });

  setAppearance("dark");
  applyScenario("idle");
}

/* ==========================================================================
   3. Dedicated Native Popover Interactive Showcase (Band 2)
   ========================================================================== */

function initPopoverShowcase() {
  const card = document.getElementById("demo-popover");
  if (!card) return;

  const themeGroup = document.querySelector("[data-pop-demo-theme]");
  const pureToggle = document.getElementById("pop-pure-toggle");
  const teleCard = document.getElementById("pop-demo-telemetry");
  const modeBar = document.getElementById("pop-demo-modes");
  const quickBar = document.getElementById("pop-demo-quick");
  const manualDrawer = document.getElementById("pop-manual-drawer");
  const manualSlider = document.getElementById("pop-manual-rpm");
  const manualOut = document.getElementById("pop-manual-rpm-val");

  const tempEl = document.getElementById("demo-pop-temp");
  const stateEl = document.getElementById("demo-pop-state");
  const rpm1El = document.getElementById("demo-pop-rpm1");
  const rpm2El = document.getElementById("demo-pop-rpm2");

  const f1 = registerFan(document.getElementById("demo-pop-fan1"), { style: "turbine", rpm: 2516, temp: 47.5, isDark: false });
  const f2 = registerFan(document.getElementById("demo-pop-fan2"), { style: "turbine", rpm: 2551, temp: 47.5, isDark: false, angle: 1.9 });

  function updateFans(rpm, temp, stateText, glowRgb) {
    if (f1) { f1.rpm = rpm; f1.temp = temp; }
    if (f2) { f2.rpm = Math.min(6800, rpm + 35); f2.temp = temp; }
    if (rpm1El) rpm1El.textContent = String(rpm);
    if (rpm2El) rpm2El.textContent = String(Math.min(6800, rpm + 35));
    if (tempEl) tempEl.textContent = `${temp.toFixed(1)}°`;
    if (stateEl) stateEl.textContent = stateText;
    if (glowRgb) card.style.setProperty("--pop-glow-rgb", glowRgb);
  }

  themeGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-theme]");
    if (!btn) return;
    const isDark = btn.dataset.theme === "dark";
    card.classList.toggle("is-dark", isDark);
    if (f1) f1.isDark = isDark;
    if (f2) f2.isDark = isDark;
    themeGroup.querySelectorAll("button").forEach((b) => b.setAttribute("aria-checked", String(b === btn)));
  });

  pureToggle?.addEventListener("click", () => {
    const pure = pureToggle.getAttribute("aria-pressed") !== "true";
    pureToggle.setAttribute("aria-pressed", String(pure));
    if (teleCard) teleCard.hidden = pure;
  });

  modeBar?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-mode]");
    if (!btn) return;
    modeBar.querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b === btn)));
    const m = btn.dataset.mode;
    if (m === "schedule") updateFans(2516, 47.5, isZh ? "跟随定时 · 静息" : "Schedule · Idle", "14, 165, 233");
    else if (m === "auto") updateFans(2100, 45.2, isZh ? "系统自动" : "System Auto", "59, 130, 246");
    else updateFans(4400, 74.8, isZh ? "性能释放" : "Performance", "245, 158, 11");
  });

  quickBar?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-quick]");
    if (!btn) return;
    const q = btn.dataset.quick;
    quickBar.querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b === btn)));
    if (q === "manual") {
      if (manualDrawer) manualDrawer.hidden = !manualDrawer.hidden;
      const r = Number(manualSlider?.value || 3800);
      updateFans(r, 64.0, isZh ? "手动定速" : "Manual RPM", "99, 102, 241");
    } else {
      if (manualDrawer) manualDrawer.hidden = true;
      if (q === "turbo") updateFans(6800, 82.0, isZh ? "极速散热 04:59" : "Turbo 04:59", "239, 68, 68");
      else if (q === "quiet") updateFans(2200, 56.0, isZh ? "专注静音 59:59" : "Quiet 59:59", "20, 184, 166");
    }
  });

  manualSlider?.addEventListener("input", () => {
    const r = Number(manualSlider.value);
    if (manualOut) manualOut.textContent = `${r.toLocaleString("en-US")} RPM`;
    updateFans(r, 64.0, isZh ? "手动定速" : "Manual RPM", "99, 102, 241");
  });
}

/* ==========================================================================
   4. True-to-App Curve Studio (Sidebar + Draggable Nodes + Synced Point Chips)
   ========================================================================== */

function evalRpm(profile, temp) {
  if (temp >= 95) return { rpm: 6800, zone: "emergency" };
  if (profile.strategy === "max") return { rpm: 6800, zone: "max" };
  if (temp < profile.autoBelow) return { rpm: 0, zone: "auto" };

  const pts = profile.points;
  if (profile.strategy === "step") {
    let target = pts[0][1];
    for (const [t, r] of pts) {
      if (temp >= t) target = r;
    }
    return { rpm: target, zone: "step" };
  }
  if (temp <= pts[0][0]) return { rpm: pts[0][1], zone: "linear" };
  for (let i = 0; i < pts.length - 1; i++) {
    const [t0, r0] = pts[i];
    const [t1, r1] = pts[i + 1];
    if (temp <= t1) {
      const f = (temp - t0) / Math.max(0.5, t1 - t0);
      return { rpm: Math.round((r0 + (r1 - r0) * f) / 50) * 50, zone: "linear" };
    }
  }
  return { rpm: pts[pts.length - 1][1], zone: "linear" };
}

function initCurveStudio() {
  const sidebar = document.querySelector("[data-profile-sidebar]");
  const algoGroup = document.querySelector("[data-algo-toggle]");
  const slider = document.getElementById("temp-slider");
  const svg = document.getElementById("curve-svg");
  const chipsRow = document.getElementById("points-chip-row");
  const burstBtn = document.getElementById("burst-btn");
  const resetBtn = document.getElementById("curve-reset-btn");
  const motionBtn = document.getElementById("motion-toggle");
  if (!sidebar || !slider || !svg) return;

  const fan = registerFan(document.getElementById("curve-turbine-canvas"), { style: "turbine", rpm: 3000, temp: 74, isDark: false });
  const profiles = JSON.parse(JSON.stringify(FACTORY_PROFILES));
  let activeKey = "balanced";
  let draggingIdx = -1;
  let burstRaf = 0;
  let burstActive = false;
  let naiveRpm = null;

  const W = 600;
  const H = 296;
  const PAD = { top: 36, right: 24, bottom: 34, left: 54 };
  const plotW = W - PAD.left - PAD.right;
  const plotH = H - PAD.top - PAD.bottom;
  const T_MIN = 35;
  const T_MAX = 100;
  const R_MIN = 1500;
  const R_MAX = 7200;

  const xOf = (t) => PAD.left + ((Math.max(T_MIN, Math.min(T_MAX, t)) - T_MIN) / (T_MAX - T_MIN)) * plotW;
  const yOf = (r) => PAD.top + plotH - ((Math.max(R_MIN, Math.min(R_MAX, r)) - R_MIN) / (R_MAX - R_MIN)) * plotH;
  const tempFromX = (x) => T_MIN + ((x - PAD.left) / plotW) * (T_MAX - T_MIN);
  const rpmFromY = (y) => R_MIN + ((PAD.top + plotH - y) / plotH) * (R_MAX - R_MIN);

  const elTitle = document.getElementById("curve-profile-title");
  const elRpm = document.getElementById("sim-rpm");
  const elTemp = document.getElementById("sim-temp");
  const elZone = document.getElementById("sim-zone");
  const elSpecs = document.getElementById("curve-specs-inline");

  function buildPath(p) {
    if (p.strategy === "max") {
      const y = yOf(6800);
      return {
        line: `M ${xOf(T_MIN)} ${y} L ${xOf(T_MAX)} ${y}`,
        area: `M ${xOf(T_MIN)} ${yOf(R_MIN)} L ${xOf(T_MIN)} ${y} L ${xOf(T_MAX)} ${y} L ${xOf(T_MAX)} ${yOf(R_MIN)} Z`,
      };
    }
    const pts = p.points;
    let d = `M ${xOf(T_MIN)} ${yOf(pts[0][1])} L ${xOf(pts[0][0])} ${yOf(pts[0][1])}`;
    if (p.strategy === "step") {
      for (let i = 1; i < pts.length; i++) {
        d += ` L ${xOf(pts[i][0])} ${yOf(pts[i - 1][1])} L ${xOf(pts[i][0])} ${yOf(pts[i][1])}`;
      }
    } else {
      for (let i = 1; i < pts.length; i++) {
        d += ` L ${xOf(pts[i][0])} ${yOf(pts[i][1])}`;
      }
    }
    const lastY = yOf(pts[pts.length - 1][1]);
    d += ` L ${xOf(T_MAX)} ${lastY}`;
    const area = `${d} L ${xOf(T_MAX)} ${yOf(R_MIN)} L ${xOf(pts[0][0])} ${yOf(R_MIN)} Z`;
    return { line: d, area };
  }

  function render() {
    const p = profiles[activeKey];
    const meta = T.profiles[activeKey];
    const temp = Number(slider.value);
    const res = evalRpm(p, temp);
    const col = thermalColor(temp);

    if (elTitle) elTitle.textContent = meta.name;
    if (elTemp) elTemp.textContent = `${temp}°C`;

    if (res.zone === "auto") {
      if (elRpm) elRpm.textContent = T.systemAuto;
      if (elZone) elZone.textContent = `${T.autoStatus} · ${T.noise[0][1]}`;
    } else {
      if (elRpm) elRpm.textContent = `${res.rpm.toLocaleString("en-US")} RPM`;
      const z = res.zone === "emergency" ? T.emergencyStatus : res.zone === "max" ? T.maxStatus : res.zone === "step" ? T.steppedStatus : T.linearStatus;
      if (elZone) elZone.textContent = `${z} · ${noiseFor(res.rpm)}`;
    }

    if (elSpecs) {
      elSpecs.innerHTML = isZh
        ? `<span>自动交还 <strong>${p.autoBelow > 0 ? T.belowTemp(p.autoBelow) : T.autoNone}</strong></span><span>降档回差 <strong>${p.stepHysteresis.toFixed(1)}°C</strong></span><span>保持时长 <strong>${p.downshiftHold}s</strong></span><span>降速上限 <strong>${p.slewDown} RPM/s</strong></span>`
        : `<span>Auto hand-back <strong>${p.autoBelow > 0 ? T.belowTemp(p.autoBelow) : T.autoNone}</strong></span><span>Hysteresis <strong>${p.stepHysteresis.toFixed(1)}°C</strong></span><span>Hold <strong>${p.downshiftHold}s</strong></span><span>Slew cap <strong>${p.slewDown} RPM/s</strong></span>`;
    }

    if (fan) {
      fan.rpm = res.rpm;
      fan.temp = temp;
      drawFanFrame(fan);
    }

    if (algoGroup) {
      const isMax = activeKey === "max";
      algoGroup.querySelectorAll("button").forEach((b) => {
        b.disabled = isMax;
        b.setAttribute("aria-checked", String(!isMax && b.dataset.algo === p.strategy));
      });
    }

    // Sync control point parameter chips (mirrors profiles.png!)
    if (chipsRow) {
      if (p.strategy === "max") {
        chipsRow.innerHTML = `<span class="point-readout tabular"><strong>0°C+</strong><span>|</span><strong>6800 RPM</strong></span>`;
      } else {
        chipsRow.innerHTML = p.points.map(([ptT, ptR]) =>
          `<span class="point-readout tabular"><strong>${ptT % 1 === 0 ? ptT : ptT.toFixed(1)} °C</strong><span>|</span><strong>${ptR} RPM</strong></span>`
        ).join("");
      }
    }

    const { line, area } = buildPath(p);
    const autoX = p.autoBelow > T_MIN ? xOf(p.autoBelow) : PAD.left;
    const emX = xOf(95);
    const curX = xOf(temp);
    const curY = res.rpm > 0 ? yOf(res.rpm) : yOf(p.points[0][1]);

    let out = `
      <defs>
        <linearGradient id="c-area" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stop-color="#0ea5e9" stop-opacity="0.18"></stop>
          <stop offset="100%" stop-color="#14b8a6" stop-opacity="0.02"></stop>
        </linearGradient>
        <linearGradient id="c-line" x1="0" y1="0" x2="1" y2="0">
          <stop offset="0%" stop-color="#38bdf8"></stop>
          <stop offset="48%" stop-color="#14b8a6"></stop>
          <stop offset="76%" stop-color="#f59e0b"></stop>
          <stop offset="100%" stop-color="#dc2626"></stop>
        </linearGradient>
      </defs>
    `;

    for (const r of [1500, 3100, 4700, 6200, 7200]) {
      const y = yOf(r);
      out += `<line x1="${PAD.left}" y1="${y}" x2="${W - PAD.right}" y2="${y}" stroke="rgba(15,23,42,0.075)" stroke-width="1"></line>`;
      out += `<text x="${PAD.left - 10}" y="${y + 4}" text-anchor="end" fill="#666e7d" font-size="11.5" font-variant-numeric="tabular-nums">${r.toLocaleString("en-US")}</text>`;
    }
    for (const t of [35, 48, 61, 74, 87, 100]) {
      out += `<text x="${xOf(t)}" y="${H - 10}" text-anchor="middle" fill="#666e7d" font-size="11.5" font-variant-numeric="tabular-nums">${t}°</text>`;
    }

    if (p.autoBelow > T_MIN) {
      out += `
        <rect x="${PAD.left}" y="${PAD.top}" width="${autoX - PAD.left}" height="${plotH}" fill="rgba(59,130,246,0.10)" rx="4"></rect>
        <line x1="${autoX}" y1="${PAD.top}" x2="${autoX}" y2="${PAD.top + plotH}" stroke="#2563eb" stroke-width="1.25" stroke-dasharray="4 4"></line>
        <text x="${autoX}" y="20" text-anchor="middle" fill="#1d4ed8" font-size="11.5" font-weight="600">${T.autoZone} &lt;${p.autoBelow}°</text>
      `;
    }

    out += `
      <line x1="${emX}" y1="${PAD.top}" x2="${emX}" y2="${PAD.top + plotH}" stroke="#dc2626" stroke-width="1.25" stroke-dasharray="4 4"></line>
      <text x="${W - PAD.right}" y="20" text-anchor="end" fill="#b91c1c" font-size="11.5" font-weight="600">${T.emergencyLine}</text>
      <path d="M ${xOf(42)} ${yOf(1800)} L ${xOf(95)} ${yOf(6800)}" fill="none" stroke="rgba(100,116,139,0.28)" stroke-width="1.4" stroke-dasharray="5 5"></path>
      <path d="${area}" fill="url(#c-area)"></path>
      <path d="${line}" fill="none" stroke="url(#c-line)" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"></path>
      <line x1="${curX}" y1="${PAD.top}" x2="${curX}" y2="${PAD.top + plotH}" stroke="${col}" stroke-width="1.5" stroke-opacity="0.4"></line>
    `;

    if (naiveRpm !== null) {
      out += `<circle cx="${curX}" cy="${yOf(naiveRpm)}" r="5" fill="#94a3b8" stroke="#ffffff" stroke-width="1.5"></circle>`;
    }
    out += `<circle cx="${curX}" cy="${curY}" r="9.5" fill="${col}" fill-opacity="0.18"></circle>`;
    out += `<circle cx="${curX}" cy="${curY}" r="5" fill="${col}" stroke="#ffffff" stroke-width="2"></circle>`;

    if (p.strategy !== "max") {
      p.points.forEach(([ptT, ptR], idx) => {
        const cx = xOf(ptT);
        const cy = yOf(ptR);
        out += `<circle class="drag-node ${draggingIdx === idx ? "is-dragging" : ""}" data-node-idx="${idx}" cx="${cx}" cy="${cy}" r="6.5" fill="#ffffff" stroke="${thermalColor(ptT)}" stroke-width="2.6"></circle>`;
        if (draggingIdx === idx) {
          const tipY = Math.max(PAD.top + 16, cy - 16);
          out += `<rect x="${cx - 48}" y="${tipY - 14}" width="96" height="22" rx="6" fill="#1d1d1f"></rect>`;
          out += `<text x="${cx}" y="${tipY + 1}" text-anchor="middle" fill="#ffffff" font-size="11" font-weight="600" font-variant-numeric="tabular-nums">${ptT.toFixed(1)}° · ${ptR}</text>`;
        }
      });
    }

    svg.innerHTML = out;
  }

  function svgPoint(e) {
    const r = svg.getBoundingClientRect();
    return { x: ((e.clientX - r.left) / r.width) * W, y: ((e.clientY - r.top) / r.height) * H };
  }

  svg.addEventListener("pointerdown", (e) => {
    const node = e.target.closest("[data-node-idx]");
    if (!node) return;
    draggingIdx = Number(node.dataset.nodeIdx);
    svg.setPointerCapture(e.pointerId);
    render();
  });

  svg.addEventListener("pointermove", (e) => {
    if (draggingIdx === -1) return;
    const p = profiles[activeKey];
    const pts = p.points;
    const { x, y } = svgPoint(e);
    const minT = draggingIdx === 0 ? 42 : pts[draggingIdx - 1][0] + 2;
    const maxT = draggingIdx === pts.length - 1 ? 94 : pts[draggingIdx + 1][0] - 2;
    const minR = draggingIdx === 0 ? 1500 : pts[draggingIdx - 1][1];
    const maxR = draggingIdx === pts.length - 1 ? 6800 : pts[draggingIdx + 1][1];

    const snappedT = Math.round(Math.max(minT, Math.min(maxT, tempFromX(x))) * 2) / 2;
    const snappedR = Math.round(Math.max(minR, Math.min(maxR, rpmFromY(y))) / 50) * 50;
    pts[draggingIdx] = [snappedT, snappedR];
    if (draggingIdx === 0) p.autoBelow = Math.round(snappedT);
    render();
  });

  const endDrag = () => { if (draggingIdx !== -1) { draggingIdx = -1; render(); } };
  svg.addEventListener("pointerup", endDrag);
  svg.addEventListener("pointercancel", endDrag);

  function stopBurst() {
    burstActive = false;
    naiveRpm = null;
    cancelAnimationFrame(burstRaf);
    if (burstBtn) { burstBtn.setAttribute("aria-pressed", "false"); burstBtn.textContent = T.burstStart; }
    render();
  }

  burstBtn?.addEventListener("click", () => {
    if (burstActive) { stopBurst(); return; }
    burstActive = true;
    burstBtn.setAttribute("aria-pressed", "true");
    burstBtn.textContent = T.burstStop;
    const start = performance.now();
    const tick = (now) => {
      if (!burstActive) return;
      const u = Math.min(1, (now - start) / 6800);
      const base = u < 0.35 ? 48 + (u / 0.35) * 41
        : u < 0.72 ? 89 - ((u - 0.35) / 0.37) * 20 + Math.sin(u * 42) * 3.2
        : 69 - ((u - 0.72) / 0.28) * 19;
      slider.value = String(Math.round(base));
      naiveRpm = Math.max(1800, Math.min(6800, 1800 + ((base - 42) / 53) * 5000 + Math.sin(u * 68) * 280));
      render();
      if (u < 1) burstRaf = requestAnimationFrame(tick);
      else stopBurst();
    };
    burstRaf = requestAnimationFrame(tick);
  });

  resetBtn?.addEventListener("click", () => {
    profiles[activeKey] = JSON.parse(JSON.stringify(FACTORY_PROFILES[activeKey]));
    render();
  });

  sidebar.addEventListener("click", (e) => {
    const btn = e.target.closest("[data-profile]");
    if (!btn) return;
    activeKey = btn.dataset.profile;
    sidebar.querySelectorAll("[data-profile]").forEach((b) => b.setAttribute("aria-selected", String(b === btn)));
    render();
  });

  algoGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-algo]");
    if (!btn || activeKey === "max") return;
    profiles[activeKey].strategy = btn.dataset.algo;
    render();
  });

  slider.addEventListener("input", () => { if (burstActive) stopBurst(); render(); });

  motionBtn?.addEventListener("click", () => {
    if (!fan) return;
    fan.paused = !fan.paused;
    motionBtn.textContent = fan.paused ? T.playMotion : T.pauseMotion;
  });

  render();
}

/* ==========================================================================
   5. Bento Studio: 24h Circadian Timeline, 3-Style Canvas Impellers, Menu Bar, Heatmap, Lightbox
   ========================================================================== */

function initBentoStudio() {
  // 5A. True-to-App 24-Hour Circadian Timeline
  const timeSlider = document.getElementById("circadian-slider");
  const needle = document.getElementById("circadian-needle");
  const nowPill = document.getElementById("circadian-now-pill");
  const activeLine = document.getElementById("circadian-active-line");

  function renderTimeline() {
    if (!timeSlider || !needle) return;
    const mins = Number(timeSlider.value);
    const hh = Math.floor(mins / 60) % 24;
    const mm = mins % 60;
    const clock = `${String(hh).padStart(2, "0")}:${String(mm).padStart(2, "0")}`;
    const pct = Math.max(4, Math.min(96, (mins / 1440) * 100));
    needle.style.setProperty("--needle-pct", `${pct.toFixed(1)}%`);
    if (nowPill) nowPill.textContent = `${T.nowPrefix} ${clock}`;
    const slot = T.circadian.find((s) => mins < s.end) || T.circadian[2];
    if (activeLine) activeLine.textContent = slot.rule;
  }
  timeSlider?.addEventListener("input", renderTimeline);
  renderTimeline();

  // 5B. Exact 3-Style Canvas Impeller Studio (from ThermalComponents.swift)
  const impEntry = registerFan(document.getElementById("impeller-canvas"), { style: "turbine", rpm: 3600, temp: 62, isDark: true });
  const impCap = document.getElementById("impeller-caption");
  const impStyleGroup = document.querySelector("[data-impeller-style]");
  const impSpeedGroup = document.querySelector("[data-impeller-speed]");

  impStyleGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-style]");
    if (!btn || !impEntry) return;
    impEntry.style = btn.dataset.style;
    if (impCap) impCap.textContent = T.impellers[btn.dataset.style];
    impStyleGroup.querySelectorAll("button").forEach((b) => b.setAttribute("aria-checked", String(b === btn)));
    drawFanFrame(impEntry);
  });

  impSpeedGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-rpm]");
    if (!btn || !impEntry) return;
    impEntry.rpm = Number(btn.dataset.rpm);
    impEntry.temp = impEntry.rpm >= 6000 ? 86 : impEntry.rpm >= 3000 ? 64 : 46;
    impSpeedGroup.querySelectorAll("button").forEach((b) => b.setAttribute("aria-checked", String(b === btn)));
    drawFanFrame(impEntry);
  });

  // 5C. Dual Light & Dark macOS Menu Bar Preview (from settings.png)
  const mbLightItem = document.getElementById("mb-preview-light");
  const mbDarkItem = document.getElementById("mb-preview-dark");
  const mbLayoutGroup = document.querySelector("[data-mb-layout]");
  const mbSpinBtn = document.getElementById("mb-spin-toggle");
  let mbMode = "icon-val";
  let mbSpin = false;

  function renderMb() {
    const svg = `<svg width="16" height="16" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><g class="menubar-fan-rotor ${mbSpin ? "is-spinning" : ""}" style="--spin-dur:1.3s"><path d="M12 12 C11 7 13 2 16 2 C17 5 15 9 12 12 Z"/><path d="M12 12 C11 7 13 2 16 2 C17 5 15 9 12 12 Z" transform="rotate(60 12 12)"/><path d="M12 12 C11 7 13 2 16 2 C17 5 15 9 12 12 Z" transform="rotate(120 12 12)"/><path d="M12 12 C11 7 13 2 16 2 C17 5 15 9 12 12 Z" transform="rotate(180 12 12)"/><path d="M12 12 C11 7 13 2 16 2 C17 5 15 9 12 12 Z" transform="rotate(240 12 12)"/><path d="M12 12 C11 7 13 2 16 2 C17 5 15 9 12 12 Z" transform="rotate(300 12 12)"/><circle cx="12" cy="12" r="2.6"/></g></svg>`;
    const html = mbMode === "icon" ? svg
      : mbMode === "icon-val" ? `${svg}<span class="tabular">68°</span>`
      : mbMode === "stack" ? `${svg}<span class="mb-stack-lines tabular"><span>68°</span><span>2.8k</span></span>`
      : `<span class="tabular">68° · 2.8k</span>`;
    if (mbLightItem) mbLightItem.innerHTML = html;
    if (mbDarkItem) mbDarkItem.innerHTML = html;
  }

  mbLayoutGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-mode]");
    if (!btn) return;
    mbMode = btn.dataset.mode;
    mbLayoutGroup.querySelectorAll("button").forEach((b) => b.setAttribute("aria-checked", String(b === btn)));
    renderMb();
  });

  mbSpinBtn?.addEventListener("click", () => {
    mbSpin = !mbSpin;
    mbSpinBtn.setAttribute("aria-pressed", String(mbSpin));
    renderMb();
  });
  renderMb();

  // 5D. True-to-App AppleSMC Sensor Heatmap (with Filter + Thermal Capsule Bar + Hotspot Target)
  const dieGrid = document.getElementById("die-grid");
  const dieInspector = document.getElementById("die-inspector");
  const dieLoadBtn = document.getElementById("die-load-btn");
  const dieFilterGroup = document.querySelector("[data-die-filter]");

  const BASE_PROBES = [
    ["TPD0", 52.9, "CPU"], ["TPD1", 49.1, "CPU"], ["TPD2", 50.1, "CPU"],
    ["TPD3", 49.3, "CPU"], ["TPD5", 52.6, "CPU"], ["TPD7", 54.7, "CPU"],
    ["TRD0", 48.0, "CPU"], ["TRD1", 46.9, "CPU"], ["TRD5", 48.7, "CPU"],
    ["Te05", 45.8, "CPU"], ["Te09", 46.4, "CPU"], ["TPDX", 54.5, "CPU"],
    ["Tg00", 51.4, "GPU"], ["Tg01", 52.8, "GPU"], ["Tg02", 53.6, "GPU"],
    ["Tg03", 52.1, "GPU"], ["Tg04", 54.2, "GPU"], ["Tg05", 51.9, "GPU"],
  ];

  let aiLoad = false;
  let family = "all";
  let selectedKey = "TPD7";

  function renderDie() {
    if (!dieGrid) return;
    const all = BASE_PROBES.map(([k, base, grp], idx) => {
      const delta = aiLoad ? (grp === "GPU" ? 32.1 + (idx % 3) * 2.1 : 21.8 + (idx % 4) * 1.9) : 0;
      return { k, v: base + delta, grp };
    });
    const list = all.filter((item) => family === "all" || item.grp.toLowerCase() === family);
    const hottest = list.reduce((a, b) => (b.v > a.v ? b : a), list[0]);
    if (!list.some((x) => x.k === selectedKey)) selectedKey = hottest.k;

    dieGrid.innerHTML = list.map(({ k, v }) => {
      const pal = thermalPalette(v);
      const frac = Math.min(100, Math.max(10, ((v - 35) / 62) * 100));
      const isHot = k === hottest.k;
      const isSel = k === selectedKey;
      const bg = v >= 85 ? "rgba(239,68,68,0.24)" : v >= 72 ? "rgba(245,158,11,0.20)" : "rgba(56,189,248,0.12)";
      return `
        <button type="button" class="die-cell ${isSel ? "is-hottest" : ""}" data-probe-key="${k}" aria-pressed="${isSel}" style="background:${bg}">
          <span class="die-cell-top"><span>${k}</span><span>${isHot ? "⌖" : ""}</span></span>
          <span class="die-val tabular">${v.toFixed(1)}°</span>
          <span class="die-bar-track"><span class="die-bar-fill" style="width:${frac.toFixed(0)}%;background:linear-gradient(90deg,${pal.p},${pal.s})"></span></span>
        </button>`;
    }).join("");

    const active = list.find((x) => x.k === selectedKey) || hottest;
    if (dieInspector && active) dieInspector.textContent = T.dieInspect(active.k, active.v, active.grp);
  }

  dieGrid?.addEventListener("click", (e) => {
    const cell = e.target.closest("[data-probe-key]");
    if (!cell) return;
    selectedKey = cell.dataset.probeKey;
    renderDie();
  });

  dieFilterGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-family]");
    if (!btn) return;
    family = btn.dataset.family;
    dieFilterGroup.querySelectorAll("button").forEach((b) => b.setAttribute("aria-checked", String(b === btn)));
    renderDie();
  });

  dieLoadBtn?.addEventListener("click", () => {
    aiLoad = !aiLoad;
    dieLoadBtn.setAttribute("aria-pressed", String(aiLoad));
    selectedKey = aiLoad ? "Tg02" : "TPD7";
    renderDie();
  });
  renderDie();

  // 5E. Native Modal Lightbox Dialog (Modern Web Guidance `dialog`)
  const dialog = document.getElementById("shot-lightbox");
  const dlgImg = document.getElementById("lightbox-img");
  const dlgTitle = document.getElementById("lightbox-title");

  document.querySelectorAll("[data-lightbox-src]").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (!dialog || !dlgImg || !dlgTitle) return;
      dlgImg.src = btn.dataset.lightboxSrc;
      dlgImg.alt = btn.dataset.lightboxAlt || "";
      dlgTitle.textContent = btn.dataset.lightboxTitle || "";
      dialog.showModal();
    });
  });

  if (dialog && !("closedBy" in HTMLDialogElement.prototype)) {
    const outside = (e) => {
      const r = dialog.getBoundingClientRect();
      return e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom;
    };
    let downOutside = false;
    dialog.addEventListener("pointerdown", (e) => { downOutside = outside(e); });
    dialog.addEventListener("pointerup", (e) => { if (downOutside && outside(e)) dialog.close(); });
  }
}

/* ==========================================================================
   6. Hardware Fail-Safe Fault Injector + Accessible Guide Tabs & Copy
   ========================================================================== */

function initFaultInjector() {
  const list = document.querySelector("[data-fault-list]");
  const hudDaemon = document.getElementById("hud-daemon");
  const hudWatchdog = document.getElementById("hud-watchdog");
  const hudOwner = document.getElementById("hud-owner");
  const hudRpm = document.getElementById("hud-rpm");
  const logEl = document.getElementById("fault-log");
  if (!list || !logEl) return;

  let timers = [];
  function runFault(key) {
    timers.forEach(clearTimeout);
    timers = [];
    const scenario = T.faults[key];
    if (!scenario) return;
    list.querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.fault === key)));
    const lines = [];
    scenario.steps.forEach((step, idx) => {
      timers.push(setTimeout(() => {
        const apply = (el, val, cls) => {
          if (!el) return;
          el.textContent = val;
          el.classList.remove("is-safe", "is-warn", "is-alert");
          if (cls) el.classList.add(cls);
        };
        apply(hudDaemon, step.daemon, step.cls[0]);
        apply(hudWatchdog, step.watchdog, step.cls[1]);
        apply(hudOwner, step.owner, step.cls[2]);
        apply(hudRpm, step.rpm, step.cls[3]);
        lines.push(step.log);
        logEl.textContent = lines.join("\n");
      }, idx * 700));
    });
  }

  list.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-fault]");
    if (btn) runFault(btn.dataset.fault);
  });
  runFault("watchdog");
}

function initGuideAndCopy() {
  document.querySelectorAll("[data-tabs]").forEach((root) => {
    const tablist = root.querySelector("[role='tablist']");
    if (!tablist) return;
    const tabs = Array.from(tablist.querySelectorAll("[role='tab']"));
    const panels = tabs.map((tab) => root.querySelector(`[role='tabpanel'][aria-labelledby='${tab.id}']`));

    function activate(idx, focus = false) {
      tabs.forEach((tab, i) => {
        const active = i === idx;
        tab.setAttribute("aria-selected", String(active));
        tab.tabIndex = active ? 0 : -1;
        const p = panels[i];
        if (p) {
          if (active) p.removeAttribute("hidden");
          else p.setAttribute("hidden", "until-found");
        }
      });
      tabs[idx].scrollIntoView({ block: "nearest", inline: "nearest" });
      if (focus) tabs[idx].focus();
    }

    tablist.addEventListener("click", (e) => {
      const tab = e.target.closest("[role='tab']");
      const i = tabs.indexOf(tab);
      if (i !== -1) activate(i, false);
    });

    tablist.addEventListener("keydown", (e) => {
      const cur = tabs.indexOf(document.activeElement);
      if (cur === -1) return;
      let next = cur;
      if (e.key === "ArrowRight") next = (cur + 1) % tabs.length;
      else if (e.key === "ArrowLeft") next = (cur - 1 + tabs.length) % tabs.length;
      else if (e.key === "Home") next = 0;
      else if (e.key === "End") next = tabs.length - 1;
      else return;
      e.preventDefault();
      activate(next, true);
    });

    panels.forEach((p, i) => p?.addEventListener("beforematch", () => activate(i, false)));
  });

  const cliGroup = document.querySelector("[data-cli-presets]");
  const cliCode = document.getElementById("code-cli");
  const cliOut = document.getElementById("cli-live-out");
  cliGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-preset]");
    const item = btn && T.cliPresets[btn.dataset.preset];
    if (!item || !cliCode || !cliOut) return;
    cliCode.textContent = item.cmd;
    cliOut.textContent = item.res;
    cliGroup.querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b === btn)));
  });

  const mcpGroup = document.querySelector("[data-mcp-presets]");
  const mcpCall = document.getElementById("mcp-live-call");
  const mcpOut = document.getElementById("mcp-live-out");
  mcpGroup?.addEventListener("click", (e) => {
    const btn = e.target.closest("button[data-preset]");
    const item = btn && T.mcpPresets[btn.dataset.preset];
    if (!item || !mcpCall || !mcpOut) return;
    mcpCall.textContent = item.call;
    mcpOut.textContent = item.res;
    mcpGroup.querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b === btn)));
  });

  const live = document.getElementById("copy-live-region");
  document.querySelectorAll("[data-copy-target]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const target = document.getElementById(btn.dataset.copyTarget);
      if (!target) return;
      try {
        await navigator.clipboard.writeText(target.textContent.trim());
        btn.textContent = T.copied;
        if (live) live.textContent = T.copied;
        setTimeout(() => { btn.textContent = T.copy; }, 1800);
      } catch (_) {}
    });
  });
}

initNavbar();
initHeroStage();
initPopoverShowcase();
initCurveStudio();
initBentoStudio();
initFaultInjector();
initGuideAndCopy();
startFanLoop();
