# Agent HUD — V1 Final Implementation Plan

> **Status:** ALL MILESTONES COMPLETE (M0-M9) + post-V1 additions (Always decision, session activation, subagent skip) verified (2026-08-11). Post-V1 changes recorded in §58. **Milestone 10 — OpenCode question state notifications** implemented in §60 (2026-08-11; M10a live re-verify pending).
> **Version:** V1
> **Target:** macOS 14+ / OpenCode
> **Primary goal:** Native macOS permission approval for OpenCode without controlling Ghostty or replacing the terminal workflow.
>
> **M0 findings:** see `docs/M0_FINDINGS.md`. Key resolutions in §19, §27-28, §33-35, §42, §47.

---

# 1. Project Goal

Build a native macOS menu bar application called **Agent HUD** that observes OpenCode sessions and provides a native UI for permission requests.

The user's existing workflow remains unchanged:

```text
Ghostty
├── OpenCode session 1
├── OpenCode session 2
└── OpenCode session 3
```

Agent HUD does **not**:

* launch OpenCode
* wrap OpenCode
* launch Ghostty
* inject terminal keystrokes
* scrape terminal output
* execute commands
* replace OpenCode's TUI

Instead:

```text
┌──────────────────────┐
│      Ghostty         │
│                      │
│   OpenCode           │
│      │               │
│      │ Plugin        │
│      ▼               │
└──────┼───────────────┘
       │
       │ Unix Domain Socket
       ▼
┌─────────────────────────────┐
│       Agent HUD.app         │
│                             │
│  Session State              │
│       │                     │
│       ├── Menu Bar HUD      │
│       └── Notifications     │
│                             │
└─────────────────────────────┘
```

### V1 success criterion

The user runs OpenCode normally in Ghostty.

When OpenCode requests permission:

```text
OpenCode
   ↓
permission request
   ↓
Agent HUD
   ↓
macOS notification
   ↓
[ Deny ] [ Approve ]
   ↓
OpenCode receives decision
   ↓
OpenCode continues
```

If notifications are unavailable, the same request must remain actionable from the Agent HUD menu bar popover.

---

# 2. Core Principles

## Principle 1 — Agent HUD is optional

If Agent HUD is not installed, closed, crashed, or unavailable:

* OpenCode continues to work normally.
* OpenCode's normal TUI permission mechanism remains available.
* The plugin must not make Agent HUD a hard dependency.
* IPC failures must fail gracefully.

Agent HUD is an enhancement, never a requirement.

---

## Principle 2 — Never control the terminal

Agent HUD must never:

* inject keyboard input
* manipulate Ghostty
* use AppleScript to control Ghostty
* scrape terminal output
* launch OpenCode
* discover sessions by inspecting terminal windows

All integration occurs through the OpenCode plugin API.

---

## Principle 3 — Agent-agnostic core

The Swift application must contain no OpenCode-specific implementation.

The Swift side deals only with generic concepts:

```text
Agent
Session
Status
Permission
Decision
Connection
```

OpenCode-specific logic belongs exclusively under:

```text
integrations/opencode/
```

Future integrations should be implemented as adapters:

```text
integrations/
├── opencode/
├── codex/       # future
├── claude/      # future
├── agy/         # future
├── pi/          # future
└── grok/        # future
```

V1 implements OpenCode only.

---

# 3. Repository Structure

```text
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

Use Swift Package Manager rather than an `.xcodeproj` for V1.

Do not add:

* database
* third-party Swift dependencies
* cloud infrastructure
* telemetry
* authentication service
* Homebrew packaging
* CLI companion

---

# 4. Technology Stack

## macOS

* Swift
* SwiftUI
* AppKit where necessary
* macOS 14+ Sonoma
* `MenuBarExtra`
* `UserNotifications`
* POSIX/BSD Unix domain sockets
* Swift Concurrency
* `os.Logger`
* non-sandboxed application

## OpenCode

* TypeScript
* `@opencode-ai/plugin`
* Bun/OpenCode plugin runtime
* Unix domain socket client

No third-party Swift networking library is required for V1.

---

# 5. Application Configuration

Agent HUD is a menu bar background application.

Configure:

```text
LSUIElement = true
```

The application must:

* appear in the menu bar
* not appear in the Dock
* not appear in the normal application switcher

The application is **non-sandboxed**.

### Why non-sandboxed?

The OpenCode plugin and Agent HUD need to communicate through:

```text
~/Library/Application Support/AgentHUD/agent-hud.sock
```

A sandboxed application may relocate Application Support into its container, complicating external IPC.

V1 intentionally avoids that complexity.

---

# 6. IPC Architecture

Agent HUD and the OpenCode plugin communicate through a Unix domain socket:

```text
~/Library/Application Support/AgentHUD/agent-hud.sock
```

Directory:

```text
~/Library/Application Support/AgentHUD/
```

must have permissions:

```text
0700
```

The socket itself should also be restricted appropriately.

Only local same-user processes should be able to communicate with Agent HUD.

---

# 7. Unix Socket Implementation

Use POSIX/BSD sockets:

```text
socket(AF_UNIX, SOCK_STREAM, 0)
bind()
listen()
accept()
read()
write()
```

Do not use Network.framework for the Unix socket.

`NWListener` does not provide Unix domain socket support.

Do not introduce SwiftNIO for V1.

The IPC volume is extremely low, so POSIX sockets wrapped with Swift concurrency are sufficient.

---

# 8. Socket Server Lifecycle

On application startup:

1. Create:

```text
~/Library/Application Support/AgentHUD/
```

2. Ensure permissions are `0700`.
3. Check whether the socket path already exists.
4. Determine whether it belongs to a currently running Agent HUD process.
5. Only remove the socket if it is stale.
6. Create `AF_UNIX` socket.
7. Bind.
8. Listen.
9. Start accept loop.

Never blindly delete a socket that could belong to a live Agent HUD instance.

On shutdown:

1. Stop accepting connections.
2. Close active connections.
3. Remove the socket file if owned by this process.
4. Exit cleanly.

---

# 9. Message Framing

Use newline-delimited JSON:

```text
{"version":1,"type":"session.started",...}\n
{"version":1,"type":"session.updated",...}\n
```

Each JSON message occupies exactly one line.

### Security limits

Implement a maximum message size for V1.

Recommended:

```text
MAX_MESSAGE_SIZE = 64 KiB
```

If a message exceeds the limit:

* reject it
* log the validation failure
* close the connection if appropriate

Never allow an unbounded read buffer.

---

# 10. Protocol

All normal messages use this envelope:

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

---

# 11. Protocol Message Types

V1 intentionally keeps the protocol small.

## Lifecycle

```text
hello
hello.ack
session.started
session.updated
session.ended
```

## Permission

```text
permission.requested
permission.resolve
```

## Acknowledgement

```text
ack
```

Therefore the protocol contains eight logical message types.

Do not add:

* heartbeat
* tool.started
* tool.completed
* subagent events
* error event
* telemetry
* history events

unless explicitly required later.

---

# 12. Handshake

When the plugin connects:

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

Agent HUD responds:

```json
{
  "type": "hello.ack",
  "version": 1,
  "serverVersion": "0.1.0"
}
```

If protocol versions are incompatible:

* reject the connection
* log the reason
* do not crash the application

---

# 13. ACK Protocol

For every accepted inbound message requiring acknowledgement:

```json
{
  "version": 1,
  "type": "ack",
  "messageId": "original-message-id",
  "success": true
}
```

For validation failure:

```json
{
  "version": 1,
  "type": "ack",
  "messageId": "original-message-id",
  "success": false,
  "error": "unknown permission ID"
}
```

ACK errors are protocol-level errors.

Do not introduce a separate `error` message in V1.

---

# 14. Session Protocol

## session.started

```json
{
  "version": 1,
  "id": "uuid",
  "type": "session.started",
  "timestamp": "2026-08-11T00:00:00Z",
  "agent": "opencode",
  "sessionId": "abc123",
  "payload": {
    "projectPath": "/Users/example/project",
    "displayName": "my-project"
  }
}
```

## session.updated

```json
{
  "version": 1,
  "id": "uuid",
  "type": "session.updated",
  "timestamp": "2026-08-11T00:00:01Z",
  "agent": "opencode",
  "sessionId": "abc123",
  "payload": {
    "status": "working",
    "currentTool": "bash"
  }
}
```

Tool information belongs inside `session.updated`.

## session.ended

```json
{
  "version": 1,
  "id": "uuid",
  "type": "session.ended",
  "timestamp": "2026-08-11T00:05:00Z",
  "agent": "opencode",
  "sessionId": "abc123",
  "payload": {}
}
```

---

# 15. Permission Protocol

## permission.requested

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

The Swift UI must treat these fields generically.

Known examples include:

```text
bash
edit
read
task
webfetch
websearch
```

Do not hard-code this list into the protocol.

### OpenCode mapping (verified, opencode 1.18.16)

Verified source event (`permission.asked`):

```json
{
  "type": "permission.asked",
  "properties": {
    "id": "per_...",
    "sessionID": "ses_...",
    "permission": "bash",
    "patterns": ["echo M0-observed"],
    "metadata": { "command": "echo M0-observed" },
    "always": ["echo *"],
    "tool": { "messageID": "msg_...", "callID": "call_..." }
  }
}
```

Mapping rules:

| `permission.requested` field | Source (live `permission.asked` properties) |
|:-----------------------------|:--------------------------------------------|
| `sessionId`                  | `properties.sessionID` (`ses_...`)          |
| `payload.permissionId`       | `properties.id` (`per_...`)                 |
| `payload.tool`               | `properties.permission`                     |
| `payload.command`            | `properties.metadata.command`               |
| `payload.workingDirectory`   | project dir from the session (no live field — translate from session context at the adapter) |

**Dedup rule:** dedup by `permissionId` only, never by `patterns` or command
text. A repeated identical command is a new `permission.asked` with a new
`permissionId` (new `callID`). Verified: the `always` array hints which
patterns a future "Always" choice would cover — unused in V1.

---

# 16. Permission Resolution

Agent HUD sends:

```json
{
  "version": 1,
  "id": "decision-uuid",
  "type": "permission.resolve",
  "timestamp": "2026-08-11T00:00:01Z",
  "agent": "opencode",
  "sessionId": "abc123",
  "payload": {
    "permissionId": "per_123456",
    "decision": "approve"
  }
}
```

Valid decisions:

```text
approve
always
deny
```

### OpenCode resolution mapping (verified)

The adapter translates a decision into the OpenCode HTTP reply API:

| HUD decision | HTTP body `response` | Core effect (verified 1.18.16) |
|:-------------|:---------------------|:-------------------------------|
| `approve`    | `"once"`             | Command executes; next different command asks again |
| `always`     | `"always"`           | Command executes; the matching pattern is remembered (no further ask, persisted) |
| `deny`       | `"reject"`           | Tool fails: `The user rejected permission to use this specific tool call.` |

Endpoint (Swagger-verified): `POST /session/{id}/permissions/{permissionID}`,
body `{ "response": "once" | "always" | "reject" }` → returns `true`.
Note: the `sessionID` is the OpenCode session (`ses_...`), while
`permissionID` is the permission id (`per_...`).

The `always` decision was added post-V1 (2026-08-11): HUD `Always`
notification action + PermissionView button, adapter maps `always` →
`"always"` HTTP response. See §58.9.

The Swift application never executes the requested command.

It only relays the user's decision.

---

# 17. Permission State Machine

Permission state is:

```text
pending
   ├── approved
   ├── denied
   ├── expired
   └── cancelled
