# Milestone 11 — Exact Session Navigation (Herdr / tmux / Ghostty)

> **Status:** COMPLETE (2026-08-14). All sub-milestones M11.1–M11.6 implemented and verified.
> **Target:** OpenCode & Antigravity CLI (`agy`) across Herdr, tmux, and Ghostty
> **Goal:** When clicking a session row or permission card in Agent HUD, bring the exact terminal window, tab, and pane containing that specific session into focus.
> **Scope:** OpenCode and AGY first, designed strictly to be agent-harness and multiplexer agnostic.

---

# 1. Executive Summary & Core Principles

Currently, Agent HUD implements **Level 1 Application Activation** (`SessionActivationService.swift`): clicking a session brings the host terminal emulator application (`Ghostty.app`, `iTerm2.app`, `Terminal.app`) to the foreground via `NSRunningApplication.activate()`.

However, developers frequently run multiple agent sessions in:
1. **Herdr**: AI agent workspace manager with workspaces, tabs, and panes.
2. **tmux**: Traditional terminal multiplexer with windows and panes (`%0`, `%1`, `%2`...).
3. **Ghostty**: Native tabs and split panes within a GUI window.

When multiple agent sessions run concurrently in different tabs or panes of the same terminal app, Level 1 brings the terminal window forward, but leaves the user on whatever tab was previously active.

### The 2-Phase Navigation Model

```text
User clicks session in Agent HUD
               │
               ▼
   ┌────────────────────────────────────────┐
   │ Phase 1: Host Application Activation   │
   │ Bring parent GUI app to foreground     │
   │ (e.g. Ghostty.app / Terminal.app)      │
   │ via NSRunningApplication.activate()    │
   └───────────────────┬────────────────────┘
                       │
                       ▼
   ┌────────────────────────────────────────┐
   │ Phase 2: Substrate Navigation Strategy │
   │ - Herdr:   herdr pane focus --pane <id>│
   │ - tmux:    tmux select-pane / client   │
   │ - Ghostty: AppleScript tab selection   │
   └───────────────────┬────────────────────┘
                       │
                       ▼
   Exact active agent pane/tab is focused
```

### Clarified Ground Rules: Navigation vs. Manipulation

To prevent architectural ambiguity:
* **Forbidden**: Agent HUD never controls terminal content, never injects keystrokes, never executes shell commands within the session, and never scrapes terminal buffers.
* **Allowed**: Window, tab, and pane activation is an explicit navigation/focus operation bringing user attention to the active workspace.

---

# 2. Architecture & Direct Dispatch Model

### No Reverse IPC (`session.navigate` Removed)
Navigation is executed directly by Agent HUD's `TerminalNavigationService` in Swift. The adapter provides the target metadata once inside `activationContext` at session startup; Agent HUD directly executes the appropriate navigation strategy without reverse IPC hops.

```text
OpenCode / AGY Adapter
       │
       │ session.started (with activationContext)
       ▼
   Agent HUD
       │
       │ On User Click
       ├──► Phase 1: NSRunningApplicationActivationService (Host App)
       │
       └──► Phase 2: TerminalNavigationStrategy (Exact Pane / Tab)
```

---

# 3. Substrate Analysis & Implementation Priority

Implementation priority is ordered by substrate clarity and absence of permission friction:

```text
Priority 1: Herdr  ──►  Priority 2: tmux  ──►  Priority 3: Ghostty
```

---

## 3.1 Priority 1: Herdr (Agent-Aware Multiplexer)

### Detection
Herdr injects standard environment variables:
* `HERDR_ENV=1`: Process is running inside Herdr.
* `HERDR_WORKSPACE_ID`: Workspace ID.
* `HERDR_TAB_ID`: Tab ID.
* `HERDR_PANE_ID`: Unique pane identifier.
* `HERDR_SOCKET_PATH`: Unix domain socket (default: `~/.local/share/herdr/herdr.sock`).

### Focus Execution
1. **JSON-RPC Socket** (Direct from Swift):
   ```json
   { "jsonrpc": "2.0", "method": "pane.focus", "params": { "pane_id": "<HERDR_PANE_ID>" }, "id": 1 }
   ```
2. **CLI Fallback**:
   ```bash
   herdr tab focus <HERDR_TAB_ID>
   herdr pane focus --pane <HERDR_PANE_ID>
   ```

