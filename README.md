# 🛡️ Agent HUD

**Native macOS Menu Bar HUD & Permission Gateway for Autonomous AI Coding Agents**

[![CI](https://github.com/ashishsubedi/agentHud/actions/workflows/ci.yml/badge.svg)](https://github.com/ashishsubedi/agentHud/actions/workflows/ci.yml)
[![macOS](https://img.shields.io/badge/macOS-13.0+-blue?logo=apple&style=flat-square)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.0+-orange?logo=swift&style=flat-square)](https://www.swift.org/)
[![License](https://img.shields.io/badge/license-MIT-green?style=flat-square)](LICENSE)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-success?style=flat-square)](#architecture)

Agent HUD is a lightweight, high-performance native macOS menu bar app that observes your AI coding agents in real time. It gives you a clean, non-intrusive UI to monitor active agent sessions, review and approve dangerous tool permissions (such as file modifications and shell commands), answer interactive clarification questions, and navigate directly to the agent's exact terminal tab with a single click.

---

<p align="center">
  <img src="assets/preview.jpg" alt="Agent HUD Preview" width="760" />
</p>

---

## ✨ Features

- **⚡ Zero External Dependencies**: Built entirely with Swift standard library, AppKit, and SwiftUI on macOS; pure TypeScript standard library for agent adapters.
- **🛡️ Native Permission Gate**: Approve, deny, or configure "always allow" policies for dangerous tool calls and terminal commands with a clean native UI.
- **💬 Interactive Question Prompts**: Answer multi-choice and free-text clarification questions asked by agents directly from the HUD or native macOS notifications.
- **🎯 1-Click Terminal Navigation**: Click any active session or permission request card to jump directly to its exact workspace, tab, and pane.
- **🪟 Resizable Floating Window & Dynamic Scaling**: Pin the HUD as a floating utility window above your workspace and resize it freely—typography and layout fluidly scale with the window.
- **🔒 Privacy & Local-First**: 100% in-memory volatile state. Zero databases, zero telemetry, zero analytics, and zero external network calls.
- **🔔 Actionable System Notifications**: Review permissions and answer agent questions directly from native macOS notification banners without context-switching.

---

## 🖥️ Terminal & Multiplexer Support

Agent HUD integrates with your terminal setup to bring the right agent session into focus automatically:

- **[Ghostty](https://ghostty.org/) (Recommended)**: Best-in-class experience on macOS. Agent HUD uses direct PTY tagging and native AppleScript to navigate to the exact tab and window seamlessly.
- **[Herdr](https://herdr.dev/)**: Full support for multi-workspace and multi-tab project environments (`herdr workspace focus` & `herdr tab focus`).
- **[tmux](https://github.com/tmux/tmux)**: Automatically selects and focuses the target tmux window and pane (`tmux select-window` & `tmux select-pane`).
- **iTerm2 & Apple Terminal**: Native tab matching and window foregrounding.

---

## 🤖 Supported Agents & Integrations

| Agent | Integration Path | Features Supported |
| :--- | :--- | :--- |
| **OpenCode** | Official Plugin Adapter (`@agent-hud/opencode-adapter`) | Session tracking, permission interception via HTTP reply API, interactive questions, git branch tracking, direct TTY tagging |
| **Antigravity CLI (`agy`)** | Native `PreToolUse` Hook & Session Daemon (`@agent-hud/agy-adapter`) | Real-time command approval, session status tracking, tool detail inspection, direct TTY tagging |

---

## 🚀 Quick Start

### 1. Automated Installation

Run the provided setup script to build the Swift app and configure your agent integrations:

```bash
# Clone the repository
git clone https://github.com/ashishsubedi/agentHud.git
cd agentHud

# Install Agent HUD and all integrations (OpenCode & AGY)
./scripts/dev-install.sh --all
```

Or install specific integrations:
```bash
./scripts/dev-install.sh --opencode   # OpenCode only
./scripts/dev-install.sh --agy        # Antigravity CLI only
```

---

### 2. Manual Installation & Build

#### Build & Run the macOS Menu Bar App
```bash
cd macos/AgentHUD

# Build the app binary
swift build -c release

# Launch Agent HUD
swift run AgentHUD
```

#### Install OpenCode Plugin
```bash
cd integrations/opencode
npm install
npm run build

# Link or copy to OpenCode plugin directory
mkdir -p ~/.config/opencode/plugins/agent-hud
cp -r dist package.json ~/.config/opencode/plugins/agent-hud/
```

#### Install Antigravity CLI (`agy`) Hook
```bash
cd integrations/agy
npm install
npm run build

# Register hook in Antigravity configuration (~/.gemini/config/hooks.json)
```

---

## 🏛️ Architecture

Agent HUD follows a clean, decoupled client-server architecture over Unix Domain Sockets:

```text
┌─────────────────────────────────────────────────────────┐
│                    Terminal Substrates                  │
│       Ghostty (Recommended) • Herdr • tmux • iTerm2     │
└──────────────────────────┬──────────────────────────────┘
                           │
             ┌─────────────┴─────────────┐
             ▼                           ▼
     ┌──────────────┐            ┌──────────────┐
     │   OpenCode   │            │   AGY CLI    │
     │  (TS Plugin) │            │ (Hook/Daemon)│
     └───────┬──────┘            └───────┬──────┘
             │                           │
             │   Unix Domain Socket      │
             │   (NDJSON Wire Protocol)  │
             └─────────────┬─────────────┘
                           │
                           ▼
     ┌──────────────────────────────────────────┐
     │             Agent HUD (macOS)            │
     │      • POSIX Socket Server               │
     │      • In-Memory Session Store           │
     │      • SwiftUI MenuBarExtra UI           │
     │      • Substrate Navigation Engine       │
     └──────────────────────────────────────────┘
```

---

## 🧪 Testing & Verification

All components maintain strict unit and integration test coverage:

```bash
# Run Swift Core test suite (165 tests across 19 suites)
cd macos/AgentHUD
swift test

# Run OpenCode Adapter tests (37 tests)
cd integrations/opencode
npm test

# Run AGY Adapter tests (23 tests)
cd integrations/agy
npm test
```

---

## 🤝 Contributing

Contributions are welcome! Whether you are adding support for a new AI agent, improving terminal substrate navigation, or polishing the macOS UI, we'd love your help.

### Ground Rules
1. **Zero Third-Party Dependencies**: The Swift application and TypeScript adapters use only the standard library and native OS APIs.
2. **Test-Driven Development (TDD)**: Every feature or bug fix must be accompanied by comprehensive tests. Run the full test suite before submitting a pull request.
3. **Agent-Agnostic Swift Core**: Agent-specific logic belongs in `integrations/`, keeping the Swift macOS app modular and lightweight.

### Development Workflow
1. Fork the repository and create a feature branch:
   ```bash
   git checkout -b feat/your-feature-name
   ```
2. Write tests and implement your changes.
3. Ensure all tests pass:
   ```bash
   (cd macos/AgentHUD && swift test)
   (cd integrations/opencode && npm test)
   (cd integrations/agy && npm test)
   ```
4. Commit using conventional commit format (`feat: ...`, `fix: ...`, `docs: ...`) and open a Pull Request!

---

## 📄 License

This project is licensed under the MIT License — see the [LICENSE](LICENSE) file for details.