```

No other transitions are allowed.

A terminal state cannot transition again.

For example:

```text
approved → denied
```

is invalid.

---

# 18. Race Conditions

## Duplicate request

If the same `permissionId` is received twice:

```text
ignore duplicate
```

Do not create two permission entries.

---

## Notification + popover race

If the user clicks:

```text
Approve
```

in the notification while simultaneously clicking:

```text
Deny
```

in the HUD:

> The first valid resolution wins.

The second action becomes a no-op.

---

## Session termination

If:

```text
session.ended
```

arrives:

```text
pending → cancelled
```

for every pending permission belonging to that session.

---

## Connection termination

If the plugin connection disappears while permissions are pending:

```text
pending → expired
```

for permissions owned by that connection.

The HUD must never retain actionable permissions for a dead agent connection.

---

# 19. Permission Timeout

**M0 answer (verified on 1.18.16):** OpenCode has **no permission timeout**.
A pending `permission.asked` remains pending indefinitely — until replied,
the session ends, or the process exits. Agent HUD therefore imposes no
independent expiry for UI convenience.

### HUD bridge timeout (plugin side)

When the plugin cannot deliver a permission request to Agent HUD (socket
down, HUD gone), it must **not** invent a default decision. Verified
behavior makes this safe:

- The TUI permission dialog stays visible until the core resolves the
  request.
- The plugin's HTTP reply is what dismisses the dialog — no reply, no
  dismissal.

Therefore the failure policy is:

```text
HUD unreachable while a permission is pending
        ↓
plugin stops forwarding (does nothing)
        ↓
request stays pending in OpenCode core
        ↓
TUI dialog remains the user's normal path
```

The plugin must never leave OpenCode permanently waiting because Agent HUD
disappeared **after** a reply was in flight; a reply is only sent once the
user made a decision in the HUD or the HUD connection is confirmed.
Explicit plugin-side timeout values are not required by V1 beyond socket
connect timeouts (see §37).

---

# 20. Agent Status

V1 uses exactly four agent statuses:

```swift
enum AgentStatus: String, Codable {
    case working
    case idle
    case waitingForPermission
    case error
}
```

Do not add:

```text
starting
disconnected
```

Connection status is tracked separately.

---

# 21. AgentSession

```swift
struct AgentSession: Identifiable {
    let id: String
    let agent: String
    let projectPath: String?
    var displayName: String
    var status: AgentStatus
    var startedAt: Date
    var lastActivityAt: Date
    var currentTool: String?
}
```

Do not add:

```text
parentId
subagents
tree structure
```

to V1.

Subagent support is explicitly deferred.

---

# 22. SessionStore

`SessionStore` owns all in-memory application state.

Recommended design:

```text
IPC
 ↓
Coordinator
 ↓
SessionStore
 ↓
SwiftUI
```

The store must handle:

* session creation
* session updates
* session termination
* permission creation
* permission resolution
* duplicate detection
* stale permission rejection
* connection-disconnect cleanup with a debounce window (see §37 — a session
  is kept alive across a transient connection drop so a reconnecting adapter
  does not make the row flash)

Use Swift concurrency appropriately.

An actor is preferred if it simplifies synchronization.

---

# 23. Menu Bar UI

Use:

```swift
MenuBarExtra
```

with:

```text
.window
```

style.

If `.window` becomes impractical due to focus or sizing behavior, use an AppKit `NSPanel`.

Do not prematurely replace `MenuBarExtra`.

---

# 24. Menu Bar States

## No sessions

```text
dim/outline icon
```

## Sessions connected, idle

```text
normal icon
```

## Session working

```text
normal icon
```

## Permission pending

```text
attention/badge icon
```

The permission state takes precedence over normal activity.

---

# 25. HUD UI

Example:

```text
┌─────────────────────────────────────┐
│ Agent HUD                       ⚙  │
├─────────────────────────────────────┤
│                                     │
│ ● OpenCode · my-api · Working       │
│                                     │
│ ● OpenCode · frontend · Idle        │
│                                     │
│ ⚠ OpenCode · backend                │
│   Permission required               │
│                                     │
│   bash: npm install                 │
│   /Users/me/backend                 │
│                                     │
│   [ Deny ]              [ Approve ] │
│                                     │
└─────────────────────────────────────┘
```

The popover must always show pending permissions.

---

# 26. Permission UI Priority

The **MenuBarExtra popover is the primary permission UI.**

Notifications are secondary.

This is important.

Even if:

* notifications are denied
* Focus mode suppresses notifications
* notification delivery fails
* notification behavior is configured as banners
* the notification disappears

the user must still be able to:

```text
click Agent HUD
    ↓
see pending permission
    ↓
Approve / Deny
```

The application must never depend exclusively on notifications.

---

# 27. Notifications

Use:

```swift
UNUserNotificationCenter
```

Register:

```text
PERMISSION
```

category with:

```text
Approve
Deny
```

Example:

```text
OpenCode · my-project

bash: rm -rf node_modules
/Users/me/project

[ Deny ] [ Approve ]
```

Use the `permissionId` as the notification request identifier.

### macOS 26 signing requirement (verified)

On macOS 26 (Tahoe), `requestAuthorization` fails immediately with
`UNErrorDomain Code=1 "Notifications are not allowed for this application"`
unless the app is signed with a **Developer ID certificate (notarization
recommended)**. Ad-hoc signing, a trusted self-signed identity, and an
Apple Development certificate all fail, and the app never appears in
System Settings → Notifications.

**Workaround for local builds:** the user can manually enable notifications
for the app in System Settings → Notifications once it has launched; after
that, `requestAuthorization` returns granted and delivery + action
callbacks work (verified end-to-end, including the Approve button
identifier).

**Consequences:**

- Distribution packaging requires Developer ID/notarized signing (was
  previously deferred — now a hard requirement for the notification
  feature).
- The popover remains the primary, mandatory UI (§26, §28).
- `scripts/dev-install.sh` must print a one-line instruction to enable
  notifications manually in System Settings when authorization is denied
  (macOS 26 + local signing), instead of nagging.

---

# 28. Notification Authorization

On first launch:

1. Configure notification categories.
2. Request notification authorization.
3. Inspect authorization state.
4. If notifications are unavailable, inform the user non-intrusively inside the HUD.
5. Do not repeatedly nag the user.
6. Continue functioning normally without notifications.
7. (macOS 26, non-Developer-ID builds) surface a one-time hint: "Enable
   notifications for Agent HUD in System Settings → Notifications" —
   `UNErrorDomain Code=1` means the app was never registered.

The HUD remains fully usable without notification permission.

---

# 29. Notification Action Handling

When a notification action arrives:

1. Extract `permissionId`.
2. Look up the permission in `SessionStore`.
3. Verify it is still `pending`.
4. Verify its session/connection is still valid.
5. Resolve the permission.
6. Send `permission.resolve`.
7. Remove/update the corresponding notification.
8. Ignore stale requests.

The notification callback must be safe if the application was previously inactive.

---

# 30. Logging

Use unified macOS logging only.

Example:

```swift
extension Logger {
    static let ipc =
        Logger(subsystem: "com.agenthud.app", category: "IPC")

    static let state =
        Logger(subsystem: "com.agenthud.app", category: "State")