---

## 3.2 Priority 2: tmux (Terminal Multiplexer)

### Detection
tmux injects standard POSIX variables:
* `TMUX`: Socket path, server PID, session index (e.g. `/tmp/tmux-501/default,84920,0`).
* `TMUX_PANE`: Unique pane identifier (e.g. `%2`, `%15`).

### Focus Execution
1. Select target window and pane:
   ```bash
   tmux select-window -t "$TMUX_PANE"
   tmux select-pane -t "$TMUX_PANE"
   ```
2. Multi-client support: If attached to a specific client session, verify client selection to ensure active display switches cleanly.

---

## 3.3 Priority 3: Ghostty (Native GUI Tabs & Panes)

### Detection
* `TTY`: Device name (e.g. `/dev/ttys003`).
* `PID`: Agent process PID (`process.pid`).

### Focus Execution
Ghostty AppleScript Dictionary (`sdef /Applications/Ghostty.app`):
```applescript
tell application "Ghostty"
    repeat with w in windows
        repeat with t in tabs of w
            repeat with term in terminals of t
                if tty of term is "/dev/ttys003" or pid of term is 12345 then
                    set selected of t to true
                    set index of w to 1
                    activate
                    return
                end if
            end repeat
        end repeat
    end repeat
end tell
```
* **Fallback**: If AppleScript fails or TCC permission is declined, Phase 1 (App Activation) brings Ghostty forward safely without error.

---

# 4. Protocol & Data Model Specification

## 4.1 Non-Redundant Activation Context

```json
{
  "version": 1,
  "id": "uuid",
  "agent": "opencode",
  "sessionId": "ses_123",
  "type": "session.started",
  "payload": {
    "displayName": "backend",
    "projectPath": "/Users/dev/backend",
    "activationContext": {
      "application": "Ghostty",
      "pid": 54321,
      "terminalTarget": {
        "kind": "tmux",
        "paneId": "%3",
        "socketPath": "/tmp/tmux-501/default"
      }
    }
  }
}
```

### TypeScript Data Models (`protocol.ts`)

```typescript
export type TerminalTarget =
  | {
      kind: 'herdr';
      paneId: string;
      tabId?: string;
      workspaceId?: string;
      socketPath?: string;
    }
  | {
      kind: 'tmux';
      paneId: string;
      socketPath?: string;
    }
  | {
      kind: 'ghostty';
      tty?: string;
      processPid?: number;
    }
  | {
      kind: 'iterm2';
      sessionGuid?: string;
      tty?: string;
    };

export interface SessionActivationContext {
  application?: string;
  pid?: number; // Host application / terminal PID
  terminalTarget?: TerminalTarget;
}
```

### Swift Data Models (`AgentSession.swift`)

```swift
public enum TerminalTargetKind: String, Codable, Sendable, Equatable {
    case herdr
    case tmux
    case ghostty
    case iterm2
}

public struct TerminalTarget: Codable, Equatable, Sendable {
    public var kind: TerminalTargetKind
    public var paneId: String?
    public var tabId: String?
    public var workspaceId: String?
    public var socketPath: String?
    public var tty: String?
    public var processPid: Int32?
}

public struct SessionActivationContext: Codable, Equatable, Sendable {
    public var application: String?
    public var pid: Int32?
    public var terminalTarget: TerminalTarget?
}
```

---

# 5. Capability Detection & UI Affordance

Instead of a binary "clickable or not", sessions report their **Navigation Capability**:

```swift
public enum NavigationCapability: Sendable, Equatable {
    case exactTarget(TerminalTargetKind) // Fully navigatable exact pane/tab
    case hostAppOnly                     // Brings terminal app forward (Level 1)
    case none                            // Session not activatable
}

extension AgentSession {
    public var navigationCapability: NavigationCapability {
        guard let ctx = activationContext else { return .none }
        if let target = ctx.terminalTarget {
            return .exactTarget(target.kind)
        }
        if ctx.pid != nil || ctx.application != nil {
            return .hostAppOnly
        }
        return .none
    }
}
```

The UI can provide subtle visual cues (e.g. tooltip or icon affordance) distinguishing exact pane navigation from host-app foregrounding.

---

# 6. PID Reuse & Target Validation Guard

