# M11 Findings — Exact Session Navigation (Herdr / tmux / Ghostty)

> **Date:** 2026-08-14
> **Target:** OpenCode & Antigravity CLI (`agy`) across Herdr, tmux, and Ghostty
> **Outcome:** **PASS — Full 2-Phase Exact Session Navigation Implemented & Verified**

---

## 1. Executive Summary

Milestone 11 extends Agent HUD's session activation from **Level 1 Application Activation** (bringing the terminal emulator to the foreground) to **Level 2 Exact Tab & Pane Navigation** (focusing the specific window, tab, and pane where OpenCode or AGY is actively running).

All sub-milestones (**M11.1 through M11.6**) have been implemented following strict TDD:
* **Swift Test Suite**: 162 tests passed / 0 failed (19 suites).
* **OpenCode Adapter Suite**: 35 tests passed / 0 failed (3 suites).
* **AGY Adapter Suite**: 21 tests passed / 0 failed (4 suites).

---

## 2. Core Architectural Decisions Taken

### Decision 1: Direct Swift Dispatch (No Reverse IPC)
* **Context**: The initial plan considered sending a `session.navigate` event over the socket back to the adapter, asking the adapter to run navigation commands locally.
* **Decision**: Eliminated reverse IPC in favor of direct dispatch inside Agent HUD via [`TerminalNavigationService`](file:///Users/ashishsubedi/workspace/agentHud/macos/AgentHUD/Sources/Activation/TerminalNavigationService.swift).
* **Rationale**:
  1. The adapter already passes complete target metadata (`HERDR_PANE_ID`, `TMUX_PANE`, socket paths, TTY, PID) in `session.started`.
  2. Direct dispatch in Swift eliminates asynchronous feedback loops, socket race conditions, and duplicate/competing navigation paths.
  3. Window/tab focus is an attention-shifting navigation action, keeping Agent HUD compliant with core safety invariants (never injecting shell commands into agent buffers).

### Decision 2: 2-Phase Activation Model & Host Tab Navigation
* **Context**: Navigating to an exact tab/pane when a terminal emulator hosts a multiplexer involves two distinct OS layers (e.g. Ghostty window/tab ➔ Herdr workspace/tab/pane).
* **Decision**: Implemented [`TwoPhaseSessionActivationService`](file:///Users/ashishsubedi/workspace/agentHud/macos/AgentHUD/Sources/Activation/TerminalNavigationService.swift#L205-L237):
  - **Phase 1 (Host App Level)**: `NSRunningApplication.activate(options: [.activateAllWindows])` brings the GUI window (Ghostty, iTerm2, Terminal.app) to the foreground.
  - **Phase 1.5 (Host Tab Level)**: If the host app is Ghostty, executes Ghostty AppleScript dictionary (`select tab t` & `activate window w`) with `osascript` fallback to select the exact Ghostty tab running the multiplexer or workspace.
  - **Phase 2 (Substrate Level)**: Dispatches to substrate-specific strategy:
    - **Herdr (Priority 1)**: Executes `herdr workspace focus <workspace_id>` and `herdr tab focus <tab_id>`.
    - **tmux (Priority 2)**: Executes `tmux select-window` & `tmux select-pane` targeting `$TMUX_PANE`.
    - **Ghostty (Priority 3)**: Selects the specific native Ghostty tab matching the session's TTY / PID.
* **Rationale**: Guarantees nested navigation: switching both the host emulator tab and the multiplexer pane/tab seamlessly.

### Decision 3: Non-Redundant Model Hierarchy & Capability Detection
* **Context**: Avoid storing duplicate PIDs and differentiate between exact navigation vs host app activation.
* **Decision**:
  - `SessionActivationContext` holds `application`, `pid` (Host App PID), and `terminalTarget: TerminalTarget?` (Substrate Target).
  - Added `session.navigationCapability`:
    - `.exactTarget(TerminalTargetKind)`
    - `.hostAppOnly`
    - `.none`

### Decision 4: PID Reuse & Stale Target Validation Guards
* **Context**: Process PIDs can be recycled after an agent terminates.
* **Decision**: Host app activation validates that `NSRunningApplication.localizedName` matches `context.application` before activating. Substrate strategies verify target liveness and log warnings on failure without throwing or interrupting the user.

### Decision 5: Direct TTY Identity Projection & "Never Guess" Principle
* **Context**: When multiple OpenCode/AGY sessions run in the exact same directory and branch across plain Ghostty tabs, project metadata is identical and OpenCode's TUI screen buffer captures standard stdout.
* **Decision**: 
  - Both OpenCode and AGY adapters open the discovered `/dev/ttys00X` device file directly via `fs.openSync` and write an ANSI OSC 0 title sequence (`\x1b]0;${agent} [${shortId}]\x07`).
  - Swift's `GhosttyNavigationStrategy` also projects this tag via direct `FileHandle` write during activation.
  - Ghostty tab search implements a strict 3-pass strategy:
    1. Exact Session ID tag (`[8f3a21]`)
    2. Single distinct agent title (`OpenCode`, `AGY`, `herdr`)
    3. Working directory fallback
  - **"Never Guess" Rule**: If no exact match is proven, Agent HUD brings the Ghostty window forward and stops without guessing a random tab.

---

## 3. Substrate Implementation Matrix

| Substrate | Identification Method | Focus Strategy | Permission Required | Fallback Path |
| :--- | :--- | :--- | :--- | :--- |
| **Herdr** | `$HERDR_PANE_ID`, `$HERDR_TAB_ID`, `$HERDR_WORKSPACE_ID` | `herdr workspace focus <ws>` + `herdr tab focus <tab>` | **None** | Phase 1 Host App Foreground |
| **tmux** | `$TMUX_PANE`, `$TMUX` socket path | `tmux select-window -t <pane>` + `tmux select-pane -t <pane>` | **None** | Phase 1 Host App Foreground |
| **Ghostty (Host Tab)** | Tab name / working directory | AppleScript `select tab t` & `activate window w` | **macOS Automation (TCC)** | Phase 1 Host App Foreground |
| **Ghostty (Direct)** | `TTY` (`/dev/ttys00X`) & process PID | Native AppleScript (`select tab t`) | **macOS Automation (TCC)** | Phase 1 Host App Foreground |
| **iTerm2** | `$ITERM_SESSION_ID` & TTY | Target descriptor for AppleScript / API strategy | **macOS Automation (TCC)** | Phase 1 Host App Foreground |

---

## 4. Test Catalog & Verification Summary

### Swift Core (`macos/AgentHUD/Tests/AgentHUDTests/`)
- [`ProtocolTests.swift`](file:///Users/ashishsubedi/workspace/agentHud/macos/AgentHUD/Tests/AgentHUDTests/ProtocolTests.swift): Wire format encoding/decoding of all `TerminalTarget` kinds and capability assertions.
- [`TerminalNavigationServiceTests.swift`](file:///Users/ashishsubedi/workspace/agentHud/macos/AgentHUD/Tests/AgentHUDTests/TerminalNavigationServiceTests.swift): Isolated unit tests for Herdr socket/CLI, tmux commands, Ghostty AppleScript, and 2-phase execution.
- [`PIDReuseGuardTests.swift`](file:///Users/ashishsubedi/workspace/agentHud/macos/AgentHUD/Tests/AgentHUDTests/PIDReuseGuardTests.swift): Verifies that recycled/mismatched PIDs are rejected and stale target panes fall back gracefully.
- [`MultiSessionTests.swift`](file:///Users/ashishsubedi/workspace/agentHud/macos/AgentHUD/Tests/AgentHUDTests/MultiSessionTests.swift): Concurrent end-to-end integration test verifying independent navigation to Herdr, tmux, and Ghostty targets across multiple live sessions.

### OpenCode Adapter (`integrations/opencode/test/`)
- [`adapter.test.ts`](file:///Users/ashishsubedi/workspace/agentHud/integrations/opencode/test/adapter.test.ts): Unit tests verifying `detectTerminalTarget()` across Herdr, tmux, Ghostty, and iTerm2 environments and context bundling.

### AGY Adapter (`integrations/agy/test/`)
- [`adapter.test.ts`](file:///Users/ashishsubedi/workspace/agentHud/integrations/agy/test/adapter.test.ts): Unit tests verifying target detection for AGY daemon and hook scripts.