    static let notification =
        Logger(subsystem: "com.agenthud.app", category: "Notification")
}
```

Do not use:

```text
print()
custom log files
Application Support/*.log
```

Sensitive command contents should not appear at normal log levels.

Use `.debug` for detailed payload information.

---

# 31. Persistence

V1 has no database.

All runtime state is in memory.

Application Support may contain:

```text
~/Library/Application Support/AgentHUD/
    agent-hud.sock
    config.json       # future
```

Do not persist:

* sessions
* permission history
* commands
* events
* telemetry

---

# 32. OpenCode Plugin Architecture

The plugin is a thin adapter:

```text
OpenCode
   │
   │ event bus / permission API
   ▼
OpenCode Adapter
   │
   │ generic Agent HUD protocol
   ▼
Unix Socket
   │
   ▼
Agent HUD
```

The adapter is responsible for:

* discovering OpenCode session information
* observing relevant events
* translating OpenCode events to generic Agent HUD messages
* receiving permission decisions
* applying decisions to OpenCode
* maintaining the socket connection

The adapter must not contain UI logic.

---

# 33. Critical OpenCode Constraint

**M0 resolved (2026-08-11, opencode 1.18.16).**

The **`permission.ask` hook is NOT wired.** Registering it produces no
calls when a permission prompt is triggered — the core bypasses the hook
and emits a bus event + TUI prompt instead (matches upstream GitHub Issue
#7006). The SDK type exists in `@opencode-ai/plugin` 1.15.0 but is dead at
runtime. Do not depend on it.

The verified mechanism that works:

```text
OpenCode permission pending
        ↓
plugin observes permission.asked (event hook)
        ↓
plugin forwards to Agent HUD (permission.requested via socket)
        ↓
user chooses Approve/Deny in HUD
        ↓
plugin calls the HTTP reply API
        ↓
OpenCode resolves permission; command executes or fails cleanly
```

Details in §16 and §47.

---

# 34. OpenCode Permission Gate

**Gate: PASSED (M0, opencode 1.18.16).** Milestone 0 answered:

### A. Does `permission.ask` actually execute?

**No.** Tested with a live bash prompt — the hook never fires. The core
emits `permission.asked` on the event bus and shows the TUI dialog instead.
(Matches upstream GitHub Issue #7006.)

### B. Can the plugin programmatically resolve a pending permission?

**Yes.** Verified HTTP API:

```ts
await client.postSessionIdPermissionsPermissionId({
  path: { id: sessionID /* ses_... */, permissionID /* per_... */ },
  body: { response: "once" | "reject" }
});
// returns true
```

### C. Can the plugin resolve the permission by ID?

**Yes.** The `per_...` id from `permission.asked.properties.id` maps
directly to the pending permission. Replying dismisses the TUI dialog and
resolves the core state.

### D. Can an event-bus response resolve the actual permission?

**Not needed.** The HTTP reply API is authoritative. Emitting synthetic
`permission.replied` events was not required and is not part of the design.

### E. Can the underlying Promise be resolved?

**Not needed.** No internal Promise access required; no undocumented
internals in the V1 architecture.

---

# 35. OpenCode "ask" Permissions

Agent HUD must only handle permissions that OpenCode itself would ask the user about.

Conceptually:

```text
allow → OpenCode handles itself
deny  → OpenCode handles itself
ask   → Agent HUD may handle
```

Agent HUD must not override OpenCode's configured allow/deny rules.

M0 verified this behavior on the current release:

```text
allow → OpenCode handles it, no permission.asked event (verified)
deny  → OpenCode handles it
ask   → permission.asked fires → Agent HUD may handle
```

With `permission.bash = "allow"` configured, no event reaches the plugin —
the HUD stays silent. No extra filtering needed at the adapter.

---

# 36. OpenCode Plugin Failure Behavior

The plugin must be optional.

If Agent HUD is unavailable:

```text
connect fails
    ↓
OpenCode continues
    ↓
normal TUI behavior
```

If Agent HUD disconnects:

```text
socket disconnected
    ↓
pending HUD bridge handling is terminated safely
    ↓
normal OpenCode permission behavior is preserved
```

The plugin must never leave OpenCode permanently waiting because Agent HUD disappeared.

---

# 37. Reconnection

Use exponential backoff:

```text
1s
2s
4s
8s
16s
30s maximum
```

Add jitter of approximately ±20%.

During disconnection:

* drop non-critical status updates
* do not build an unbounded queue
* permission requests must have a bounded handoff window
* if the HUD cannot receive a permission request safely, preserve OpenCode's native permission behavior

### Verified finding (2026-08-13) — reconnect and session ownership

A session row in the HUD is owned by **live socket connections**. A dropped
socket is not a session end:

* The adapter side (OpenCode `client.ts`, AGY `daemonRunner.ts`) must
  reconnect with backoff and **re-send `session.started` once per connection**
  for every still-active session. Never send `session.ended` for a transient
  socket drop — that deletes the row from the HUD.
* The HUD side must not remove a session the instant its last connection
  drops. `SessionStore.handleConnectionDisconnected` supports a debounce
  window (Coordinator default 3000 ms): a reconnect (or any
  `session.started`/`session.updated`/`session.ended`) within the window
  cancels the pending cleanup. Pending permissions/questions on a dropped
  connection still expire immediately.
* The debounce cleanup must write the connection-removed session back into
  the store; otherwise the emptiness check that gates removal is always
  false and the session leaks forever.

Regression pins: AGY `test/daemon.test.ts` (daemon re-registers after a HUD
socket drop) and `CoordinatorTests.swift`
`sessionSurvivesTransientDisconnectUntilReRegister` (drop → gap →
re-register end to end).

---

# 38. Connection Ownership

Every permission belongs to:

```text
connection
    +
sessionId
    +
permissionId
```

This prevents cross-session resolution.

For example:

```text
OpenCode A
  session A
    permission 123

OpenCode B
  session B
    permission 456
```

An action for `123` must never resolve `456`.

---

# 39. Security Requirements

The application must:

* use Unix domain sockets only
* use a `0700` socket directory
* validate every incoming message
* enforce message-size limits
* validate protocol version
* validate permission IDs
* validate session IDs
* prevent duplicate resolution
* reject stale permissions
* associate permissions with connections
* never execute commands
* never invoke shells
* never invoke Ghostty
* never perform terminal automation

Agent HUD is a **decision relay**, not an execution engine.

---

# 40. Testing Strategy

## Unit tests

Test:

* protocol decoding
* protocol encoding
* invalid message rejection
* message-size rejection
* ACK generation
* session creation
* session updates
* session termination
* permission creation
* duplicate permission detection
* valid state transitions
* invalid state transitions
* stale permission rejection
* notification action handling

---

# 41. Fake Agent

Build:

```text
scripts/fake-agent.ts
```

before integrating real OpenCode.

It should simulate:

```text
hello
   ↓
hello.ack
   ↓
session.started
   ↓
session.updated
   ↓
permission.requested
   ↓
wait
   ↓
permission.resolve
   ↓
session.ended
```

This becomes the primary integration test harness for the Swift application.

---

# 42. Milestone 0 — Research & Feasibility

> **Status: COMPLETE (2026-08-11). Gate PASSED — preferred path.**
> Full detail: `docs/M0_FINDINGS.md`.

### M0a — Inspect actual SDK — DONE

`@opencode-ai/plugin` 1.15.0 installed and read. **Note: SDK types are
stale relative to the 1.18.16 binary** — the types declare
`permission.updated` while the binary emits `permission.asked` with a
different `properties` shape (`metadata`, `always`, `tool`). The adapter
must be written against live payloads (§15), not the npm types.

---

### M0b — Event discovery — DONE

Observed on a real prompt:

```text
permission.asked    { id, sessionID, permission, patterns, metadata, always, tool }
permission.replied  { sessionID, requestID, reply }
```

No other permission lifecycle events on 1.18.16.

---

### M0c — Permission interception — DONE (gate)

- `permission.ask` hook: **does not fire** (upstream #7006 confirmed).
- HTTP reply API `POST /session/{id}/permissions/{permissionID}` with
  `{response: "once"}` → command executes, dialog dismissed.
- `{response: "reject"}` → tool errors with "The user rejected permission
  to use this specific tool call." — clean failure path.
- Both verified end-to-end; delayed reply (5s) also works.

---

### M0d — Ask-tier verification — DONE

`permission.bash = "allow"` in `opencode.json` → command runs, **no**
`permission.asked` event. Only ask-tier reaches the plugin.

---

### M0e — Timeout behavior — DONE

No permission timeout exists: pending permissions wait indefinitely until
replied, session ends, or process exits (see §19).

---

### M0f — Plugin lifecycle — DONE

The in-process plugin (Bun runtime, `node:net`) connects, sends `hello`,
receives the ACK, and holds the connection open for the session lifetime
(verified 20s+ without client-side drops; server-side persistence is the
M2 server's job). Disconnect on shutdown verified.

---

### M0g — Swift socket prototype — DONE

POSIX `AF_UNIX` (socket/bind/listen/accept), NDJSON read-per-line, ACK
reply. Passed two sequential clients and one persistent connection.
Prototype limit: single-connection accept loop — M2 adds per-connection
concurrency and the 64 KiB framing limit.

---

### M0h — Notification prototype — DONE

SwiftUI MenuBarExtra (`LSUIElement`) + `UNUserNotificationCenter` +
PERMISSION category. Verified: auth → delivery → `didReceive` callback
fires while running as a menu bar accessory, for both the default action
and the custom **Approve** button identifier. macOS 26 signing caveat in
§27.

---

### M0i — Document findings — DONE

Written: `docs/M0_FINDINGS.md`. This plan updated accordingly.

---

## M0 Gate

**VERDICT (2026-08-11): PASSED — Preferred.**

### Preferred — VERIFIED

A working programmatic permission round trip exists:

```text
OpenCode
 → plugin (permission.asked event)
 → intercept permission (never rely on permission.ask hook)
 → external decision (Agent HUD)
 → plugin (HTTP reply API)
 → OpenCode resolves permission
```

Verified on opencode 1.18.16: `"once"` → command executes; `"reject"` →
tool errors cleanly; TUI dialog dismissed in both cases.

### Acceptable

No upstream patch required (alternative path superseded).

### Failure

Not applicable — viable mechanism exists.

---

# 43. Milestone 1 — Application Skeleton

Build:

```text
AgentHUD.app
```

with:

* MenuBarExtra
* placeholder icon
* LSUIElement
* non-sandboxed configuration
* Application Support directory
* os.Logger
* clean shutdown

### Success criterion

```text
launch
 ↓
