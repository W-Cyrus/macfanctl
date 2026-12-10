# MacFanCtl Google Search SEO & Indexing SOP

本手册面向 **MacFanCtl** 开源项目（`https://github.com/W-Cyrus/macfanctl`）及其 GitHub Pages 双语宣传官网（`https://w-cyrus.github.io/macfanctl/`），提供从代码级 SEO、GitHub 仓库权重优化、Google Search Console 收录提交到站外高权重外链冷启动的完整可执行 SOP。

---

## 1. 目标关键词矩阵（站内已完成布局）

Google 对中英文搜索意图会分别匹配对应语种页面，因此官网拆分为双独立静态入口并配置双向 `hreflang` 与独立 `canonical`：

| 页面 / 入口 | 目标语种 | 核心覆盖关键词 |
| :--- | :--- | :--- |
| `https://w-cyrus.github.io/macfanctl/` | `en` (`x-default`) | `mac fan control`, `mac fan`, `macfan`, `macfanctl`, `apple silicon fan control`, `macbook pro fan control`, `free macs fan control alternative`, `tg pro open source alternative`, `mac fan mcp server` |
| `https://w-cyrus.github.io/macfanctl/zh/` | `zh-Hans` | `苹果风扇`, `苹果电脑风扇控制`, `Mac 风扇控制`, `Mac 风扇`, `MacFan`, `MacFanCtl`, `Apple Silicon 风扇控制`, `MacBook Pro 风扇调速`, `Macs Fan Control 免费替代` |
| `https://github.com/W-Cyrus/macfanctl` | 中英双语 | 仓库描述、Topics、双语 README 与 Releases 双向锚文本回链官网 |

**已完成的技术 SEO 资产：**
- `site/index.html` 与 `site/zh/index.html`：独立语义 `<title>`、`<meta name="description">`、`canonical`、双向 `hreflang`、Open Graph / Twitter Card（`site/assets/og-card.png`）。
- 结构化数据（JSON-LD `@graph`）：内嵌 `WebSite`、`SoftwareApplication`（含免费价格 `0`、MIT 协议、版本号、截图与 `alternateName` 别名）与 `FAQPage`（与页面 `<details>` 可见问答逐字一致）。
- 爬虫抓取文件：`site/sitemap.xml`（含 `xhtml:link` 多语种标注）、`site/robots.txt`、`site/.nojekyll`。
- Core Web Vitals 性能：WebP 压缩截图（LCP 降体积 ~90%）、首屏主图 `fetchpriority="high"` + 显式 `width`/`height` 防 CLS、屏下图片 `loading="lazy"`。

---

## 2. Day 0：部署 GitHub Pages 并更新仓库元数据

### Step 2.1 推送代码并启用 GitHub Pages

1. 提交并推送 `site/`、`.github/workflows/pages.yml`、`README.md`、`README_EN.md`、`docs/SEO_SOP.md` 到 `main` 分支。
2. 前往 GitHub 仓库 **Settings → Pages → Build and deployment → Source**，选择 **GitHub Actions**（工作流 `.github/workflows/pages.yml` 会自动将 `site/` 部署到 `https://w-cyrus.github.io/macfanctl/`）。
3. 部署完成后访问验证以下 4 个 URL 均返回 `200 OK`：
   - `https://w-cyrus.github.io/macfanctl/`
   - `https://w-cyrus.github.io/macfanctl/zh/`
   - `https://w-cyrus.github.io/macfanctl/sitemap.xml`
   - `https://w-cyrus.github.io/macfanctl/robots.txt`

### Step 2.2 优化 GitHub 仓库 Description、Homepage 与 Topics

GitHub 仓库本身在 Google 拥有极高域名权重。原仓库 `homepageUrl` 为空且缺少 `mac-fan-control` / `mac-fan` / `macfan` 精准词与中文短语；执行以下 `gh` 命令即可一键优化（Topics 严格控制在 GitHub 上限 20 个以内）：

```bash
# 1. 更新仓库 Homepage 与高搜索意图 Description（自然覆盖 Mac Fan Control / 苹果风扇控制）
gh repo edit W-Cyrus/macfanctl \
  --homepage "https://w-cyrus.github.io/macfanctl/" \
  --description "MacFanCtl — Free open-source Mac Fan Control (苹果风扇控制) for Apple Silicon (M1–M5): native AppleSMC daemon, SwiftUI dashboard, menu bar app, JSON CLI & MCP server"

# 2. 用精准高搜索词替换低频重复 Topic（保持 <= 20 个）
gh repo edit W-Cyrus/macfanctl \
  --remove-topic "m1" --remove-topic "m2" --remove-topic "m3" --remove-topic "m4" \
  --add-topic "mac-fan-control" --add-topic "mac-fan" --add-topic "macfan" --add-topic "macs-fan-control"
```

> 建议同时在 GitHub **Settings → General → Social preview** 上传 `site/assets/og-card.png`，这样仓库链接在 X、Reddit、V2EX、微信等平台分享时也会展示精致预览图。

---

## 3. Day 1：Google Search Console 与 Bing 收录认证

新发布的 `github.io` 子路径若仅靠自然爬行可能需要数周才被收录；通过搜索引擎站长平台主动提交通常可将首次索引缩短至 **24–72 小时**。

### Step 3.1 Google Search Console (GSC)

