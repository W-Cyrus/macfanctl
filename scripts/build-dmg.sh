#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERSION="0.8.2"
STAGING="$(mktemp -d "$ROOT/build/dmg.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/MacFanCtl.app"
DMG="$ROOT/dist/macfanctl-$VERSION.dmg"

mkdir -p "$ROOT/dist" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$STAGING/icon"

# App icon
swift "$ROOT/scripts/make-icon.swift" "$STAGING/icon/icon-1024.png" >/dev/null
mkdir -p "$STAGING/icon/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z "$s" "$s" "$STAGING/icon/icon-1024.png" --out "$STAGING/icon/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z "$d" "$d" "$STAGING/icon/icon-1024.png" --out "$STAGING/icon/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$STAGING/icon/AppIcon.iconset" -o "$STAGING/icon/AppIcon.icns"

cp "$ROOT/build/MacFanCtlMenuBar" "$APP/Contents/MacOS/MacFanCtl"
cp "$ROOT/build/macfanctl" "$APP/Contents/Resources/macfanctl"
cp "$ROOT/config.example.json" "$APP/Contents/Resources/config.default.json"
cp "$ROOT/build/macfanctl-mcp" "$APP/Contents/Resources/macfanctl-mcp"
cp "$STAGING/icon/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
chmod +x "$APP/Contents/MacOS/MacFanCtl" "$APP/Contents/Resources/macfanctl"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>CFBundleExecutable</key><string>MacFanCtl</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.local.macfanctl.menubar</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>MacFanCtl</string>
    <key>CFBundleDisplayName</key><string>MacFanCtl</string>
    <key>CFBundleGetInfoString</key><string>macfanctl $VERSION, © 2026 W-Cyrus</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>11</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© 2026 W-Cyrus</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP/Contents/Resources/macfanctl" "$APP/Contents/Resources/macfanctl-mcp" >/dev/null
codesign --force --deep --sign - "$APP" >/dev/null

# Release preflight: reject an artifact that cannot run on the advertised
# minimum OS, has the wrong architecture, or contains a stale version.
for bin in "$APP/Contents/MacOS/MacFanCtl" "$APP/Contents/Resources/macfanctl" "$APP/Contents/Resources/macfanctl-mcp"; do
  file "$bin" | grep -q "arm64" || { echo "ERROR: $bin is not arm64" >&2; exit 1; }
  minos=$(otool -l "$bin" | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/{print $2; exit}')
  [ "$minos" = "13.0" ] || { echo "ERROR: $bin minOS=$minos, expected 13.0" >&2; exit 1; }
done
bundled=$("$APP/Contents/Resources/macfanctl" version | awk 'NR==1 {print $2}')
[ "$bundled" = "$VERSION" ] || { echo "ERROR: bundled version $bundled != $VERSION" >&2; exit 1; }
codesign --verify --deep --strict "$APP" || { echo "ERROR: codesign verification failed" >&2; exit 1; }

mkdir -p "$STAGING/image"
cp -R "$APP" "$STAGING/image/"
ln -s /Applications "$STAGING/image/Applications"
cat > "$STAGING/image/安装说明.txt" <<'TXT'
macfanctl 0.8.2（仅支持 Apple Silicon，macOS 13 及以上）
作者：W-Cyrus

1. 把 MacFanCtl 拖到 Applications 文件夹。
2. 从「应用程序」打开 MacFanCtl（菜单栏会出现风扇图标）。
3. 首次打开会提示安装后台服务，点击「安装」并输入管理员密码。
4. 菜单栏可以切换策略、恢复系统自动、打开原生窗口或「设置…」。
   MCP 命令：/Applications/MacFanCtl.app/Contents/Resources/macfanctl-mcp

说明：
- 退出菜单栏不会停止后台控温服务。
- 卸载：sudo /usr/local/bin/macfanctl uninstall
- 配置：/Library/Application Support/macfanctl/config.json
- 日志：默认 /var/log/macfanctl.log，可在「设置 → 服务与日志」修改路径和保留设置
- 主窗口「策略」可编辑五套默认策略或新建策略；菜单栏与语言设置位于「设置 → 外观与菜单栏」
- 若菜单栏项被系统收起，点击菜单栏右侧的 « 展开隐藏项，按住 Command 拖到可见区域

本应用为 ad-hoc 签名。若 macOS 提示“无法验证开发者”，
请在「系统设置 → 隐私与安全性」中允许，或右键应用选择「打开」。
TXT

hdiutil create -ov -volname "macfanctl" -srcfolder "$STAGING/image" -ov -format UDZO "$DMG" >/dev/null
echo "DMG: $DMG"
ls -lh "$DMG"
