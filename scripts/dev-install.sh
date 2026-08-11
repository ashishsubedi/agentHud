#!/usr/bin/env bash
set -euo pipefail

echo "==> Installing Agent HUD (development build)..."

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# 1. Check prerequisites
command -v swift >/dev/null 2>&1 || { echo "Error: swift compiler is required."; exit 1; }
command -v node >/dev/null 2>&1 || { echo "Error: node is required."; exit 1; }

# 2. Build Swift release binary
echo "==> Building AgentHUD Swift app..."
cd "${REPO_DIR}/macos/AgentHUD"
swift build -c release

BUILD_BIN="${REPO_DIR}/macos/AgentHUD/.build/release/AgentHUD"
if [ ! -f "${BUILD_BIN}" ]; then
  echo "Error: Swift release binary not found at ${BUILD_BIN}"
  exit 1
fi

# 3. Create Application Support socket directory (0700 permissions per plan §6)
APP_SUPPORT_DIR="${HOME}/Library/Application Support/AgentHUD"
mkdir -p "${APP_SUPPORT_DIR}"
chmod 0700 "${APP_SUPPORT_DIR}"

# 4. Install AgentHUD.app to ~/Applications/
APP_BUNDLE="${HOME}/Applications/AgentHUD.app"
echo "==> Installing AgentHUD.app to ${APP_BUNDLE}..."
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "${BUILD_BIN}" "${APP_BUNDLE}/Contents/MacOS/AgentHUD"
chmod +x "${APP_BUNDLE}/Contents/MacOS/AgentHUD"

cat << 'EOF_PLIST' > "${APP_BUNDLE}/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>AgentHUD</string>
    <key>CFBundleIdentifier</key>
    <string>com.agenthud.app</string>
    <key>CFBundleName</key>
    <string>Agent HUD</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
</dict>
</plist>
EOF_PLIST

# Sign app bundle with Apple Development / ad-hoc identity
SIGN_ID=$(security find-identity -v -p codesigning | grep "Apple Development" | head -n 1 | cut -d '"' -f 2 || echo "-")
echo "==> Signing AgentHUD.app with identity: ${SIGN_ID}..."
codesign --force --deep --sign "${SIGN_ID}" "${APP_BUNDLE}" >/dev/null 2>&1 || codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true

# Register app bundle with macOS Launch Services
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${APP_BUNDLE}" >/dev/null 2>&1 || true

# 5. Build and install OpenCode plugin adapter
echo "==> Building and installing OpenCode plugin adapter..."
cd "${REPO_DIR}/integrations/opencode"
npm run build

for DIR in "${HOME}/.config/opencode/plugins/agent-hud" "${HOME}/.opencode/plugins/agent-hud"; do
  mkdir -p "${DIR}"
  cp -r "${REPO_DIR}/integrations/opencode/"* "${DIR}/"
done

OPENCODE_CONFIG="${HOME}/.config/opencode/opencode.json"
if [ -f "${OPENCODE_CONFIG}" ]; then
  if ! grep -q "agent-hud" "${OPENCODE_CONFIG}"; then
    echo "==> Registering agent-hud in ${OPENCODE_CONFIG}..."
    node -e '
      const fs = require("fs");
      const path = process.argv[1];
      const cfg = JSON.parse(fs.readFileSync(path, "utf8"));
      cfg.plugin = cfg.plugin || [];
      if (!cfg.plugin.includes("./plugins/agent-hud/dist/index.js")) {
        cfg.plugin.unshift("./plugins/agent-hud/dist/index.js");
      }
      fs.writeFileSync(path, JSON.stringify(cfg, null, 2));
    ' "${OPENCODE_CONFIG}"
  fi
fi

# 6. Diagnostics & Verification
echo ""
echo "========================================================"
echo "  Agent HUD Development Installation Complete!"
echo "========================================================"
echo "  • App location: ${APP_BUNDLE}"
echo "  • Socket dir:   ${APP_SUPPORT_DIR}"
echo "  • Plugin dir:   ${HOME}/.config/opencode/plugins/agent-hud"
echo ""
echo "Note (macOS 26 notifications):"
echo "  If notifications do not appear on local builds, enable"
echo "  notifications for Agent HUD in:"
echo "    System Settings → Notifications → Agent HUD"
echo "========================================================"