menu bar icon appears
 ↓
no Dock icon
 ↓
Console.app shows logs
 ↓
clean quit
```

---

# 44. Milestone 2 — Unix Socket

> **Status: COMPLETE (2026-08-11).** Passed POSIX socket lifecycle, 64 KiB line framing, NDJSON protocol decoding/encoding, and fake-agent test harness.

Implement:

* socket creation
* stale socket detection
* bind
* listen
* accept
* connection tracking
* newline-delimited JSON
* message-size limits
* schema validation
* ACK responses
* clean disconnect handling

### Success criterion

```text
fake-agent
    ↓
hello
    ↓
hello.ack
    ↓
session.started
    ↓
ack
    ↓
disconnect
```

---

# 45. Milestone 3 — State & HUD

> **Status: COMPLETE (2026-08-11).** Passed SessionStore state machine, AgentHUDCoordinator wiring, SwiftUI HUDView, SessionListView, and PermissionView.

Implement:

```text
AgentSession
AgentEvent
PermissionRequest
SessionStore
```

Connect:

```text
IPC
 ↓
SessionStore
 ↓
SwiftUI
```

### Success criterion

Fake agent sends:

```text
session.started
```

and the menu bar HUD displays:

```text
OpenCode · my-project · Idle
```

Then verify:

```text
session.updated
```

updates the UI.

---

# 46. Milestone 4 — Permission UI

> **Status: COMPLETE (2026-08-11).** Passed permission state machine transitions, inline Approve/Deny resolution over socket, and UNUserNotificationCenter notification category & actions.

Implement:

* permission state machine
* pending permission UI
* inline Approve
* inline Deny
* menu bar attention state
* notifications
* notification actions
* stale request handling
* duplicate request handling

### Success criterion

Fake agent sends:

```text
permission.requested
```

Result:

```text
notification appears
```

User clicks:

```text
Approve
```

Fake agent receives:

```text
permission.resolve
decision = approve
```

Then repeat using the HUD popover.

Also test:

```text
notifications denied
        ↓
HUD still provides Approve/Deny
```

---

# 47. Milestone 5 — OpenCode Adapter

> **Status: COMPLETE (2026-08-11).** Passed TypeScript protocol encoder/decoder, socket client backoff reconnect, permission.asked event handler, and HTTP reply API translation (`postSessionIdPermissionsPermissionId`).

Implement:

```text
integrations/opencode/
```

The adapter must:

* connect to Agent HUD
* send session.started
* send session.updated
* send session.ended
* observe relevant OpenCode events
* translate permission requests
* receive permission.resolve
* resolve OpenCode permissions
* handle disconnects
* reconnect safely
* clean up on shutdown

### Verified wiring (opencode 1.18.16)

Event-hook side (register, do **not** block — the decision arrives
asynchronously over the socket):

```ts
app.event("permission.asked", async (event) => {
  const p = event.properties;
  forward({ type: "permission.requested",
            sessionId: p.sessionID,
            payload: { permissionId: p.id, tool: p.permission,
                       command: p.metadata?.command } });
  // return immediately
});
```

Decision side (on `permission.resolve` from Agent HUD):

```ts
await client.postSessionIdPermissionsPermissionId({
  path: { id: sessionId, permissionID: permissionId },
  body: { response: decision === "approve" ? "once" : "reject" },
});
```

Failure semantics (§19): if the socket to Agent HUD is down, the adapter
does nothing with incoming `permission.asked` — the request stays pending
in the OpenCode core and the TUI dialog remains the user's path. Never
invent a decision.

### SDK staleness guard

The npm `@opencode-ai/plugin` 1.15.0 types lag the binary (they declare
`permission.updated`; the live event is `permission.asked` with
`metadata` / `always` / `tool` properties). The adapter must:

* type its own interface matching the **live** payload (§15),
* use the client method present in the installed SDK
  (`postSessionIdPermissionsPermissionId` on 1.15.0),
* log a clear error if the live event shape no longer matches (easy to
  spot when `metadata` or `id` resolve to `undefined`).

### Success criterion

Running OpenCode produces:

```text
OpenCode
   ↓
Agent HUD
   ↓
session displayed
```

---

# 48. Milestone 6 — Real Permission Round Trip

> **Status: COMPLETE (2026-08-11).** Passed full end-to-end round trip test suite (Approve and Deny flows through socket, coordinator, SessionStore, and client IPC reply).

This is the V1 breakthrough.

> The underlying path was already proven in M0 (see §16, §34). M6 proves it
> through the **final** chain: real OpenCode → adapter → socket → HUD UI →
> socket → adapter → HTTP reply → OpenCode.

Test:

```text
Ghostty
   ↓
OpenCode
   ↓
permission request
   ↓
OpenCode plugin
   ↓
Unix socket
   ↓
Agent HUD
   ↓
macOS notification
   ↓
Approve
   ↓
Unix socket
   ↓
OpenCode plugin
   ↓
OpenCode permission resolved
   ↓
command executes
```

Then repeat with:

```text
Deny
```

Expected:

```text
command does not execute
```

Agent HUD itself must never execute the command.

---

# 49. Milestone 7 — Multiple Sessions

> **Status: COMPLETE (2026-08-11).** Passed concurrent multi-session isolation suite (3 parallel sessions, session-specific permission routing, and selective disconnect cleanup).

Run:

```text
OpenCode session 1
OpenCode session 2
OpenCode session 3
```

in separate Ghostty panes.

Verify:

* all sessions appear independently
* projects are identified correctly
* permissions map to correct sessions
* notification titles identify the correct project
* decisions never cross sessions
* closing one OpenCode session does not affect another

---

# 50. Milestone 8 — Installation

> **Status: COMPLETE (2026-08-11).** Created `scripts/dev-install.sh` for release build, ~/Applications/ bundle creation, 0700 socket dir setup, OpenCode plugin deployment, and installation verification.

Create:

```text
scripts/dev-install.sh
```

It should:

1. Build Agent HUD.
2. Copy the application to:

```text
~/Applications/
```

or `/Applications/`.
3. Install the OpenCode plugin into the correct current OpenCode plugin location.
4. Create required directories.
5. Verify installation.
6. Print useful diagnostics.

The installer must not require manual editing of configuration files unless the current OpenCode release genuinely requires it.

Homebrew packaging is deferred.

---

# 51. V1 Definition of Done

V1 is complete when all of the following are true:

* [x] M0 gate: programmatic permission resolution via OpenCode HTTP reply API
* [x] Native macOS menu bar application
* [x] No Dock icon
* [x] macOS 14+ support
* [x] Non-sandboxed
* [x] Does not launch OpenCode
* [x] Does not control Ghostty
* [x] Does not inject terminal input
* [x] Does not execute commands
* [x] Agent HUD is optional
* [x] OpenCode works without Agent HUD
* [x] Unix domain socket IPC
* [x] Same-user socket permissions
* [x] Protocol versioning
* [x] Message-size limits
* [x] Schema validation
* [x] ACK handling
* [x] Multiple simultaneous OpenCode sessions
* [x] Agent-agnostic Swift models
* [x] Permission state machine
* [x] Duplicate permission protection
* [x] Stale permission protection
* [x] Notification Approve
* [x] Notification Deny
* [x] Notification path works with Developer ID signing (or documented manual System Settings enable on macOS 26 local builds)
* [x] HUD popover Approve
* [x] HUD popover Deny
* [x] HUD remains usable without notifications
* [x] Menu bar attention state
* [x] os.Logger logging
* [x] No database
* [x] No custom log files
* [x] Fake-agent integration test
* [x] OpenCode adapter
* [x] Real OpenCode permission round trip
* [x] Multiple-session test
* [x] Development installer
* [x] Clean failure when HUD disappears

---

# 52. Explicitly Deferred

Do not implement these in V1:

```text
Codex integration
Claude Code integration
Agy integration
Pi integration
Grok integration