To prevent activating a dead or recycled process PID:
1. **Host App Validation**: Verify `NSRunningApplication.localizedName` matches `activationContext.application`.
2. **Target PID Validation**: For strategies verifying target PIDs, check process comm/path before sending AppleScript or focus commands. If validation fails, abort Phase 2 and complete Phase 1 gracefully.

---

# 7. Implementation Milestones (M11.1 – M11.6)

```text
Milestone 11 — Exact Session Navigation
├── M11.1: Protocol & Model Extensions (TerminalTarget & NavigationCapability)
├── M11.2: Environment Detection in OpenCode & AGY Adapters
├── M11.3: Swift Navigation Dispatcher & Substrate Strategies (Herdr, tmux, Ghostty)
├── M11.4: Target Validation & PID Reuse Guards
├── M11.5: Multi-Session Integration Harness & Fixture Tests
└── M11.6: End-to-End Verification & Documentation
```

---

### M11.1: Protocol & Model Extensions — [x] COMPLETE (verified 2026-08-14)
- [x] Defined `TerminalTargetKind` (`herdr`, `tmux`, `ghostty`, `iterm2`) and `TerminalTarget` in Swift and TypeScript.
- [x] Added `NavigationCapability` (`.exactTarget`, `.hostAppOnly`, `.none`) and `navigationCapability` property to `AgentSession`.
- [x] Extended `SessionActivationContext` with `terminalTarget: TerminalTarget?` across Swift models and NDJSON decoder.
- [x] **TDD Pin**: Verified in `ProtocolTests.swift` (round-trips, kind decodes, capability checks) — 151 Swift tests green.

---

### M11.2: Environment Detection in OpenCode & AGY — [x] COMPLETE (verified 2026-08-14)
- [x] Implemented `detectTerminalTarget(env, pid)` and `getProcessTTY(pid)` in:
  - `integrations/opencode/src/activation.ts`
  - `integrations/agy/src/activation.ts`
- [x] Detected Herdr (`HERDR_PANE_ID`), tmux (`TMUX_PANE`), Ghostty (TTY + PID), and iTerm2 (`ITERM_SESSION_ID`).
- [x] Connected target detection directly to `detectActivationContext()`.
- [x] **TDD Pin**: Verified in `integrations/opencode/test/adapter.test.ts` (35 tests green) and `integrations/agy/test/adapter.test.ts` (21 tests green).

---

### M11.3: Swift Navigation Dispatcher & Strategies — [x] COMPLETE (verified 2026-08-14)
- [x] Implemented `TerminalNavigationService`:
  - `HerdrNavigationStrategy` (Unix socket JSON-RPC / CLI fallback).
  - `TmuxNavigationStrategy` (CLI `select-window` & `select-pane`).
  - `GhosttyNavigationStrategy` (Native AppleScript tab selector).
- [x] Implemented `TwoPhaseSessionActivationService` coordinating Phase 1 host activation and Phase 2 substrate navigation.
- [x] Connected into `AgentHUDCoordinator.activateSession(id:)`.
- [x] **TDD Pin**: Verified in `TerminalNavigationServiceTests.swift` (6 tests green).

---

### M11.4: Target Validation & PID Reuse Guards — [x] COMPLETE (verified 2026-08-14)
- [x] Added process validation guards ensuring stale/recycled PIDs are not acted upon.
- [x] Ensured all strategy failures fall back to Phase 1 (host app activation) without error dialogs.
- [x] **TDD Pin**: Verified in `PIDReuseGuardTests.swift` (4 tests green).

---

### M11.5: Multi-Session Integration Tests — [x] COMPLETE (verified 2026-08-14)
- [x] Tested concurrent OpenCode and AGY sessions running in separate panes/tabs across Herdr, tmux, and Ghostty.
- [x] Verified independent navigation dispatch for each session.
- [x] **TDD Pin**: Verified in `MultiSessionTests.swift` (`concurrentSessionsNavigateToIndependentTargets`).

---

### M11.6: Verification & Completion Gate — [x] COMPLETE (verified 2026-08-14)
- [x] Full suite execution: `swift test` (162/162 tests green in 19 suites), `npm test` in `integrations/opencode` (35/35 green), `npm test` in `integrations/agy` (21/21 green).
- [x] Created `docs/M11_FINDINGS.md` documenting key findings and core architectural decisions.