1. 打开 [Google Search Console](https://search.google.com/search-console)，点击 **添加资源** → 选择右侧 **网址前缀（URL prefix）**，输入：
   ```
   https://w-cyrus.github.io/macfanctl/
   ```
2. 选择 **HTML 标记（HTML tag）** 验证方式，将 Google 提供的 `<meta name="google-site-verification" content="..." />` 添加到 `site/index.html` 的 `<head>` 中并推送部署，然后回到 GSC 点击 **验证**。
3. 验证通过后，进入左侧 **站点地图（Sitemaps）**，输入 `sitemap.xml` 并提交。
4. 在顶部 **网址检查（URL Inspection）** 中依次输入以下两个地址，分别点击 **测试实时网址** → **请求编入索引（Request Indexing）**：
   - `https://w-cyrus.github.io/macfanctl/`
   - `https://w-cyrus.github.io/macfanctl/zh/`

### Step 3.2 结构化数据与富媒体结果校验

打开 [Google Rich Results Test](https://search.google.com/test/rich-results)，分别测试 `/` 与 `/zh/`，确认 `SoftwareApplication` 与 `FAQPage` 两项结构化数据均通过且零错误。

### Step 3.3 Bing Webmaster Tools（顺带覆盖 DuckDuckGo 与 AI 搜索）

打开 [Bing Webmaster Tools](https://www.bing.com/webmasters)，直接点击 **从 Google Search Console 导入**，30 秒即可自动同步验证和 `sitemap.xml`。

---

## 4. Week 1–4：高权重外链冷启动策略（突破竞争词核心）

在 Google 中，`mac fan control`（老牌商业软件 CrystalIDEA Macs Fan Control 占据多年）与 `苹果风扇` 属于中高竞争词。单靠站内关键词可以稳定命中品牌词与长尾词（如 `macfanctl`、`open source apple silicon fan control`、`mac fan mcp server`），要让 `mac fan control / mac fan / macfan / 苹果风扇` 持续爬升到首页，关键在于 **高质量自然外链与真实点击信号**。

### 中文核心渠道（Google 中文索引极快）

1. **V2EX（`/go/macos` 或 `/go/create`）**
   - 标题示例：`开源了一个专为 Apple Silicon 打造的免费苹果风扇控制工具 MacFanCtl（原生 SwiftUI + 防拉锯曲线 + 看门狗 + MCP）`
   - 正文同时附上官网中文页（`https://w-cyrus.github.io/macfanctl/zh/`）与 GitHub 地址。
2. **少数派（sspai.com） / 知乎专栏**
   - 撰写一篇深度实测或教程文，标题自然包含长尾与核心词，例如：《MacBook Pro 发热降频怎么办？免费开源的苹果电脑风扇控制工具 MacFanCtl 深度体验（对比 Macs Fan Control）》。
   - 文中真实展示防拉锯曲线、休眠保护和 MCP 玩法，文末链接回官网 `/zh/`。

### 英文核心渠道（拉升 `mac fan control` / `mac fan` / `macfan` 国际权重）

1. **AlternativeTo**（极高 ROI）
   - 将 MacFanCtl 提交为 **Macs Fan Control** 与 **TG Pro** 的免费开源替代软件（主页填 `https://w-cyrus.github.io/macfanctl/`）。AlternativeTo 在 `mac fan control alternative`、`free mac fan control` 搜索结果中长期稳居首页。
2. **Reddit 垂直社区**
   - `r/macapps`、`r/macbookpro`、`r/macos`、`r/LocalLLaMA`（强调本地跑大模型前通过 CLI/MCP 预冷防降频的差异化卖点）。
3. **Hacker News（Show HN）**
   - 标题示例：`Show HN: MacFanCtl – Open-source Apple Silicon Mac fan control (SwiftUI, Watchdog, CLI & MCP)`，URL 指向官网 `https://w-cyrus.github.io/macfanctl/`。
4. **Awesome Lists PR 与软件目录**
   - 向 `jaywcjlove/awesome-mac`、`serhii-londar/open-source-mac-os-apps`、`punkpeye/awesome-mcp-servers` 提交 PR，自然带出官网与 GitHub 链接。
5. **后续进阶：上架 Homebrew Cask**
   - 当版本趋于稳定后，通过 Homebrew Tap 或官方 `homebrew-cask` 提供 `brew install --cask macfanctl`；Homebrew 公式页面（`formulae.brew.sh`）自带极高域名权重，对 `mac fan control` 与 `macfan` 搜索排名拉升非常显著。

---

## 5. 持续运维与双周复盘清单

1. **每两周检查 GSC「效果（Performance）」报表**：
   - 按查询词筛选：`mac fan`、`macfan`、`苹果风扇`、`macbook`、`fan control`。
   - 对「展示高但点击率低（CTR < 3%）」的关键词，微调 `<title>` 和 `<meta name="description">` 的价值卖点。
   - 将 GSC 中出现的新真实长尾搜索词（如新芯片型号 `M5 MacBook Pro fan control` 或新 macOS 版本名）自然补充到官网 FAQ 与 `FAQPage` JSON-LD 中。
2. **每次发版同步更新 3 处版本号与时间**：
   - 更新 `site/index.html` 与 `site/zh/index.html` 中的 `softwareVersion`、按钮文案和安装命令里的 DMG 版本号。
   - 更新 `site/sitemap.xml` 中的 `<lastmod>` 日期，通知 Google 重新抓取。
   - 在 GitHub Release Notes 顶部放置官网链接，并在标题中保留 `MacFanCtl vX.Y.Z — Apple Silicon Mac Fan Control`。
3. **可选加分项：绑定独立域名**：
   - 若未来希望在 `mac fan control` 主词上获得更高点击率，可在 GitHub Pages 绑定简短自定义域名（如 `macfanctl.app` 或 `macfanctl.dev`），GitHub Pages 免费自动签发 Let's Encrypt HTTPS 证书，同时将 `canonical`、`hreflang`、`sitemap.xml` 与 `og:url` 统一切换即可。