Subagent tree
Subagent hierarchy
Tool lifecycle events
Heartbeat protocol
Database
Permission history
Cloud sync
Telemetry
Accounts
Authentication service
CLI companion
Automatic login item
Homebrew cask
Complex settings
Complex animations
iCloud
Remote control
Terminal automation
Ghostty integration
```

These belong to future versions.

---

# 58. Post-V1 Changes (2026-08-11)

Simple record of the changes made after M0-M9 completion.

## 58.1 Menu bar interaction

- Replaced `MenuBarExtra` with an AppKit `NSStatusItem` + `NSPopover`
  (MenuBarExtra cannot handle right-click).
- Left-click on the icon toggles the HUD popover.
- Right-click opens a context menu:
  - **Float Window on Top** — checkmarked toggle.
  - **Quit**.
- `Cmd+Q` still works via the standard app menu.

## 58.2 Floating HUD

- With "Float Window on Top" enabled, the HUD renders in an always-on-top
  `NSPanel` (`.floating` level, `hidesOnDeactivate = false`) showing the
  same `HUDView` content. Fullscreen apps still cover it.
- Left-click while floating closes the panel and returns to menu/popover
  mode. The context-menu toggle switches both ways.

## 58.3 Audio alerts

- Sounds play only for two events:
  1. **Permission required** — via the notification banner sound
     (`content.sound = .default`). The duplicate `NSSound.beep()` was
     removed (previously every permission double-sounded).
  2. **Task complete** — `session.updated` working → idle transition
     triggers `AlertManager.playTaskComplete()` (a beep).
- `AlertManager` sound closures are injectable for tests
  (`onTaskComplete`).

## 58.4 Session list layout (no reordering)

- The HUD is split into two sections separated by a `Divider`: pending
  permissions (top) and running sessions (below).
- Sessions are **not** reordered to put permission-owning sessions first —
  because the sections are already separated, reordering only confused
  which session a card belonged to. Sessions render in strict insertion
  order.
- `SessionStore` still tracks `sessionOrder` and `permissionOrder` arrays —
  `Dictionary.values` iteration is hash-ordered, not insertion-ordered,
  so arrival order is stored explicitly and pruned on resolve/end/
  disconnect.

## 58.8 Session list scroll + git branch

- The HUD body is wrapped in a `ScrollView` capped at `maxHeight: 480` so
  many sessions/permissions scroll vertically instead of overflowing the
  popover/panel (contentSize is set from `fittingSize` at setup).
- Each session row shows the git branch/worktree it runs in as a caption
  chip (e.g. `main`) under the display name, when the adapter can detect
  one.
- Protocol: `session.started` payload gains optional `branch?: string`
  (optional so old fixtures/clients still decode). Adapter detects it with
  `git -C <projectPath> branch --show-current` (spawnSync, 2s timeout,
  silent failure → field omitted). Swift `AgentSession.branch` is `String?`.
- `scripts/fake-agent.ts` sends `branch: 'main'`.

## 58.5 Socket server threading

- Accept and per-connection read loops moved from `Task.detached` to
  dedicated OS threads. Blocking `accept`/`read` syscalls on the
  cooperative pool starved other detached tasks under parallel load
  (servers silently stopped accepting; full test suite hung ~20s).
  Verified: 10/10 full-suite runs green.

## 58.6 Fake agent

- `scripts/fake-agent.ts` now sends `session.updated` (working, bash)
  before `permission.requested`, mirroring the real adapter — the
  requesting session shows as Working instead of Idle.

## 58.7 Adapter status events

- Adapter (M9 wiring, now committed) sends `session.updated`
  working/idle on verified OpenCode signals: `chat.message`,
  `tool.execute.before`, `session.idle`/`session.working`/`session.next.*`,
  and working + tool before every `permission.asked` forward.

## 58.9 Always permission decision (post-V1)

- `always` decision added to `PermissionDecision` (`IPCMessage.swift`),
  the notification category (`ALWAYS` action), `PermissionView` (Always
  button), and the adapter mapping (→ `"always"` HTTP response). Overrides
  the original §16 note ("always exists but is not used by V1").
- Adapter test pins `decision === 'always'` → `body.response === 'always'`.

## 58.10 Session activation (session control)

- Implemented and committed (2026-08-11): clicking an OpenCode session row
  activates the owning terminal app via `SessionActivationService`
  (`NSRunningApplication.activate`), using `activationContext`
  (`{ application, pid }`) derived from the opencode process ancestry and
  carried in `session.started.payload.activationContext`.
- Activation app (e.g. Ghostty, Terminal, iTerm2) is derived and verified
  against `localizedName` before activating (`pidMismatch` guard). Works for
  any terminal, not just Ghostty. Subagent sessions are skipped during HUD
  registration.
- Full design + limitations in `docs/PLAN_session_control_codex.md`
  (app-level activation only, first-match `.app` ancestor, immutable per
  session, best-effort).

## 58.11 Subagent sessions skipped in HUD registration

- Sessions with a `parentID` (`session.created`/`session.updated` in
  `properties.info.parentID`) are not registered as HUD sessions — only
  top-level sessions appear. Permission events from subagents still flow
  through (test: `does not register subagent (child) sessions`).

## 58.12 Notification interaction polish

- Notification default-action click opens the HUD popover (no permissionId
  needed for display). HUD auto-sizes (`fittingSize` + `contentSize`).

---

# 59. Future Architecture

V1 should intentionally make V2 possible without changing the Swift core.

Future:

```text
                     ┌── OpenCode Adapter
                     │
                     ├── Claude Adapter
                     │
                     ├── Codex Adapter
                     │
                     ├── Agy Adapter
                     │
                     ├── Pi Adapter
                     │
                     └── Grok Adapter
                              │
                              ▼
                       Generic Protocol
                              │
                              ▼
                        Agent HUD Core
```

The Swift application should never need to know:

```text
"This is an OpenCode permission."
```

It should only know:

```text
"Agent X has permission Y pending."
```

This is the architectural boundary that allows future integrations without rewriting the HUD.

---

# 54. Coding-Agent Rules

When implementing this project, the coding agent must follow these rules.

### Rule 1

**Research before implementation.**

Do not assume the current OpenCode API matches this document.

---

### Rule 2

**M0 is a hard gate.**

If programmatic OpenCode permission resolution cannot be achieved, stop and report the blocker.

---

### Rule 3

Do not invent APIs.

Read:

```text
@opencode-ai/plugin
```

types and actual implementation behavior.

---

### Rule 4

Keep OpenCode-specific code inside:

```text
integrations/opencode/
```

---

### Rule 5

Keep Swift core agent-agnostic.

---

### Rule 6

Use:

```text
POSIX AF_UNIX
```

for IPC.

---

### Rule 7

Use:

```text
os.Logger
```

for logging.

---

### Rule 8

Do not introduce a database.

---

### Rule 9

Do not implement deferred features.

---

### Rule 10

Never execute commands from Agent HUD.

---

### Rule 11

Never manipulate Ghostty.

---

### Rule 12

The menu bar popover must always provide an actionable permission path.

Notifications are secondary.

---

### Rule 13

Build the fake agent before debugging the real OpenCode integration.

---

### Rule 14

Keep every milestone runnable.

At the end of each milestone:

```text
build
run
test
verify
```

before moving forward.

---

### Rule 15

Prefer small, boring, testable components over clever abstractions.

---

# 55. Recommended Implementation Order

The coding agent should follow this exact order:

```text
                    ┌──────────────────────┐
                    │ M0: OpenCode Research│ DONE — GATE PASSED
                    └──────────┬───────────┘
                               │
                         PASS / BLOCK
                               │
                               ▼
                    ┌──────────────────────┐
                    │ M1: Swift App        │
                    │ Skeleton             │
                    └──────────┬───────────┘
                               │
                               ▼
                    ┌──────────────────────┐
                    │ M2: Unix Socket      │
                    └──────────┬───────────┘
                               │
                               ▼
                    ┌──────────────────────┐
                    │ M3: State + HUD      │
                    └──────────┬───────────┘
                               │
                               ▼
                    ┌──────────────────────┐
                    │ M4: Permission UI    │
                    │ + Notifications      │
                    └──────────┬───────────┘
                               │
                               ▼
                    ┌──────────────────────┐
                    │ M5: OpenCode Adapter │
                    └──────────┬───────────┘
                               │
                               ▼
                    ┌──────────────────────┐
                    │ M6: Real Round Trip  │
                    └──────────┬───────────┘
                               │
                               ▼
                    ┌──────────────────────┐
                    │ M7: Multi-session    │
                    └──────────┬───────────┘
                               │
                               ▼
                    ┌──────────────────────┐
                    │ M8: Installation     │
                    └──────────────────────┘
```

Do not jump directly to M5.

The fake-agent path should prove the entire Swift architecture first.

---

# 56. Final Product Philosophy

Agent HUD is deliberately **not** another terminal manager.

It is a lightweight OS-level companion:

```text
Ghostty remains the workspace.
OpenCode remains the agent.
Agent HUD becomes the control surface for attention.
```

The user should be able to forget that Agent HUD exists until an agent needs them.

The ideal experience is:

```text
Coding normally
      ↓
Agent needs permission
      ↓
macOS chime
      ↓
"OpenCode · backend"
"bash: npm install"
      ↓
[ Deny ] [ Approve ]
      ↓
click Approve
      ↓
continue coding
```

No terminal switching.

No terminal scraping.

No wrapper process.

No database.

No cloud service.

No command execution by Agent HUD.

Just a small native macOS companion that turns CLI-agent interruptions into a clean OS-level interaction.

---

# 57. Milestone 9 — Session Context, Active Session Visibility & Alerts

> **Status: COMPLETE (2026-08-11).** Implemented immediate session registration, session context headers on permission cards, complete active/idle session lists, and AlertManager audio chimes.

M9 builds on the existing M0-M8 architecture without introducing new protocol
concepts or persistence.

---

## 57.1 M9 Design Principles

M9 must preserve the existing architectural boundaries:

- OpenCode-specific lifecycle/activity logic remains inside
  `integrations/opencode/`.
- Swift core remains agent-agnostic.
- `SessionStore` remains the single source of truth for session state.
- The menu bar popover remains the primary actionable permission UI.
- Notifications remain secondary.
- Agent HUD never executes commands.
- Agent HUD never controls Ghostty.
- No database or persistence is introduced.
- No new third-party dependencies are introduced.

M9 must also preserve the existing distinction between:

```text
Session state
    +
Connection state

Do not introduce disconnected as an AgentStatus.

57.2 M9a — OpenCode Lifecycle & Activity Research Gate

Before implementing session registration or status tracking, verify the actual
OpenCode 1.18.16 lifecycle and activity events.

Do not assume that:

plugin initialization == session.started

The plugin may initialize after a session already exists, or may run in a
context where session information must be obtained explicitly.

Research questions

Determine:

How the adapter obtains the current OpenCode session ID.
How the adapter obtains project/workspace information.
Whether a session already exists when the plugin initializes.
Which event(s) indicate prompt/activity start.
Which event(s) indicate the agent becomes idle.
Which event(s) indicate session termination.
Whether multiple sessions can be represented by the same plugin runtime.
Whether the observed lifecycle differs between a newly-created session and
an already-running session.
Research rule

Use the currently installed OpenCode runtime and inspect:

@opencode-ai/plugin

types, implementation, and live runtime behavior.

Do not invent event names.

