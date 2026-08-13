#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

INSTALL_OPENCODE=false
INSTALL_AGY=false
FLAG_PASSED=false

usage() {
  cat << 'EOF'
Usage: dev-install.sh [options]

Options:
  --opencode    Install Agent HUD app and OpenCode integration only
  --agy         Install Agent HUD app and AGY (Antigravity CLI) integration only
  --all         Install Agent HUD app and all integrations (OpenCode & AGY)
  --help, -h    Show this help message

If no flags are specified, available agent environments are detected
and an interactive checklist is presented.
EOF
}

# 1. Parse command line arguments
while [ $# -gt 0 ]; do
  case "$1" in
    --opencode)
      INSTALL_OPENCODE=true
      FLAG_PASSED=true
      shift
      ;;
    --agy)
      INSTALL_AGY=true
      FLAG_PASSED=true
      shift
      ;;
    --all)
      INSTALL_OPENCODE=true
      INSTALL_AGY=true
      FLAG_PASSED=true
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1"
      usage
      exit 1
      ;;
  esac
done

# 2. Interactive detection & checklist if no flag was provided
if [ "${FLAG_PASSED}" = false ]; then
  DETECTED_OPENCODE=false
  DETECTED_AGY=false

  if command -v opencode >/dev/null 2>&1 || [ -d "${HOME}/.config/opencode" ] || [ -d "${HOME}/.opencode" ]; then
    DETECTED_OPENCODE=true
  fi

  if command -v agy >/dev/null 2>&1 || [ -d "${HOME}/.gemini" ]; then
    DETECTED_AGY=true
  fi

  echo "========================================================"
  echo "  Agent HUD — Environment Detection"
  echo "========================================================"
  echo "  • OpenCode: $([ "${DETECTED_OPENCODE}" = true ] && echo "✓ Detected" || echo "✗ Not found")"
  echo "  • AGY (CLI): $([ "${DETECTED_AGY}" = true ] && echo "✓ Detected" || echo "✗ Not found")"
  echo "========================================================"
  echo ""

  echo "Select integrations to install:"
  echo "  1) All (OpenCode & AGY) (Recommended)"
  echo "  2) OpenCode only"
  echo "  3) AGY (Antigravity CLI) only"
  echo ""

  if [ -t 0 ]; then
    read -r -p "Enter choice [1-3] (default: 1): " CHOICE
  elif read -r -t 1 PIPED_CHOICE; then
    CHOICE="${PIPED_CHOICE}"
  else
    CHOICE="1"
  fi
  CHOICE="${CHOICE:-1}"

  case "${CHOICE}" in
    1)
      INSTALL_OPENCODE=true
      INSTALL_AGY=true
      ;;
    2)
      INSTALL_OPENCODE=true
      INSTALL_AGY=false
      ;;
    3)
      INSTALL_OPENCODE=false
      INSTALL_AGY=true
      ;;
    *)
      echo "Invalid selection: ${CHOICE}. Defaulting to all."
      INSTALL_OPENCODE=true
      INSTALL_AGY=true
      ;;
  esac
fi

echo ""
echo "==> Installation targets:"
echo "  • Agent HUD App:    Yes"
echo "  • OpenCode Plugin:  $([ "${INSTALL_OPENCODE}" = true ] && echo "Yes" || echo "Skip")"
echo "  • AGY Plugin:       $([ "${INSTALL_AGY}" = true ] && echo "Yes" || echo "Skip")"
echo ""

# 3. Check prerequisites
command -v swift >/dev/null 2>&1 || { echo "Error: swift compiler is required."; exit 1; }
command -v node >/dev/null 2>&1 || { echo "Error: node is required."; exit 1; }

# 4. Build Swift release binary
echo "==> Building AgentHUD Swift app..."
cd "${REPO_DIR}/macos/AgentHUD"
swift build -c release

BUILD_BIN="${REPO_DIR}/macos/AgentHUD/.build/release/AgentHUD"
if [ ! -f "${BUILD_BIN}" ]; then
  echo "Error: Swift release binary not found at ${BUILD_BIN}"
  exit 1
fi

# 5. Create Application Support socket directory (0700 permissions per plan §6)
APP_SUPPORT_DIR="${HOME}/Library/Application Support/AgentHUD"
mkdir -p "${APP_SUPPORT_DIR}"
chmod 0700 "${APP_SUPPORT_DIR}"

# 6. Install AgentHUD.app to ~/Applications/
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

# 7. Build and install OpenCode plugin adapter if requested
if [ "${INSTALL_OPENCODE}" = true ]; then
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
fi

# 8. Build and install AGY plugin adapter if requested
if [ "${INSTALL_AGY}" = true ]; then
  echo "==> Building and installing AGY plugin adapter..."
  cd "${REPO_DIR}/integrations/agy"
  npm run build

  AGY_PLUGIN_DIR="${HOME}/.gemini/config/plugins/agent-hud"
  mkdir -p "${AGY_PLUGIN_DIR}"
  cp -r "${REPO_DIR}/integrations/agy/dist" "${AGY_PLUGIN_DIR}/"
  cp "${REPO_DIR}/integrations/agy/hooks.json" "${AGY_PLUGIN_DIR}/"
  cp "${REPO_DIR}/integrations/agy/plugin.json" "${AGY_PLUGIN_DIR}/"
  cp "${REPO_DIR}/integrations/agy/mcp_config.json" "${AGY_PLUGIN_DIR}/"
  cp "${REPO_DIR}/integrations/agy/package.json" "${AGY_PLUGIN_DIR}/"

  GEMINI_MANIFEST="${HOME}/.gemini/config/import_manifest.json"
  if [ -f "${GEMINI_MANIFEST}" ]; then
    node -e '
      const fs = require("fs");
      const path = process.argv[1];
      try {
        const manifest = JSON.parse(fs.readFileSync(path, "utf8"));
        manifest.imports = manifest.imports || [];
        if (!manifest.imports.some(imp => imp.name === "agent-hud")) {
          manifest.imports.push({
            name: "agent-hud",
            source: "antigravity",
            importedAt: new Date().toISOString(),
            components: ["hooks", "mcp_servers"]
          });
          fs.writeFileSync(path, JSON.stringify(manifest, null, 2));
        }
      } catch {}
    ' "${GEMINI_MANIFEST}"
  fi

  if command -v agy >/dev/null 2>&1; then
    echo "==> Validating AGY plugin..."
    agy plugin validate "${AGY_PLUGIN_DIR}" || true
  fi
fi

# 9. Diagnostics & Verification Summary
echo ""
echo "========================================================"
echo "  Agent HUD Development Installation Complete!"
echo "========================================================"
echo "  • App location:    ${APP_BUNDLE}"
echo "  • Socket dir:      ${APP_SUPPORT_DIR}"
if [ "${INSTALL_OPENCODE}" = true ]; then
  echo "  • OpenCode plugin: ${HOME}/.config/opencode/plugins/agent-hud"
fi
if [ "${INSTALL_AGY}" = true ]; then
  echo "  • AGY plugin:      ${HOME}/.gemini/config/plugins/agent-hud"
fi
echo ""
echo "Note (macOS notifications):"
echo "  If notifications do not appear on local builds, enable"
echo "  notifications for Agent HUD in:"
echo "    System Settings → Notifications → Agent HUD"
echo "========================================================"
