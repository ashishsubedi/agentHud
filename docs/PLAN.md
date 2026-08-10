# Agent HUD — V1 Implementation Plan

## Research Findings

Before detailing the plan, here are the verified technical facts that inform every
design decision. These come from inspecting the current OpenCode plugin SDK,
Apple documentation, and developer forums.

### OpenCode Plugin System

| Fact | Detail |
|:-----|:-------|
| SDK package | `@opencode-ai/plugin` |
| Runtime | In-process inside OpenCode's Bun runtime — no separate process |
| Persistent connections | Fully supported — plugin can open and hold a Unix socket client for the lifetime of the OpenCode session |
| Plugin locations | `.opencode/plugins/` (project) or `~/.config/opencode/plugins/` (global) |
| Config registration | `opencode.json` → `"plugins": [...]` |
| Context fields | `client`, `project`, `directory`, `worktree`, `$` |

### OpenCode Permission System

| Fact | Detail |
|:-----|:-------|
| `permission.asked` event | Fires on the event bus when a permission prompt is created — observe-only |
| `permission.replied` event | Fires when the user responds — observe-only |
| `permission.ask` hook | **Defined in SDK types but NOT wired** — core engine bypasses it (GitHub Issue #7006) |
| Permission timeout | **None** — pending permissions hang indefinitely until resolved or session terminates |
| `permission.asked` payload | `{ id, sessionID, permission, patterns, metadata: { tool, command } }` |
| `permission.replied` payload | `{ id, sessionID, reply }` where reply is `"allow" | "deny" | "always" | "reject"` |

**The `permission.ask` interceptor hook is not functional in the current OpenCode release.**
The core permission engine constructs an unresolved Promise and emits a bus event
directly to the TUI — it never calls the plugin hook.
Milestone 0 must determine whether this hook can be made functional (upstream PR,
fork patch, or alternative mechanism) before any Swift code is written.
If it cannot, the project premise must be revised.

### macOS: Unix Domain Sockets

| Fact | Detail |
|:-----|:-------|
| Network.framework (`NWListener`) | Does **not** support Unix domain sockets — no `NWEndpoint.unix()` exists |
| `NWEndpoint` cases | `hostPort`, `service`, `url`, `opaque` only |
| POSIX/BSD sockets | Full support — `socket(AF_UNIX, SOCK_STREAM, 0)`, `bind`, `listen`, `accept` |
| SwiftNIO | Full support via `NIOPosix` — `.bind(unixDomainSocketPath:)` |
| Apple DTS guidance | "Use POSIX sockets or SwiftNIO for AF_UNIX" |

### macOS: Notifications

| Fact | Detail |
|:-----|:-------|
| `UNNotificationAction` | Approve/Deny buttons work on macOS |
| Menu bar app callbacks | `LSUIElement` apps fully receive `didReceive response:` callbacks |
| Alert vs Banner style | User-controlled only — app cannot force Alert style |
| Notifications disabled | `add(request)` silently succeeds but notification is suppressed — detectable via `authorizationStatus == .denied` |
| App terminated | macOS relaunches the app to deliver action callbacks |
| Async/await | Native on macOS 14+ |

---

## 1. Project Goal

Build a native macOS menu bar application called **Agent HUD** that displays
permission requests from CLI coding agents and relays the user's Approve/Deny
decision back.

For V1, support **OpenCode only**.

The user's workflow is unchanged:

```
Ghostty
├── OpenCode session 1
├── OpenCode session 2
└── OpenCode session 3
```

Agent HUD must NOT launch, wrap, or replace OpenCode.

```
OpenCode
    │
    │ OpenCode Plugin (in-process)
    │
    │ Unix domain socket
    ▼
Agent HUD.app
    │
    ├── Menu Bar HUD (primary permission UI)
    └── macOS Notification (secondary alert)
```

The first feature:

> When OpenCode requests permission, Agent HUD shows a macOS notification
> with Approve/Deny. The user's decision is sent back to OpenCode.
> If notifications are unavailable, the MenuBarExtra popover is the
> mandatory fallback — permissions must always be actionable.

---

## 2. Core Design Principles

### Principle 1 — Agent HUD is optional

If Agent HUD is not running:

* OpenCode continues working normally — the TUI permission prompt appears.
* The plugin must never block OpenCode.
* IPC failures must fail gracefully and silently.

### Principle 2 — Never control the terminal

Do NOT:

* inject keystrokes into Ghostty
* scrape terminal output
* use AppleScript to control Ghostty
* launch OpenCode through Agent HUD

### Principle 3 — Agent-agnostic core

The Swift app must not contain OpenCode-specific types. All OpenCode-specific
logic lives in the TypeScript adapter. The Swift app receives generic protocol
messages.

Future adapters: Codex, Claude Code, Agy, Pi — deferred to post-V1.

---

## 3. Repository Structure

```
agent-hud/
│
├── README.md
├── Makefile
│
├── macos/
│   └── AgentHUD/
│       ├── Package.swift
│       │
│       ├── Sources/
│       │   ├── App/
│       │   │   ├── AgentHUDApp.swift
│       │   │   └── AppDelegate.swift
│       │   │
│       │   ├── Models/
│       │   │   ├── AgentSession.swift
│       │   │   ├── AgentEvent.swift
│       │   │   └── PermissionRequest.swift
│       │   │
│       │   ├── IPC/
│       │   │   ├── SocketServer.swift
│       │   │   ├── IPCMessage.swift
│       │   │   └── IPCConnection.swift
│       │   │
│       │   ├── State/
│       │   │   └── SessionStore.swift
│       │   │
│       │   ├── Notifications/
│       │   │   └── NotificationManager.swift
│       │   │
│       │   ├── UI/
│       │   │   ├── HUDView.swift
│       │   │   ├── SessionListView.swift
│       │   │   ├── PermissionView.swift
│       │   │   └── SettingsView.swift
│       │   │
│       │   └── Coordinator/
│       │       └── AgentHUDCoordinator.swift
│       │
│       └── Tests/
│
├── integrations/
│   └── opencode/
│       ├── package.json
│       ├── tsconfig.json
│       └── src/
│           ├── index.ts
│           ├── protocol.ts
│           └── client.ts
│
├── protocol/
│   └── README.md
│
└── scripts/
    ├── dev-install.sh
    └── fake-agent.ts
```

Notes:

* Use `Package.swift` (Swift Package Manager) instead of `.xcodeproj` — text file that merges cleanly in Git.
* LICENSE and CONTRIBUTING.md are added at publish time, not during development.

---

## 4. Technology Choices

### macOS Application

* Swift, SwiftUI, AppKit where necessary
* macOS 14+ (Sonoma) minimum
* `MenuBarExtra` for the HUD
* `UserNotifications` for notifications
* POSIX/BSD sockets for Unix domain socket server (see §7)
* Swift Concurrency (`async/await`, actors)
* `os.Logger` for all logging (see §14)
* **Non-sandboxed** (see §4.1)
* No third-party dependencies for V1

### Sandbox Decision

Agent HUD must be **non-sandboxed**.

Rationale:

* A sandboxed app re-homes `~/Library/Application Support/` into a
  container (`~/Library/Containers/<bundle-id>/Data/Library/Application Support/`).
  The socket path changes unpredictably and external processes (the OpenCode plugin)
  cannot locate or connect to it without knowing the container path.
* Non-sandboxed is standard for menu bar utilities that perform local IPC.
* This decision is made at M1, not deferred.

### OpenCode Integration

* TypeScript
* `@opencode-ai/plugin` SDK
* Runs in-process inside OpenCode's Bun runtime
* Maintains a persistent Unix socket client connection to Agent HUD

---

## 5. Protocol

### Message Envelope

Every message over the socket:

```json
{
  "version": 1,
  "id": "uuid",
  "type": "<message-type>",
  "timestamp": "ISO-8601",
  "agent": "opencode",
  "sessionId": "session-id",
  "payload": {}
}
```

### V1 Message Types

Six types only. Everything else is deferred.

| Type | Direction | Purpose |
|:-----|:----------|:--------|
| `session.started` | plugin → HUD | New session connected |
| `session.updated` | plugin → HUD | Status change, current tool, activity |
| `session.ended` | plugin → HUD | Session terminated |
| `permission.requested` | plugin → HUD | Permission needs user decision |
| `permission.resolve` | HUD → plugin | User's Approve/Deny decision |
| `ack` | HUD → plugin | Acknowledgement of received message |

Cut from the original plan and deferred:

* `subagent.*` — deferred with subagent UI
* `tool.started` / `tool.completed` — fold tool info into `session.updated` payload
* `error` — use `ack` with `success: false`
* `heartbeat` — use socket-level connection state instead

### Handshake

On connection, the plugin sends a `hello` message:

```json
{
  "type": "hello",
  "version": 1,
  "agent": "opencode",
  "agentVersion": "1.2.3",
  "clientId": "uuid",
  "pid": 12345
}
```

The server responds:

```json
{
  "type": "hello.ack",
  "version": 1,
  "serverVersion": "0.1.0"
}
```

If the versions are incompatible, the server sends an error and closes the
connection.

### ACK Envelope

```json
{
  "version": 1,
  "type": "ack",
  "messageId": "original-message-id",
  "success": true
}
```

On validation failure:

```json
{
  "version": 1,
  "type": "ack",
  "messageId": "original-message-id",
  "success": false,
  "error": "unknown permission ID"
}
```

### Framing

Newline-delimited JSON. Each message is serialized as a single line (no
pretty-printing). `\n` is the delimiter.

Both sides must serialize without embedded newlines. This is sufficient for V1
since we control both endpoints.

The protocol is documented in `protocol/README.md`.

---

## 6. Permission Request Protocol

### Request

```json
{
  "version": 1,
  "id": "request-uuid",
  "type": "permission.requested",
  "timestamp": "2026-08-11T00:00:00Z",
  "agent": "opencode",
  "sessionId": "abc123",
  "payload": {
    "permissionId": "per_123456",
    "tool": "bash",
    "description": "OpenCode wants to execute a command.",
    "command": "rm -rf node_modules",
    "workingDirectory": "/Users/example/project"
  }
}
```

The `tool` field supports: `bash`, `edit`, `read`, `task`, `webfetch`,
`websearch`, and any future/custom permission type. The UI displays whatever
fields are present.

### Response

```json
{
  "version": 1,
  "id": "decision-uuid",
  "type": "permission.resolve",
  "timestamp": "2026-08-11T00:00:01Z",
  "sessionId": "abc123",
  "payload": {
    "permissionId": "per_123456",
    "decision": "approve"
  }
}
```

`decision` is `"approve"` or `"deny"`.

---

## 7. IPC — Unix Domain Socket

### Socket Path

```
~/Library/Application Support/AgentHUD/agent-hud.sock
```

Create the parent directory if necessary. Set `0700` permissions on the
directory.

### Implementation: POSIX/BSD Sockets

Network.framework (`NWListener`) does not support Unix domain sockets.
There is no `NWEndpoint.unix()` API.

Use POSIX/BSD socket calls wrapped in Swift Concurrency:

```
socket(AF_UNIX, SOCK_STREAM, 0)
bind()
listen()
accept()    → wrap with DispatchSource.makeReadSource or AsyncStream
read/write  → wrap with DispatchSource or async helpers
```

This adds zero dependencies. The IPC volume is low (a few JSON messages per
minute) — there is no need for SwiftNIO's throughput optimizations.

Wrap the accept loop and per-connection read loops in Swift `Task`s using
`withCheckedContinuation` over `DispatchSource` read events, or use a simple
`DispatchSource.makeReadSource` callback bridge to `AsyncStream`.

### Connection Lifecycle (Server — Swift)

1. Create `~/Library/Application Support/AgentHUD/` with `0700` permissions.
2. Remove stale socket file if it exists (check with `flock` or PID file).
3. Create `AF_UNIX` / `SOCK_STREAM` socket.
4. `bind()` to socket path.
5. `listen()` with reasonable backlog.
6. Accept connections in a `Task` loop.
7. Per connection: read newline-delimited JSON in a loop.
8. Validate message schema.
9. Dispatch to `SessionStore`.
10. Send `ack`.

### Connection Lifecycle (Client — TypeScript Plugin)

1. On plugin init, connect to `agent-hud.sock`.
2. If connection fails, OpenCode continues normally (HUD is optional).
3. On disconnect, attempt reconnection with exponential backoff: 1s, 2s, 4s, 8s, 16s, cap at 30s. Add jitter (±20%).
4. During disconnection:
   * Drop status update events (non-critical).
   * Queue `permission.requested` messages for up to 5 seconds.
   * If socket doesn't reconnect within 5s, discard and let OpenCode's
     TUI handle the permission prompt normally.
5. On `session.ended` or OpenCode exit, close the socket.

---

## 8. OpenCode Adapter

The plugin is a thin adapter:

```
OpenCode Event Bus
      │
      │ permission.asked / permission.replied / session events
      ▼
Plugin (in-process TypeScript)
      │
      │ Translates to Agent HUD protocol
      ▼
Unix Socket Client
      │
      ▼
Agent HUD
```

The plugin:

* Connects to Agent HUD's Unix socket on init.
* Subscribes to the OpenCode event bus via the `event` hook.
* On `permission.asked`: sends `permission.requested` to Agent HUD.
* Listens for `permission.resolve` from Agent HUD.
* Maps the HUD decision back to OpenCode's permission system.
* Sends `session.started` on plugin init, `session.ended` on close.
* Sends `session.updated` on relevant status changes.
* Never blocks OpenCode — all socket I/O is async with timeouts.
* Never stores long-term state — it is a stateless adapter.

### Critical: Mapping HUD Decisions Back to OpenCode

The plugin must only intercept OpenCode's "ask"-tier permissions — permissions
where OpenCode's own config evaluates to `"ask"` (prompt the user). Permissions
configured as `"allow"` or `"deny"` in `opencode.json` stay OpenCode-side and
are never sent to Agent HUD.

The `permission.asked` event exposes the permission `id`. The plugin must
use this ID to resolve the pending permission via OpenCode's internal API.

M0 must verify the exact mechanism for programmatically resolving a pending
permission. Options to investigate:

1. **`permission.ask` hook** — if it can be wired (upstream PR or patch).
2. **`client` SDK** — does `client.permission.reply(id, "allow")` exist?
3. **Event bus injection** — can the plugin emit a synthetic `permission.replied`
   event that the core engine accepts?
4. **Direct Promise resolution** — if the plugin can access the pending Promise
   by ID in `PermissionNext`'s internal state.

If none of these work, the project needs an upstream contribution to OpenCode
or a fork patch.

---

## 9. Approval Flow

```
OpenCode
   │
   │ permission.asked (event bus)
   ▼
Plugin
   │
   │ permission.requested (Unix socket)
   ▼
Agent HUD
   │
   ├── Update SessionStore (permission → pending)
   │
   ├── Update MenuBarExtra icon → attention state
   │
   ├── Update HUD popover (if open) → show inline Approve/Deny
   │
   └── macOS notification (if authorized)
           │
           ├── Approve button
           └── Deny button
```

### Two Permission UI Paths

**Path A — Notification (secondary alert):**

The notification fires if `authorizationStatus == .authorized`. If the user
clicks Approve/Deny on the notification, the callback fires even if the HUD
window is closed or the app is in the background.

**Path B — MenuBarExtra popover (mandatory fallback):**

If notifications are denied, disabled, or set to Banner style (auto-dismiss),
the user may never see the notification. The MenuBarExtra popover **must**
always show pending permissions with inline Approve/Deny buttons.

The popover is not optional. It is the primary permission UI.
Notifications are a convenience alert to draw attention.

### On first launch

1. Request notification authorization.
2. Check `authorizationStatus`.
3. If `.denied`, show a one-time prompt in the HUD suggesting the user
   enable notifications in System Settings. Do not nag repeatedly.
4. Always proceed — the HUD popover works regardless.

---

## 10. Permission State Machine

Permission requests are security-sensitive. Race conditions must be handled.

### States

```
pending → approved
pending → denied
pending → expired
pending → cancelled
```

No other transitions. A resolved permission cannot be re-resolved.

### Race Conditions

| Scenario | Behavior |
|:---------|:---------|
| User approves after session terminated | Check state → already `expired` → do nothing, optionally notify user |
| User approves after plugin disconnected | Check state → socket gone → mark `expired` → do nothing |
| Duplicate `permission.requested` (same ID) | Deduplicate by `permissionId` — ignore second |
| User approves from both notification AND popover | First resolution wins, second is no-op |
| OpenCode exits with pending permission | Plugin sends `session.ended` → all pending permissions for that session → `cancelled` |
| Socket drops with pending permission | Connection cleanup → mark pending permissions for that connection → `expired` |

### Expiry

OpenCode has **no built-in permission timeout** — permissions hang indefinitely
until resolved or the session terminates. Agent HUD's expiry semantics are
therefore driven by:

1. **Session termination** (`session.ended`) → cancel all pending.
2. **Socket disconnection** → expire all pending for that connection.
3. **No time-based expiry in V1** — since OpenCode itself doesn't time out,
   neither does the HUD. This can be revisited if agents with timeouts are
   added later.

---

## 11. Agent State Model

### Session Status — 4 values

```swift
enum AgentStatus: String, Codable {
    case working
    case idle
    case waitingForPermission
    case error
}
```

Cut from original:

* `starting` — noise; a session that has sent `session.started` is either
  `idle` or `working`.
* `disconnected` — this is socket connection state, not agent state. Tracked
  separately on the connection object.

### Session Model

```swift
struct AgentSession: Identifiable {
    let id: String
    let agent: String            // "opencode", future: "codex", "claude", etc.
    let projectPath: String?
    var displayName: String      // derived from directory basename
    var status: AgentStatus
    var startedAt: Date
    var lastActivityAt: Date
    var currentTool: String?     // from session.updated payload
}
```

### Subagents — Deferred

The data model does not include subagent/parent relationships in V1.
When the subagent tree UI is built, add a `parentId: String?` field and
the corresponding protocol messages.

---

## 12. Menu Bar HUD

Use SwiftUI `MenuBarExtra` with `.window` style.

### Icon States

| State | Icon | Meaning |
|:------|:-----|:--------|
| No sessions | Dim/outline icon | Nothing connected |
| All idle | Normal icon | Sessions connected, nothing happening |
| Working | Normal icon | At least one session is working |
| Attention | Highlighted/badged icon | Permission request pending |

### Popover Content

```
┌─────────────────────────────────────┐
│ Agent HUD                       ⚙  │
├─────────────────────────────────────┤
│                                     │
│ ● OpenCode · my-api · Working       │
│                                     │
│ ● OpenCode · frontend · Idle        │
│                                     │
│ ⚠ OpenCode · backend               │
│   Permission required               │
│   bash: npm install                  │
│   /Users/me/backend                  │
│                                     │
│   [ Deny ]              [ Approve ] │
│                                     │
└─────────────────────────────────────┘
```

Inline Approve/Deny buttons in the popover are **mandatory**, not optional.
This is the primary permission UI.

If `MenuBarExtra` `.window` style becomes too constrained (focus-loss
dismissal, sizing), fall back to an `NSPanel` toggled by the menu bar icon.

---

## 13. Notification System

### Setup

```swift
// On app launch
let center = UNUserNotificationCenter.current()
center.delegate = NotificationManager.shared

// Register category
let approve = UNNotificationAction(identifier: "approve", title: "Approve", options: [])
let deny = UNNotificationAction(identifier: "deny", title: "Deny", options: [.destructive])
let category = UNNotificationCategory(
    identifier: "PERMISSION",
    actions: [deny, approve],
    intentIdentifiers: [],
    options: [.customDismissAction]
)
center.setNotificationCategories([category])
```

### Notification Content

```
Title:   OpenCode · my-project
Body:    bash: rm -rf node_modules
         /Users/me/project

Actions: [ Deny ] [ Approve ]
```

Use the `permissionId` as the notification request identifier for
deduplication and later removal.

### Action Handling

`NotificationManager` implements `UNUserNotificationCenterDelegate`.
On `didReceive response:`:

1. Extract `permissionId` from the notification identifier.
2. Look up permission in `SessionStore`.
3. If still `pending`, resolve it and send `permission.resolve` over socket.
4. If expired/cancelled, do nothing.

This works even if the HUD popover is closed or the app is not the
active application.

### When Notifications Are Unavailable

If `authorizationStatus == .denied`:

* The menu bar icon attention state and popover are the only
  permission UI. This is acceptable.
* On first detection, show a non-blocking note in the popover
  suggesting the user enable notifications.

---

## 14. Logging

Use `os.Logger` exclusively. No custom log files.

```swift
extension Logger {
    static let ipc = Logger(subsystem: "com.agenthud.app", category: "IPC")
    static let state = Logger(subsystem: "com.agenthud.app", category: "State")
    static let notification = Logger(subsystem: "com.agenthud.app", category: "Notification")
}
```

Example output (visible in Console.app):

```
[IPC] Client connected (pid: 12345)
[IPC] Received permission.requested per_abc123
[State] Permission per_abc123 → pending
[Notification] Delivered per_abc123
[Notification] User selected approve
[IPC] Sent permission.resolve per_abc123
```

`~/Library/Application Support/AgentHUD/` is for configuration only — no
log files written there.

Never log sensitive command contents at default log level. Use `.debug`
level for command payloads, which is only visible when explicitly enabled
in Console.app.

---

## 15. Persistence

No database. In-memory state only.

`~/Library/Application Support/AgentHUD/` stores:

* `agent-hud.sock` — the Unix socket
* Optional: `config.json` — user preferences (future)

Do not persist events, sessions, or permission history.

---

## 16. Security

* IPC server listens only on a Unix domain socket.
* Socket directory has `0700` permissions.
* Validate all message schemas before processing.
* Validate permission IDs before resolving.
* Never resolve the same permission twice.
* Agent HUD **never** executes commands. It only relays decisions.
* The agent itself remains responsible for executing the command.

---

## 17. Failure Scenarios

| Scenario | Expected Behavior |
|:---------|:------------------|
| HUD not running | OpenCode works normally — TUI prompts for permissions |
| HUD crashes | OpenCode continues — plugin reconnects on backoff |
| Plugin crashes | OpenCode continues normally |
| Socket unavailable | Plugin reconnects with exponential backoff (cap 30s) |
| User closes HUD popover | Notifications still work; popover reopenable |
| User approves stale permission | HUD checks state → expired → no-op |
| Duplicate permission event | Deduplicate by `permissionId` |
| Two+ OpenCode sessions | Each gets its own connection; permissions map by `sessionId` + `permissionId` |
| Notification clicked while app inactive | macOS delivers callback; action processed |
| OpenCode exits with pending permission | `session.ended` → pending permissions cancelled |
| Notifications disabled by user | MenuBarExtra popover is the mandatory fallback |

---

## 18. Testing Strategy

### Unit Tests

* Protocol message encoding/decoding
* Permission state machine transitions
* Deduplication by `permissionId`
* Stale permission rejection
* ACK generation with error field
* Session status transitions

### Integration Tests

Build `scripts/fake-agent.ts` — a standalone TypeScript script that connects
to the Unix socket and simulates:

```
hello
session.started
session.updated
permission.requested
  ← wait for permission.resolve
session.ended
```

This allows testing the Swift app end-to-end without running OpenCode.

### End-to-End Test (post-M5)

```
OpenCode → real plugin → Agent HUD → real notification → Approve → OpenCode continues
```

---

## 19. Development Milestones

### Milestone 0 — Research & Proof of Concept

**Nothing else starts until M0 is complete.**

```
M0a. Install @opencode-ai/plugin, read actual TypeScript types
M0b. Write a minimal plugin that logs ALL events — discover what fires
M0c. Verify permission.ask hook:
     ├─ Does it fire when OpenCode prompts for permission?
     ├─ Can it return { status: "allow" } to auto-approve?
     ├─ Can it return { status: "deny" } to deny?
     ├─ Does the TUI prompt disappear when the plugin handles it?
     └─ If NO to any: evaluate alternatives:
        ├─ client.permission.reply(id, decision)?
        ├─ Emit synthetic permission.replied event on bus?
        ├─ Resolve the pending Promise directly?
        └─ Upstream PR to wire the hook?
M0d. Verify: plugin only intercepts "ask"-tier permissions
     (allow/deny rules stay OpenCode-side, never sent to HUD)
M0e. Verify: OpenCode's permission timeout behavior
     (confirmed: no timeout — drives HUD expiry semantics)
M0f. Test plugin lifecycle:
     ├─ Can plugin open and hold a Unix socket connection?
     └─ Does it survive for the full OpenCode session?
M0g. Prototype: Swift POSIX socket server accepts a connection,
     reads a JSON line, sends an ACK
M0h. Prototype: macOS notification with Approve/Deny actions,
     verify callback fires in menu bar app
M0i. Document all findings — update this plan if needed
```

**Gate:** M0c must produce a working round-trip (plugin intercepts permission,
responds programmatically, OpenCode accepts the response) or identify a
viable path to achieve it. If not, escalate before proceeding.

### Milestone 1 — App Skeleton

```
AgentHUD.app
├── MenuBarExtra with placeholder icon
├── LSUIElement = true (no Dock icon)
├── Non-sandboxed (decided here, not later)
├── Application Support directory creation
├── os.Logger setup
└── Clean quit
```

**Success:** App launches → appears in menu bar → does not appear in Dock →
logs to Console.app → quits cleanly.

### Milestone 2 — Unix Socket Server

```
AgentHUD
   ↑
POSIX Unix socket
   ↑
Test client (scripts/fake-agent.ts or netcat)
```

Implement:

* Socket creation, bind, listen, accept
* Newline-delimited JSON reading
* Message validation
* ACK response
* Connection tracking
* Stale socket cleanup on launch

**Success:** `fake-agent.ts` connects → sends hello → receives hello.ack →
sends a test message → receives ack → disconnects cleanly.

### Milestone 3 — State Model & HUD

```
AgentEvent → SessionStore → SwiftUI views
```

Implement:

* `AgentSession`, `AgentEvent`, `PermissionRequest` models
* `SessionStore` (actor or `@Observable`)
* `SessionListView` in MenuBarExtra popover
* Connect IPC messages → state store → UI

**Success:** `fake-agent.ts` sends `session.started` → HUD popover shows the
session with project name and status.

### Milestone 4 — Notifications & Permission UI

Implement:

* `NotificationManager` — category registration, action handling
* Permission state machine
* Inline Approve/Deny buttons in popover
* Notification Approve/Deny → resolve permission → send `permission.resolve`
* Menu bar icon attention state on pending permission

**Success:** `fake-agent.ts` sends `permission.requested` → macOS notification
appears with Approve/Deny → user clicks Approve → `fake-agent.ts` receives
`permission.resolve` with `decision: "approve"`.

Also test: notification disabled → popover shows permission → Approve from
popover → `fake-agent.ts` receives resolve.

### Milestone 5 — OpenCode Adapter

Implement the TypeScript plugin in `integrations/opencode/`:

* Connect to Agent HUD socket on plugin init
* Send `session.started` with project info from context
* Subscribe to event bus → translate events to protocol messages
* Send `permission.requested` on `permission.asked` events
* Receive `permission.resolve` → map back to OpenCode
* Handle reconnection with backoff
* Handle graceful shutdown

**Success:** OpenCode running → plugin connects to Agent HUD → session
appears in HUD.

### Milestone 6 — Real Permission Round Trip

The V1 breakthrough.

```
Ghostty
  → OpenCode
    → OpenCode asks permission
      → Agent HUD notification
        → User clicks Approve
          → OpenCode receives approval
            → OpenCode executes
```

No terminal interaction by Agent HUD.

### Milestone 7 — Multiple Sessions

Run 3 OpenCode sessions in separate Ghostty panes.

Verify:

* Sessions appear separately in HUD
* Permissions map to correct session
* Notifications identify the correct project
* Approvals never cross sessions

### Milestone 8 — Installation & Packaging

Implement `scripts/dev-install.sh`:

1. Build Agent HUD
2. Copy to `/Applications/` or `~/Applications/`
3. Install the OpenCode plugin to `~/.config/opencode/plugins/`
4. Create required directories
5. Print verification status

Homebrew cask is deferred to post-V1.

---

## 20. V1 Definition of Done

- [ ] Native macOS menu bar background application
- [ ] Does not appear in Dock
- [ ] Does not launch or wrap OpenCode
- [ ] OpenCode works when HUD is unavailable
- [ ] Plugin connects via Unix domain socket
- [ ] Multiple simultaneous sessions supported
- [ ] Sessions represented generically (agent-agnostic)
- [ ] Permission requests detected and displayed
- [ ] macOS notification with Approve/Deny (when authorized)
- [ ] MenuBarExtra popover with inline Approve/Deny (always available)
- [ ] Approve reaches OpenCode → action executes
- [ ] Deny reaches OpenCode → action blocked
- [ ] Stale/expired permissions rejected
- [ ] Duplicate events deduplicated
- [ ] Permission state machine with 4 terminal states
- [ ] os.Logger logging to unified log
- [ ] Unit tests for protocol and permission state machine
- [ ] fake-agent integration test
- [ ] Real OpenCode end-to-end test passes
- [ ] `dev-install.sh` works without manual config editing
- [ ] Non-sandboxed, decided at M1

---

## 21. Explicitly Deferred

Do NOT implement during V1:

* Codex / Claude Code / Agy / Pi / Grok integrations
* Subagent data model and tree UI
* `tool.started` / `tool.completed` events
* `heartbeat` protocol message
* `error` protocol message (use `ack` with `success: false`)
* Custom log files (use os.Logger only)
* Database-backed history
* CLI companion tool (`agent-hud status`)
* Automatic login-item startup
* Cloud sync / telemetry / accounts
* Complex animations
* Elaborate settings
* iCloud sync
* Homebrew cask packaging
* LICENSE / CONTRIBUTING.md (add at publish)

---

## 22. Implementation Notes for Coding Agents

1. **Research the current OpenCode API first** — M0 is the gate.
2. Do not invent APIs. Read the actual `@opencode-ai/plugin` types.
3. OpenCode-specific code lives only in `integrations/opencode/`.
4. The Swift app is agent-agnostic — no OpenCode types in Swift.
5. Use `os.Logger`, not `print()` or custom log files.
6. POSIX sockets, not Network.framework (it doesn't support Unix sockets).
7. Non-sandboxed — decide and configure at M1.
8. MenuBarExtra popover is the mandatory permission UI. Notifications are a bonus.
9. Never control Ghostty or any terminal.
10. Never execute commands.
11. Permission decisions are security-sensitive — validate everything.
12. IPC failure is non-fatal to OpenCode.
13. Build fake-agent test before debugging real OpenCode integration.
14. At every milestone, maintain a runnable application.
15. Do not implement deferred features.

The primary success criterion:

> **I run OpenCode normally in Ghostty. A permission prompt triggers a
> macOS notification with Approve/Deny. I click Approve from the notification
> (or the HUD popover). OpenCode receives the approval and continues —
> without me touching the terminal.**