If the current OpenCode release does not expose a reliable signal for one of
these states, stop and document the limitation rather than creating a
heuristic that may incorrectly represent session state.

Success criterion

A verified mapping exists for:

OpenCode runtime
      ↓
session identity
      ↓
project context
      ↓
working/activity state
      ↓
idle state
      ↓
session termination
57.3 M9b — Immediate Active Session Registration

The OpenCode adapter must register active sessions as soon as they are
discoverable after plugin initialization.

The semantic meaning of:

session.started

is:

The adapter has discovered and registered an active OpenCode session.

It does not mean:

The plugin process has initialized.

Required behavior

When the adapter starts:

OpenCode plugin initializes
        ↓
discover active session/context
        ↓
session.started
        ↓
Agent HUD
        ↓
SessionStore
        ↓
HUD displays session

This must work even when the OpenCode session existed before the plugin
finished initializing.

Payload

Example:

{
  "version": 1,
  "id": "uuid",
  "type": "session.started",
  "timestamp": "2026-08-11T00:00:00Z",
  "agent": "opencode",
  "sessionId": "ses_123",
  "payload": {
    "projectPath": "/Users/example/project",
    "displayName": "my-project"
  }
}
Tests
plugin initializes
→ active session discovered
→ session.started
→ HUD contains session

Also test:

session already exists
→ plugin initializes
→ session discovered
→ HUD contains session
57.4 M9c — Session Activity & Status

The adapter must translate verified OpenCode activity signals into the
existing generic session statuses.

V1 statuses remain:

enum AgentStatus: String, Codable {
    case working
    case idle
    case waitingForPermission
    case error
}

M9 primarily introduces reliable transitions between:

working
idle
Example lifecycle
User submits prompt
        ↓
working

Agent/tool activity
        ↓
working

Agent finishes
        ↓
idle

The exact OpenCode events must be determined during M9a.

Do not infer status from:

terminal output
Ghostty state
elapsed time alone
notification delivery
arbitrary socket inactivity
Permission interaction

If a permission is pending:

working
   ↓
waitingForPermission

When the permission is resolved:

waitingForPermission
   ↓
working

or:

waitingForPermission
   ↓
idle

depending on the verified OpenCode state.

The adapter must not blindly assume that every permission resolution means
idle.

57.5 M9d — Session Context on Permission Cards

PermissionView must clearly identify the session that owns the permission.

The permission card must display:

session.displayName
session.projectPath

before the permission details.

Example:

┌──────────────────────────────────────┐
│ 🟢 my-project                       │
│ /Users/me/projects/my-project        │
│                                      │
│ Permission required                  │
│                                      │
│ bash                                 │
│ npm install                          │
│                                      │
│ [ Deny ]                 [ Approve ] │
└──────────────────────────────────────┘
Requirements

The card must remain understandable if:

multiple sessions have pending permissions,
notifications have disappeared,
the user opens the HUD later,
several projects have similar permission requests.

The session identity must come from the associated sessionId.

Do not infer session identity from:

command
project name alone
notification title
connection order
57.6 M9e — Complete Active Session List

HUDView must display all currently connected sessions in a dedicated
session section.

Example:

┌─────────────────────────────────────┐
│ Agent HUD                       ⚙  │
├─────────────────────────────────────┤
│                                     │
│ Sessions                            │
│                                     │
│ 🟢 backend       Working             │
│    /Users/me/backend                │
│                                     │
│ ⚪ frontend      Idle                │
│    /Users/me/frontend               │
│                                     │
│ 🟢 research      Working             │
│    /Users/me/research               │
│                                     │
├─────────────────────────────────────┤
│ Permission Required                 │
│                                     │
│ 🟢 backend                          │
│ bash: npm install                   │
│                                     │
│ [ Deny ]              [ Approve ]  │
└─────────────────────────────────────┘
Session indicators

Use:

working → green indicator
idle    → gray indicator

For:

waitingForPermission

the permission attention state should take precedence visually.

Complete list requirement

If three sessions are connected:

A
B
C

all three must appear.

Do not display only:

the currently active session,
the session with a permission,
the most recently updated session.
57.7 M9f — Session vs Connection State

Keep connection state separate from AgentStatus.

Conceptually:

AgentSession
    │
    ├── status
    │     ├── working
    │     ├── idle
    │     ├── waitingForPermission
    │     └── error
    │
    └── connection
          ├── connected
          └── disconnected

Do not add:

AgentStatus.disconnected

When the connection disappears:

connection = disconnected

Existing permission cleanup rules continue to apply.

The HUD must never display an actionable permission whose owning connection
is no longer valid.

57.8 M9g — Permission Notification

When a new permission.requested event is accepted by the coordinator,
NotificationManager must create a macOS notification.

Notification title:

OpenCode · [project-name]

Example:

OpenCode · backend

Notification body should contain enough information to identify the request,
for example:

bash: npm install
/Users/me/backend

The notification must use:

permissionId

as its request identifier.

Existing notification actions remain:

Approve
Deny
57.9 M9h — Permission Audio Alert

A new permission request must produce an audio alert.

For V1:

NSSound.beep()

is sufficient.

However, audio playback must be isolated behind an abstraction.

Recommended:

AgentHUDCoordinator
        │
        ├── NotificationManager
        │
        └── AlertManager
                │
                └── NSSound.beep()

Example:

final class AlertManager {
    func playPermissionAlert() {
        NSSound.beep()
    }
}

Do not call NSSound.beep() directly throughout the application.

This keeps future support for:

configurable sounds
mute
different alert types
alert preferences

outside the coordinator.

57.10 M9i — Menu Bar Attention State

When at least one permission is pending:

HUD attention = true

The menu bar icon must enter an attention state.

The exact visual representation should remain a UI implementation detail.

Do not make an emoji such as:

🛡️!

part of the protocol or state model.

Use a semantic state:

enum HUDAttentionState {
    case normal
    case permissionRequired
}
Priority

Permission attention takes precedence over normal activity indicators.

Example:

working session
    → normal icon

permission pending
    → attention icon

The attention state remains active while at least one permission is pending.

After the final pending permission reaches a terminal state:

attention → normal
57.11 M9j — Alert Deduplication

A permission request must produce:

one notification
one audio alert

per unique:

permissionId

If the same permission event is received again:

permission.requested(per_123)
permission.requested(per_123)

the second event must not produce:

another notification
another audio alert
another permission entry

Instead:

ignore duplicate

This uses the same permission identity rule already established in V1.

Deduplication must never be based on:

command
patterns
tool
description

Only:

permissionId

is authoritative.

57.12 M9k — Multiple Simultaneous Permissions

Multiple different permissions must remain independently actionable.

Example:

session A → permission A
session B → permission B
session C → permission C

The HUD must display all pending permissions.

Resolving A must not affect B or C.

Example:

Approve A

results in:

A → terminal state
B → pending
C → pending

The menu bar attention state remains active while B or C is pending.

57.13 M9l — Notification-Unavailable Path

Notifications remain secondary.

If notification authorization is denied:

permission.requested
        ↓
HUD permission appears
        ↓
audio alert may play
        ↓
menu bar attention state
        ↓
Approve / Deny from HUD

The permission must remain fully actionable.

M9 must not introduce any dependency on notification delivery.

Test:

notifications denied
→ permission still appears in HUD
→ Approve works
→ Deny works
57.14 M9m — Session Termination Cleanup

When a session terminates:

session.ended

the HUD must:

Remove or mark the session according to the existing V1 lifecycle policy.
Cancel all pending permissions belonging to that session.
Remove associated notifications.
Ensure no stale Approve/Deny action remains valid.
Leave unrelated sessions untouched.

Example:

A pending
B pending

session A ends

A → cancelled
B → pending

The menu bar attention state remains active because B still has a pending
permission.

57.15 M9n — TDD Test Matrix

M9 implementation must begin with tests for state and event behavior before
the final UI wiring.

Session registration
plugin initializes
→ session discovered
→ session.started
→ session appears in SessionStore
Existing session
session already exists
→ plugin initializes
→ session discovered
→ session appears in HUD
Multiple sessions
A starts
B starts
C starts

→ A, B, C all appear
Status transitions
A working
→ green indicator

A idle
→ gray indicator

B working
→ green indicator
Permission context
permission.requested(session=A)
→ permission card displays A's displayName
→ permission card displays A's projectPath
Notification
permission.requested(per_123)
→ exactly one notification
→ notification title identifies project
Audio
permission.requested(per_123)
→ exactly one alert invocation
Duplicate permission
permission.requested(per_123)
permission.requested(per_123)

→ one permission
→ one notification
→ one audio alert
Multiple permissions
per_123
per_456

→ both remain independently actionable
Resolution
Approve per_123

→ per_123 terminal
→ per_456 remains pending
→ attention remains active
Final resolution
Approve per_123
Approve per_456

→ no pending permissions
→ attention clears
Notification disabled
notification authorization denied

→ HUD permission remains visible
→ HUD Approve works
→ HUD Deny works
Session termination
session A ends

→ A permissions cancelled
→ A removed/closed according to lifecycle policy
→ B remains unaffected
57.16 M9o — Multi-Session Integration Test

Run:

OpenCode session A
OpenCode session B
OpenCode session C

Verify:

Agent HUD
├── A
├── B
└── C

Then:

A → working
B → idle
C → working

Verify the HUD displays:

🟢 A
⚪ B
🟢 C

Then trigger:

A → permission

Verify:

notification: OpenCode · A
audio alert
attention icon
permission card identifies A

Then trigger:

B → permission

Verify:

A permission remains
B permission appears
both remain independently actionable

Resolve A.

Verify:

A permission disappears
B permission remains
attention remains active

Resolve B.

Verify:

no pending permissions
attention clears

Finally terminate A.

Verify:

A disappears
B/C remain unaffected
57.17 M9 Success Criteria

M9 is complete when all of the following are true:

 M9a: OpenCode lifecycle/activity behavior verified against the current
runtime.
 M9b: Active sessions are registered immediately after adapter
initialization/discovery.
 Existing sessions can be represented even if they predate plugin
initialization.
 Session identity is derived from OpenCode session context.
 Project path is associated with the correct session.
 Working/idle state is based on verified OpenCode signals.
 Session status remains separate from connection status.
 Permission cards display session name.
 Permission cards display project path.
 HUD displays all connected sessions.
 Working sessions have a green indicator.
 Idle sessions have a gray indicator.
 Pending permissions visibly override normal activity state.
 New permissions generate one macOS notification.
 Notification title identifies the OpenCode project.
 New permissions generate one audio alert.
 Menu bar enters semantic permission-attention state.
 Duplicate permission events do not duplicate notifications.
 Duplicate permission events do not duplicate audio alerts.
 Multiple simultaneous permissions remain independent.
 Resolving one permission does not affect another.
 Notification-disabled mode remains fully actionable.
 Session termination cleans up its pending permissions.
 Session termination does not affect unrelated sessions.
 All M9 TDD tests pass.
 Three simultaneous OpenCode sessions pass the integration test.
 No new database, dependency, or protocol concept was introduced.
57.18 Recommended Implementation Order

The coding agent should follow this exact order:

                    ┌────────────────────────────┐
                    │ M9a: Research              │
                    │ OpenCode lifecycle/events  │
                    └─────────────┬──────────────┘
                                  │
                                  ▼
                    ┌────────────────────────────┐
                    │ M9b: Session Registration  │
                    │ + tests                    │
                    └─────────────┬──────────────┘
                                  │
                                  ▼
                    ┌────────────────────────────┐
                    │ M9c: Activity + Status      │
                    │ + tests                    │
                    └─────────────┬──────────────┘
                                  │
                                  ▼
                    ┌────────────────────────────┐
                    │ M9d: Permission Context    │
                    │ + session list             │
                    └─────────────┬──────────────┘
                                  │
                                  ▼
                    ┌────────────────────────────┐
                    │ M9e: Notifications          │
                    │ + deduplication             │
                    └─────────────┬──────────────┘
                                  │
                                  ▼
                    ┌────────────────────────────┐
                    │ M9f: AlertManager           │
                    │ + audio                     │
                    └─────────────┬──────────────┘
                                  │
                                  ▼
                    ┌────────────────────────────┐
                    │ M9g: Attention State        │
                    │ + cleanup                   │
                    └─────────────┬──────────────┘
                                  │
                                  ▼
                    ┌────────────────────────────┐
                    │ M9h: Multi-session          │
                    │ Integration Test            │
                    └────────────────────────────┘

Do not begin with UI changes before M9a has established the real OpenCode
lifecycle/activity signals.

57.19 M9 Non-Goals

Do not implement:

custom notification sounds
notification preferences
sound settings UI
session persistence
session history
database
session search
session grouping
subagent hierarchy
tool lifecycle visualization
remote sessions
cloud synchronization
heartbeat protocol
new protocol message types
terminal/Ghostty integration

These remain deferred.

57.20 M9 Architectural Outcome

After M9, the runtime model becomes:

                    OpenCode
                       │
                       │ verified lifecycle/events
                       ▼
              OpenCode Adapter
                       │
          ┌────────────┼─────────────┐
          │            │             │
          ▼            ▼             ▼
      Session       Status       Permission
      Context       Updates       Requests
          │            │             │
          └────────────┼─────────────┘
                       │
                 Unix Socket
                       │
                       ▼
                Agent HUD Core
                       │
              ┌────────┼─────────┐
              │        │         │
              ▼        ▼         ▼
          Session   Permission  Alerts
            HUD       HUD       │
              │        │        ├── Notification
              │        │        └── Audio
              │        │
              └────────┴───────────┐
                                   ▼
                              User Action
                                   │
                                   ▼
                            permission.resolve
                                   │
                                   ▼
                              OpenCode

The core principle remains:

Ghostty remains the workspace.
OpenCode remains the agent.
Agent HUD becomes the attention and permission control surface.

M9 should make Agent HUD useful continuously, rather than only when a
permission request occurs.

---

# 60. Milestone 10 — OpenCode Question State Notifications

> **Status: IMPLEMENTED (2026-08-11). M10b-h done (TDD, suites green). M10a live
> re-verify pending — run once against a live opencode session before calling
> this milestone complete.**
>
> **Goal:** When OpenCode's `question` tool asks the user a question, Agent HUD
> surfaces it in a macOS notification (and the HUD popover) alongside
> permissions, and relays the user's answers back to OpenCode via the
> question reply API.

The `question` tool is the second "needs the user" path in OpenCode after
permissions. Today (M0-M9 + post-V1), the HUD only notices permission
requests; a pending question keeps the agent silently blocked in the TUI.
M10 closes that gap with the same architectural pattern as permissions:
observer event → socket → HUD (popover + notification) → user answer →
socket → HTTP reply → OpenCode.

---

## 60.1 Design principles

M10 preserves every existing boundary:

- OpenCode-specific translation lives in `integrations/opencode/`.
- Swift core stays agent-agnostic (a "question" is generic: any agent can
  ask the user a question with options — same category as Permission).
- The menu bar popover remains the primary actionable surface; the
  notification is secondary (plan §26/§12).
- Agent HUD never executes commands, never controls the terminal.
- No database, no persistence, no new third-party dependencies,
  no new protocol *concepts* beyond the generic Question.

## 60.2 M10a — OpenCode question research (DONE, verified 2026-08-11)

Sources: `opencode.ai/docs/tools/#question`, `@opencode-ai/sdk` + `@opencode-ai/plugin`
1.18.16 types (installed, same version as the `opencode 1.18.16` binary), and
the opencode GitHub source (`packages/opencode/src/question/index.ts`,
`packages/opencode/src/tool/question.ts`, `packages/opencode/src/bus/index.ts`).

### 60.2.1 The question tool

The LLM calls a `question` tool with a list of questions. Each question:

```ts
QuestionInfo = {
  question: string;                       // complete question
  header: string;                         // short label (max 30 chars)
  options:  Array<{ label: string;        // display text (1-5 words)
                     description: string }>;
  multiple?: boolean;                     // allow selecting many options
  custom?: boolean;                       // allow typing a custom answer
}
```

One tool call carries **multiple questions**. The reply is one answer per
question, in order: `QuestionAnswer = Array<string>` (selected labels).

### 60.2.2 Live event (same bus as permission)

The tool's `execute` calls the Question service's `ask()`, which publishes a
**bus event** — the same bus the plugin `event` hook already subscribes to
(verified for `permission.asked` in M0):

```json
{
  "type": "question.asked",
  "properties": {
    "id": "que_...",
    "sessionID": "ses_...",
    "questions": [
      { "question": "...", "header": "...",
        "options": [ { "label": "A", "description": "..." } ],
        "multiple": false, "custom": true }
    ],
    "tool": { "messageID": "msg_...", "callID": "call_..." }
  }
}
```

`id` is `que_...` checked. **SDK 1.18.16 types are current** (SDK == binary
version, unlike the stale 1.15 types M0 hit). The v2 wire-protocol event
(`question.v2.asked`) is normalized by the client/server layer to
`question.asked` with the identical `properties`; the in-process bus and the
plugin `event` hook use `question.asked` — same name the binary strings and
the TUI store switch on.

### 60.2.3 Reply / reject events

```json
{ "type": "question.replied",
  "properties": { "sessionID": "ses_...", "requestID": "que_...",
                  "answers": [["A"]] } }

{ "type": "question.rejected",
  "properties": { "sessionID": "ses_...", "requestID": "que_..." } }
```

### 60.2.4 HTTP reply API (authoritative, verified in SDK types)

Non-deprecated `client.question` methods (both present on `createOpencodeClient`):

```ts
await client.question.reply({ requestID, answers });   // answers: Array<Array<string>>
await client.question.reject({ requestID });
```

- `reply` resolves the pending question; answered questions return to the
  model as `User has answered your questions: ...` (tool output includes the
  chosen labels).
- `reject` fails the tool: "The user dismissed this question" (RejectedError).
- No permission-gate involved: replying to a question is **not** the permission
  reply API. The request id is `que_...`, never `per_...`.

### 60.2.5 No timeout (matches §19)

Pending questions wait indefinitely until replied, rejected, session ends, or
process exits (source: the Question service stores a `Deferred` per request and
fails them on the instance finalizer). So the HUD imposes no independent
expiry — the TUI dialog stays the fallback path if the HUD is absent.

### 60.2.6 Permission interplay

By default the `question` tool is `allow` → executes directly → emits
`question.asked` (no `permission.asked`). If the user configures
`"question": "ask"`, a `permission.asked` (tool = `question`) fires **first**
and is handled by the existing HUD permission path; only after approval does
the tool run and emit `question.asked`. The two paths are independent.
Because HUD's question forward must not be gated on anything, the adapter does
no extra filtering — OpenCode itself decides who reaches the HUD.

### 60.2.7 Live-verify rule

M10a is desk-verified (SDK types == binary version, source-confirmed bus
event, tool implementer confirms the buffer). Before implementation,
**re-verify live once** on a real prompt (like M0); the event name or
`properties` shape is the only thing that can invalidate this milestone. If
the live shape differs, update §60.2.2 before coding.

## 60.3 Protocol additions

Two messages mirroring the permission pair (§15-§16). Swift core stays
generic: the concept is "an agent asked the user a question".

### question.requested  (inbound, HUD-dir)

```json
{
  "version": 1, "id": "uuid", "type": "question.requested",
  "timestamp": "2026-08-11T00:00:00Z", "agent": "opencode",
  "sessionId": "ses_...",
  "payload": {
    "questionId": "que_...",
    "tool": "question",
    "questions": [
      { "header": "Framework",
        "question": "Which framework should I use?",
        "options": [ { "label": "SwiftUI", "description": "…" },
                     { "label": "AppKit", "description": "…" } ],
        "multiple": false, "custom": true }
    ]
  }
}
```

Optional fields (`tool`, and each question's `multiple`/`custom`) default
safely; `questions` may be empty (`[]` → no-op / treated as resolved).

### question.resolve  (outbound decision)

```json
{
  "version": 1, "id": "uuid", "type": "question.resolve",
  "timestamp": "2026-08-11T00:00:01Z", "agent": "agenthud",
  "sessionId": "ses_...",
  "payload": {
    "questionId": "que_...",
    "decision": "answer" | "reject",
    "answers": [ ["SwiftUI"], [] ]
  }
}
```

Mapping (adapter):

| HUD `decision` | OpenCode HTTP call |
|:---------------|:-------------------|
| `answer`       | `client.question.reply({ requestID: que_..., answers })` |
| `reject`       | `client.question.reject({ requestID: que_... })` |

`answers` is parallel to `questions`; an empty inner array means the user
skipped that question (tool output renders it "Unanswered" — valid).

## 60.4 OpenCode adapter (change list)

Live event `question.asked` (confirmed §60.2.2):

```ts
app.event("question.asked", async (event) => {
  const p = event.properties;
  if (!p?.id || !p?.sessionID || !Array.isArray(p.questions)) {
    console.error("[AgentHUD Plugin] Invalid question.asked payload", event);
    return;
  }
  hudClient.sendSessionUpdated(p.sessionID, "working", "question");
  hudClient.sendQuestionRequested(p.sessionID, p.id, p.questions);
});
```

Decision side (on `question.resolve`):

```ts
if (decision === "answer") {
  await client.question.reply({ requestID: questionId, answers });
} else {
  await client.question.reject({ requestID: questionId });
}
```

Failure semantics (§19/§36 carry over): if the HUD socket is down, the
adapter does nothing with `question.asked` — the request stays pending in
OpenCode core and the TUI question dialog remains the user's path. Never
invent an answer.

SDK-staleness guard: the installed SDK 1.18.16 declares both
`question.reply`/`question.reject` on `client.question` (verified in the
SDK `sdk.gen.d.ts` — the v1 `client.question` namespace, same one
`createOpencodeClient` exposes to plugins; the plugin input type
`OpenCodePluginInput.client` in `adapter.ts` must be widened to include
these two methods). If a future SDK removes them, compile-time error shows
up immediately (same exposure the permission path already has with
`postSessionIdPermissionsPermissionId`).

## 60.5 Swift — model & state machine

New agent-agnostic model types (parallel to `PermissionRequest`/`PermissionState`):

```swift
enum QuestionState: String, Codable, Sendable, Equatable {
    case pending
    case answered
    case rejected
    case expired      // owning connection disappeared
    case cancelled    // owning session ended
}

struct QuestionOption: Identifiable, Codable, Sendable, Equatable, Hashable {
    let label: String
    let description: String
    var id: String { label }
}

struct QuestionItem: Identifiable, Codable, Sendable, Equatable, Hashable {
    let question: String
    let header: String
    let options: [QuestionOption]
    var multiple: Bool
    var custom: Bool
    var id: String { header + question } // display-only
}

struct QuestionRequest: Identifiable, Codable, Sendable, Equatable {
    var id: String { questionId }
    let questionId: String
    let sessionId: String
    let tool: String?
    let questions: [QuestionItem]
    var state: QuestionState
    let timestamp: Date
    let connectionID: Int
}
```

Transitions (mirror `PermissionState` §17): from `pending` only to
`answered | rejected | expired | cancelled`; no terminal→terminal.

## 60.6 SessionStore

- `.questionRequested`: dedup by `questionId` (ignore repeats; no second
  notification/alert/entry). Unknown session: still record (permission path
  precedent §M9) and resolve via connection.
- `.questionResolve`: resolve if `pending`; first decision wins; no-op
  otherwise.
- `session.ended`: every pending question of that session → `cancelled`,
  remove its notification.
- connection disconnect: every pending question of that connection →
  `expired`.
- `statusIconName`/attention: pending permission **or** pending question →
  attention state.

## 60.7 Coordinator

- Route inbound `.questionRequested` → `store.handleMessage`, then if new:
  `notificationManager.postQuestionNotification` + `alertManager.playPermissionAlert()`
  (reuse until AlertManager grows a dedicated question chime — deferred).
- `resolveQuestion(id:decision:answers:)` → `store.resolveQuestion`, send
  `question.resolve` over the owning connection, remove notification.
- `notificationManager.onQuestionResolve` closure wired like
  `onResolve` (§29).

## 60.8 Notifications

New `QUESTION` category (id `QUESTION`). Actions are **fixed slots**, mapped
at decode time to the actual question (macOS categories are static; the app
decides which slot is meaningful per request):

- `QUESTION_ANSWER_0` … `QUESTION_ANSWER_3` — quick-answer slots. Valid only
  when `questions.count == 1`, that question is **single-select**
  (`multiple == false`), and it has ≤ 4 options: slot `i` answers with the
  `i`-th option label. Otherwise the action is ignored (falls through to
  opening the HUD).
- default body click / open → opens the HUD popover for full answering
  (any multi-question, multi-select, or custom answer path).

Body:

```text
OpenCode · my-project

Framework — Which framework should I use?
  1. SwiftUI
  2. AppKit

[Open in HUD]  [+ more]
```

- Identifier = `questionId` (so a reply can remove the delivered banner).
- One notification + one alert per unique `questionId` (dedup, §M9j pattern).
- Remove the banner when resolved (`removeDeliveredNotifications([questionId])`).

## 60.9 HUD popover (primary)

Question cards under a "Questions" section above permissions (attention
state = highest priority): session context header (displayName + project
path, §M9d), `header`, the question text, the options as a select list
(single-select radio / multi-select checkboxes / custom free-text field when
`custom`), a **Reject/Dismiss** button, and **Submit/Answer**.
No layout is dictated; the state the view reads is the tested surface.

## 60.10 Menu bar attention

Reuse `HUDAttentionState` (§M9i): `permissionRequired`→true when *any*
permission **or** question is pending. Falls back to normal when none pending.

## 60.11 Races & cleanup (mirror §18)

- Duplicate `questionId` → ignored.
- Two answers for one question → first wins.
- `question.resolve` racing `session.ended` / disconnect → store resolves
  then cancels/expires only what remains pending.
- Client disconnect while pending → `expired`, never actionable.
- Notification action for a stale question (no matching pending request) →
  ignored.

## 60.12 TDD test matrix (M10 must start with tests)

| Area | Test pins |
|:-----|:----------|
| Protocol | `question.requested` decode round-trip; missing `questionId` rejected; `questions` missing/empty handled; `question.resolve` encode (answer + reject); bad `decision` rejected |
| State machine | pending→answered / pending→rejected / terminal→X rejected; duplicate `questionId` ignored |
| Store | question.requested adds; session.ended cancels that session's questions (others untouched); disconnect expires by connection; resolve removes from attention |
| Notifications | one notification per `questionId`; quick-answer slot `i` maps to `answers=[["opts[i].label"]]`; invalid slot ignored; banner removed on resolve; notification-disabled → HUD-only path works |
| Adapter (TS) | `question.asked` → `question.requested` over socket; `answer`→`question.reply({requestID,answers})`; `reject`→`question.reject`; socket down → no forward, no invented answer |
| Race | first answer wins; stale notification ignored; session.ended racing an answer |
| Fake agent | hello → session.started → question.requested → resolve(answer) → question.resolve over socket (extend `scripts/fake-agent.ts`) |

Golden fixtures in `Tests/Fixtures/` for `question.requested` /
`question.resolve` (committed once, human-reviewed).

## 60.13 Success criteria (M10 complete when all true)

- [ ] M10a live re-verify done; §60.2.2 matches reality
- [ ] `question.asked` → HUD notification + popover card + attention state
- [ ] Single-question single-select ≤4 options answerable from the banner
- [ ] Full answering (multi-question / multi-select / custom) via HUD
- [ ] Answer → `question.reply`; Dismiss → `question.reject`; opencode
      receives both end-to-end
- [ ] Deny-path equivalent: notification-disabled mode fully actionable
- [ ] Duplicate `questionId` → single notification, single alert
- [ ] session.ended cancels its questions; disconnect expires them
- [ ] First-answer-wins on races
- [ ] Full Swift test suite green + adapter `node --test` green
- [ ] No new database/dependency; protocol concept stays generic (Question)
- [ ] Fake-agent end-to-end question round trip passes

## 60.14 Non-goals (deferred)

Free-text answer entry from the banner (HUD only), multi-select from the
banner, dynamic per-notification action buttons, option `description`
rendering in the banner body, question answer history, a dedicated question
chime, persistence, terminal interaction, custom notification sounds.

## 60.15 Recommended implementation order

TDD throughout, milestone gate (§ AGENTS.md) after each step:

```text
M10a  re-verify live question.asked (research, no code)
  ↓
M10b  Protocol: question.requested / question.resolve + fixtures
  ↓
M10c  Swift model + state machine + SessionStore (TDD)
  ↓
M10d  Coordinator + notification (QUESTION category, quick-answer slots)
  ↓
M10e  HUD question card (popover primary path)
  ↓
M10f  OpenCode adapter: translation + reply/reject mapping (TS tests)
  ↓
M10g  fake-agent question round trip (integration)
  ↓
M10h  real opencode round trip + multi-question bath
```
