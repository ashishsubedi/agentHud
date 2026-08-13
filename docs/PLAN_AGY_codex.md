# Milestone 10 — Antigravity CLI (AGY) Integration Research & Feasibility

> **Status: PLANNED (2026-08-11).**
>
> **Target:** Google Antigravity CLI (`agy`)
>
> **Goal:** Determine whether Agent HUD can integrate with Antigravity CLI as a second agent adapter without modifying the Agent HUD Swift core.
>
> **Important:** M10 is a research/feasibility milestone first. Do not implement the AGY adapter until the permission interception and resolution path has been experimentally verified.

---

# 58.5 Key Findings & Updates (2026-08-13)

> These findings supersede any plan text that assumed an ephemeral hook
> connection can own session registration.

## Session-row flash — root cause

A session's row in the HUD is owned by **live socket connections**
(`connectionIDs`). The AGY daemon is the session's persistent owner, but the
original daemon had **no reconnect**. After an Agent HUD restart the socket
dropped the daemon's connection; the daemon kept its pid file and ran as a
zombie, so `spawnDaemonIfNeeded` never replaced it. Every subsequent tool
call opened an ephemeral connection that re-sent `session.started` (row
appears) and closed ~25 ms later (row removed — no other live connection).
Result: the HUD row flashed on every tool call for the rest of the AGY
session.

## Fix (verified 2026-08-13)

1. **Daemon reconnect + re-register** (`integrations/agy/src/daemonRunner.ts`):
   a socket drop is **not** ownership loss. Reconnect with backoff
   (500 ms → 15 s) and re-send `session.started` + `session.updated` on every
   reconnect. Ownership is still defined only by the pid file; parent-death
   and inactivity exit paths are unchanged. `daemon.ts` now rejects on
   close-before-handshake so a dropped handshake cannot hang the reconnect
   loop.
2. **HUD disconnect debounce** (`SessionStore` + `Coordinator`): never remove
   a session the instant its last connection drops. A debounce window
   (default 3000 ms, configurable) covers the drop → reconnect gap; any
   `session.started` / `session.updated` / `session.ended` cancels the pending
   cleanup. Pending permissions/questions on a dropped connection still
   expire immediately (debounce affects session removal only).
3. **Store write-back** (bug found during the fix): the debounce branch must
   write the connection-removed session back into the store, or the cleanup
   task's `connectionIDs.isEmpty` check is always false and the session leaks
   forever.

## Test gaps that let the regression escape

- No test drove a **server dropping the daemon's socket**; every prior daemon
  test either kept the daemon's connection alive or tested an exit path.
- The debounce was exercised directly on `SessionStore` with an explicit
  `debounceMs`, never through the Coordinator — production never passed
  `debounceMs > 0`, so the store tests passed while the production path still
  removed sessions instantly.
- The debounce-preserve test always re-registered before the debounce fired,
  so it never asserted eventual removal; the write-back bug was invisible.

## Regression pins

- `test/daemon.test.ts`: `re-registers the session after the HUD socket drops
  (reconnect, no session flash)` — asserts `session.started` is sent once per
  connection across a drop/reconnect and the daemon stays alive.
- `CoordinatorTests.swift`: `sessionSurvivesTransientDisconnectUntilReRegister`
  — end-to-end through the real socket: drop → gap → re-register must not
  remove the row.

---

# 58. M10 Objective

Extend Agent HUD's agent-agnostic architecture to support:

```text
                    ┌── OpenCode Adapter
                    │
                    └── AGY Adapter
                              │
                              ▼
                       Generic HUD Protocol
                              │
                              ▼
                         Agent HUD Core
```

The desired final flow is:

```text
Ghostty
   │
   └── agy
         │
         │ permission request
         ▼
   AGY Adapter
         │
         │ Unix Domain Socket
         ▼
    Agent HUD
         │
         ├── macOS notification
         ├── audio alert
         └── HUD popover
                 │
             Approve / Deny
                 │
                 ▼
            AGY Adapter
                 │
                 ▼
            AGY permission
```

The AGY integration must preserve the existing Agent HUD philosophy:

* Ghostty remains untouched.
* Agent HUD never controls the terminal.
* Agent HUD never executes commands.
* AGY remains responsible for executing tools.
* AGY-specific behavior remains inside `integrations/agy/`.
* Swift core remains completely agent-agnostic.
* Existing OpenCode integration must remain unaffected.

---

# 59. Why M10 Requires a Research Gate

Antigravity CLI currently exposes a permission system where `request-review`
pauses actions and asks the user for approval. It also supports other modes
such as `proceed-in-sandbox`, `always-proceed`, and `strict`.

The CLI also exposes a plugin system containing:

```text
plugin.json
hooks.json
skills/
agents/
mcp_config.json
```

and installed plugins are staged under:

```text
~/.gemini/antigravity-cli/plugins/<plugin_name>/
```

according to the current documentation.

However, these facts alone do **not** prove that a plugin hook can:

1. observe a permission request,
2. identify the session,
3. identify the requested action,
4. prevent the native prompt from resolving independently,
5. receive an external decision,
6. programmatically approve/deny the original request.

Therefore:

> **Do not assume AGY has an equivalent of OpenCode's verified HTTP permission-resolution API.**

M10 must establish this experimentally.

---

# 60. M10a — Install & Environment Verification

Verify the actual AGY installation used for development.

Run:

```bash
command -v agy
agy --version
agy --help
agy plugin --help
```

Record:

```text
agy version
macOS version
architecture
installation path
authentication method
```

The official Google documentation currently describes installation through
the Antigravity CLI installer and recommends verifying with `agy --version`.

### Success criterion

A reproducible AGY environment exists:

```text
agy
 ├── version recorded
 ├── authenticated
 ├── interactive TUI works
 └── permission prompts work
```

Do not proceed using an unknown or outdated AGY version.

---

# 61. M10b — Establish Baseline Permission Behavior

Before touching plugins, determine how AGY behaves normally.

Use a clean test repository:

```text
/tmp/agent-hud-agy-test/
```

Launch:

```bash
cd /tmp/agent-hud-agy-test
agy
```

Keep the default permission mode:

```text
request-review
```

The current documentation describes `request-review` as the default mode
where actions such as terminal commands and file operations can pause for
user approval.

Trigger several permission types.

At minimum test:

```text
terminal command
file creation
file modification
file deletion
external/network operation
```

Record:

```text
permission UI
permission text
tool name
command
path
session/conversation identifier
whether the request blocks execution
whether the request can remain pending
```

Do not use:

```text
--dangerously-skip-permissions
```

during these tests because that explicitly disables permission prompts.

### Deliverable

Create:

```text
docs/M10_FINDINGS.md
```

containing the observed permission behavior.

---

# 62. M10c — Discover AGY Plugin & Hook API

Inspect the actual AGY plugin system.

Current documentation indicates plugins may provide:

```text
plugin.json
hooks.json
skills/
agents/
mcp_config.json
```

and are automatically discovered by Antigravity after installation.

Determine:

1. Where global plugins are loaded from.
2. Where workspace plugins are loaded from.
3. Exact `plugin.json` schema.
4. Exact `hooks.json` schema.
5. Available hook/event names.
6. Hook input payloads.
7. Hook output/return semantics.
8. Whether hooks execute before or after tool execution.
9. Whether hooks can block execution.
10. Whether hooks can modify a pending permission.
11. Whether hooks receive a unique request ID.
12. Whether hooks receive a session/conversation ID.
13. Whether hooks receive tool/command/path information.
14. Whether hooks can communicate asynchronously with another process.

Use the actual installed AGY version as the authority.

Do not rely solely on documentation examples.

---

# 63. M10d — Permission Hook Experiment

Create a minimal AGY plugin:

```text
integrations/agy-research/
├── plugin.json
└── hooks.json
```

The plugin should do nothing except observe events and record their payloads
for the duration of the experiment.

The research plugin must:

* not execute commands,
* not modify the user's project,
* not change permission decisions,
* not introduce Agent HUD yet.

Trigger:

```text
permission.requested
```

equivalent behavior through AGY.

Record every hook/event that fires.

### Required evidence

For each relevant event record:

```json
{
  "event": "...",
  "payload": {},
  "timestamp": "...",
  "phase": "before/after/unknown"
}
```

Determine whether AGY exposes a permission lifecycle comparable to:

```text
permission.requested
permission.resolve
```

---

# 64. M10e — Permission Interception Gate

This is the primary M10 gate.

Determine whether a plugin can intercept the actual permission decision.

The desired capability is:

```text
AGY
 ↓
permission requested
 ↓
plugin intercepts
 ↓
native AGY request remains pending
 ↓
external Agent HUD decision
 ↓
plugin applies decision
 ↓
AGY continues/rejects
```

Test whether the plugin can:

```text
pause
approve
deny
```

the original permission programmatically.

### Gate A

Can the plugin observe the permission before execution?

```text
YES / NO
```

### Gate B

Can the plugin prevent the normal AGY approval UI from independently
resolving the request?

```text
YES / NO
```

### Gate C

Can the plugin programmatically approve the pending request?

```text
YES / NO
```

### Gate D

Can the plugin programmatically deny the pending request?

```text
YES / NO
```

### Gate E

Can the decision be associated with the exact request?

```text
YES / NO
```

### Gate F

Does the mechanism work without terminal automation?

```text
YES / NO
```

---

# 65. M10f — External Decision Experiment

Only proceed if M10e indicates a viable interception mechanism.

Build a minimal external decision bridge:

```text
AGY
 │
 ▼
research plugin
 │
 ▼
temporary local IPC
 │
 ▼
test controller
 │
 ├── approve
 └── deny
```

Do not integrate with Agent HUD yet.

The test controller should manually issue:

```text
approve
```

or:

```text
deny
```

and verify that the original AGY request is resolved.

### Success criterion

The following must work:

```text
AGY permission
      ↓
plugin
      ↓
external decision
      ↓
AGY continues
```

and:

```text
AGY permission
      ↓
plugin
      ↓
external denial
      ↓
AGY rejects/fails cleanly
```

---

# 66. M10g — Determine AGY Session Identity

Agent HUD requires a stable:

```text
sessionId
```

Determine what AGY considers a session.

Investigate:

```text
conversation ID
thread ID
workspace ID
process ID
session ID
```

Do not assume that the AGY TUI process PID is the session identity.

The adapter needs a stable identifier that can safely map:

```text
permission
      ↓
session
      ↓
project
```

### Required properties

The identifier should:

* remain stable for the lifetime of a conversation/session,
* distinguish simultaneous AGY sessions,
* be available to hooks or plugin code,
* be available when permission events occur.

---

# 67. M10h — Session Context Discovery

Determine how to obtain:

```text
projectPath
displayName
sessionId
```

The target generic representation remains:

```swift
AgentSession
```

with:

```swift
let id: String
let agent: String
let projectPath: String?
var displayName: String
var status: AgentStatus
```

The AGY adapter must translate its native session context into these generic
fields.

Do not add AGY-specific fields to the Swift model.

---

# 68. M10i — AGY Working / Idle State

Determine whether AGY exposes reliable lifecycle/activity events.

The adapter should ideally support:

```text
working
idle
waitingForPermission
error
```

Investigate:

```text
prompt submitted
agent started
tool started
tool completed
agent completed
permission requested
permission resolved
session ended
```

Do not infer state from:

```text
terminal output
TUI rendering
process CPU usage
arbitrary timers
socket inactivity
```

unless no official/runtime event exists and the limitation is explicitly
documented.

---

# 69. M10j — Permission Payload Mapping

If permission interception is feasible, establish the generic mapping:

```text
AGY
 ↓
Generic Agent HUD
```

Target:

```json
{
  "version": 1,
  "id": "uuid",
  "type": "permission.requested",
  "timestamp": "...",
  "agent": "agy",
  "sessionId": "...",
  "payload": {
    "permissionId": "...",
    "tool": "...",
    "description": "...",
    "command": "...",
    "workingDirectory": "..."
  }
}
```

Determine which fields AGY actually provides.

Do not fabricate missing values.

If AGY does not provide a field:

```text
null
```

or derive it only from a verified session context source.

---

# 70. M10k — Generic Protocol Compatibility

The AGY adapter must use the existing Agent HUD protocol.

Do not create:

```text
agy.permission.requested
agy.permission.resolve
agy.session.started
```

The protocol remains:

```text
permission.requested
permission.resolve
session.started
session.updated
session.ended
```

The only AGY-specific component is the adapter.

Architecture:

```text
AGY
 │
 ▼
integrations/agy/
 │
 ├── index.ts
 ├── protocol.ts
 ├── client.ts
 └── adapter.ts
 │
 ▼
Existing Agent HUD Protocol
 │
 ▼
Unix Socket
```

The Swift application should not know that the request originated from AGY
beyond:

```text
agent = "agy"
```

---

# 71. M10l — AGY Adapter Architecture

If the feasibility gate passes, create:

```text
integrations/
├── opencode/
│   ├── package.json
│   ├── tsconfig.json
│   └── src/
│       ├── index.ts
│       ├── protocol.ts
│       └── client.ts
│
└── agy/
    ├── package.json
    ├── tsconfig.json
    └── src/
        ├── index.ts
        ├── protocol.ts
        ├── client.ts
        └── adapter.ts
```

Keep AGY-specific logic isolated.

The adapter owns:

```text
AGY event discovery
AGY session discovery
AGY permission mapping
AGY decision application
AGY lifecycle
```

The shared generic protocol client owns:

```text
Unix socket connection
NDJSON
ACK
reconnection
message validation
```

If useful, refactor common protocol/socket code later.

Do not prematurely create a generalized plugin framework.

---

# 72. M10m — Agent HUD Integration

Only after the AGY permission round trip is independently verified:

```text
AGY
 ↓
AGY adapter
 ↓
Agent HUD
 ↓
Approve / Deny
 ↓
AGY adapter
 ↓
AGY
```

Test:

### Approve

```text
AGY asks permission
→ Agent HUD notification
→ audio alert
→ HUD permission card
→ Approve
→ AGY continues
```

### Deny

```text
AGY asks permission
→ Agent HUD notification
→ Deny
→ AGY rejects/fails cleanly
```

Agent HUD itself must never execute the command.

---

# 73. M10n — Multiple AGY Sessions

Run:

```text
AGY session 1
AGY session 2
AGY session 3
```

Verify:

```text
Agent HUD
├── AGY · project-1
├── AGY · project-2
└── AGY · project-3
```

Trigger permissions independently.

Verify:

```text
permission A → session 1
permission B → session 2
permission C → session 3
```

A decision for one session must never resolve a request belonging to another.

---

# 74. M10o — Mixed-Agent Test

The ultimate test is:

```text
OpenCode session A
AGY session B
OpenCode session C
AGY session D
```

Agent HUD must display:

```text
OpenCode · project-A
AGY      · project-B
OpenCode · project-C
AGY      · project-D
```

Trigger simultaneous permissions:

```text
OpenCode A → permission
AGY B      → permission
AGY D      → permission
```

Verify:

* all permissions remain independent,
* notifications identify the correct agent/project,
* session context is correct,
* Approve/Deny never crosses agents,
* one agent disconnecting does not affect another.

---

# 75. M10p — Failure & Disconnect Behavior

Test:

### Agent HUD unavailable

```text
AGY
 ↓
Agent HUD unavailable
 ↓
AGY continues using normal permission flow
```

The adapter must never invent a decision.

### Agent HUD disappears while permission is pending

Determine the safest AGY-specific behavior.

Desired behavior:

```text
HUD unavailable
 ↓
native AGY permission remains available
```

if the AGY architecture permits it.

### Agent HUD restarts (verified 2026-08-13)

The daemon's socket is dropped, but a socket drop is **not** session end and
**not** ownership loss. The daemon must:

```text
socket drop
 ↓
reconnect with backoff (500 ms → 15 s)
 ↓
re-send session.started + session.updated
 ↓
row reappears, session identity preserved
```

The HUD side must not remove the session the instant its last connection
drops — a disconnect debounce (default 3000 ms) covers the reconnect gap.
Never send `session.ended` for a transient socket drop; `session.ended` is
reserved for parent-exit, inactivity, and explicit stop.

### AGY exits

```text
AGY exits
 ↓
connection closes
 ↓
pending permissions become non-actionable
 ↓
HUD cleans up session
```

### AGY adapter crashes

The AGY process must remain usable according to its native behavior.

Agent HUD must be optional.

---

# 76. M10q — Permission Deduplication

Use the same V1 rule:

```text
permissionId
```

is the authoritative identity.

If AGY emits the same request multiple times:

```text
permission.requested(X)
permission.requested(X)
```

the adapter/HUD must produce:

```text
one permission
one notification
one audio alert
```

Do not deduplicate by:

```text
command
tool
path
description
```

unless AGY proves that no stable permission ID exists.

If AGY has no stable permission ID, document that limitation before designing
a fallback identity scheme.

---

# 77. M10r — Security Requirements

The AGY integration must preserve the same security guarantees as OpenCode.

Agent HUD must:

* never execute AGY commands,
* never launch AGY,
* never control Ghostty,
* never inject terminal input,
* never scrape terminal output,
* never bypass AGY's permission system,
* never silently approve requests,
* validate all AGY-originated messages,
* associate permissions with the correct session and connection.

The AGY adapter must never use:

```text
--dangerously-skip-permissions
```

as part of the integration.

That option explicitly disables AGY tool permission prompts and would defeat
the purpose of Agent HUD.

---

# 78. M10s — TDD Test Matrix

## Baseline

```text
[ ] agy starts
[ ] authentication works
[ ] trusted workspace works
[ ] request-review prompts work
```

## Plugin

```text
[ ] plugin loads
[ ] hooks load
[ ] hook payloads are captured
[ ] plugin does not alter native behavior
```

## Permission

```text
[ ] permission request is observable
[ ] permission has stable identity
[ ] session identity is available
[ ] tool/action information is available
[ ] approval can be applied externally
[ ] denial can be applied externally
```

## Session

```text
[ ] session can be discovered
[ ] project path can be discovered
[ ] session display name can be derived
[ ] multiple sessions are distinguishable
```

## Agent HUD

```text
[ ] AGY session appears in HUD
[ ] AGY permission appears in HUD
[ ] notification identifies AGY/project
[ ] audio alert fires
[ ] Approve works
[ ] Deny works
```

## Isolation

```text
[ ] AGY → AGY isolation
[ ] AGY → OpenCode isolation
[ ] OpenCode → AGY isolation
[ ] multiple simultaneous permissions
```

## Failure

```text
[ ] Agent HUD unavailable
[x] Agent HUD restart → daemon reconnects + re-registers (no session flash)
[x] disconnect debounce preserves the session across the reconnect gap
[ ] AGY exits
[ ] stale permission
[ ] duplicate permission
```

---

# 79. M10t — Feasibility Gate

M10 must end with one of three explicit outcomes.

## PASS — Full Integration Possible

Required:

```text
permission observable
        +
permission interceptable
        +
permission externally resolvable
        +
stable permission ID
        +
stable session identity
```

Then proceed to the AGY adapter implementation.

---

## PARTIAL — Useful Integration Possible

Example:

```text
permission observable
        +
session context available
        +
HUD notification possible
        -
external resolution unavailable
```

In this case Agent HUD may support:

```text
AGY monitoring
session visibility
permission notifications
audio alerts
```

but cannot safely provide:

```text
Approve / Deny
```

unless AGY provides a supported resolution mechanism.

Do not fake the resolution mechanism.

---

## FAIL — No Safe Integration Path

If AGY exposes no reliable:

```text
permission event
```

or:

```text
external resolution mechanism
```

then stop.

Do not implement:

```text
terminal scraping
keystroke injection
AppleScript automation
TUI manipulation
```

The existing Agent HUD architecture explicitly prohibits these techniques.

Document the blocker in:

```text
docs/M10_FINDINGS.md
```

---

# 80. M10 Definition of Done

M10 is complete when:

* [ ] AGY version is recorded.
* [ ] AGY baseline permission behavior is documented.
* [ ] AGY plugin system is experimentally verified.
* [ ] Hook/event lifecycle is documented.
* [ ] Permission request event is identified, or confirmed unavailable.
* [ ] Permission request payload is documented.
* [ ] Stable permission identity is identified.
* [ ] Stable session identity is identified.
* [ ] Project/workspace context is identified.
* [ ] Working/idle lifecycle is identified where supported.
* [ ] External approval mechanism is verified, or confirmed unavailable.
* [ ] External denial mechanism is verified, or confirmed unavailable.
* [ ] Native AGY behavior remains intact when Agent HUD is unavailable.
* [ ] `docs/M10_FINDINGS.md` is complete.
* [ ] Feasibility is explicitly classified as PASS, PARTIAL, or FAIL.

If PASS:

* [ ] `integrations/agy/` adapter implemented.
* [ ] Generic Agent HUD protocol reused.
* [ ] AGY session appears in HUD.
* [ ] AGY permission appears in HUD.
* [ ] AGY Approve round trip works.
* [ ] AGY Deny round trip works.
* [ ] Multiple AGY sessions work.
* [ ] Mixed AGY/OpenCode sessions work.
* [x] Disconnect behavior works: daemon reconnects + re-registers after a HUD socket drop; the row does not flash.
* [ ] TDD suite passes.

---

# 81. Recommended Implementation Order

```text
                    ┌─────────────────────────┐
                    │ M10a: AGY Environment    │
                    │ + Version Verification   │
                    └────────────┬────────────┘
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10b: Native Permission  │
                    │ Behavior                 │
                    └────────────┬────────────┘
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10c: Plugin + Hook      │
                    │ Discovery                │
                    └────────────┬────────────┘
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10d: Permission Event   │
                    │ Experiment               │
                    └────────────┬────────────┘
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10e: Permission         │
                    │ Interception Gate        │
                    └────────────┬────────────┘
                                 │
                           PASS │ FAIL
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10f: External Decision  │
                    │ Experiment               │
                    └────────────┬────────────┘
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10g-h: Session Context  │
                    │ + Lifecycle              │
                    └────────────┬────────────┘
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10j-k: Protocol Mapping │
                    │ + Adapter Design         │
                    └────────────┬────────────┘
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10m: Agent HUD          │
                    │ Integration              │
                    └────────────┬────────────┘
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10n-o: Multi + Mixed    │
                    │ Agent Testing             │
                    └────────────┬────────────┘
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │ M10t: Feasibility Gate   │
                    │ + Final Findings         │
                    └─────────────────────────┘
```

Do **not** begin by creating `integrations/agy/` as a production adapter.

First prove the permission mechanism independently.

---

# 82. M10 Non-Goals

Do not implement:

```text
AGY subagent visualization
AGY MCP integration
AGY skills integration
AGY agent marketplace
AGY model management
AGY conversation history
AGY cloud synchronization
AGY account management
AGY terminal automation
Ghostty integration
AGY TUI scraping
AGY keyboard injection
```

M10 is specifically about:

```text
session
+
permission
+
decision relay
+
Agent HUD
```

---

# 83. Architectural Outcome

If M10 passes, Agent HUD becomes:

```text
                         Agent HUD
                            │
                  Generic Agent Protocol
                            │
             ┌──────────────┴──────────────┐
             │                             │
       OpenCode Adapter              AGY Adapter
             │                             │
             ▼                             ▼
        OpenCode                         AGY
             │                             │
             └──────────────┬──────────────┘
                            │
                         User
```

The Swift core remains unaware of implementation details.

It sees only:

```text
Agent
Session
Status
Permission
Decision
Connection
```

This validates the original V1 architectural goal:

> **Adding another coding agent should require a new adapter, not a rewrite of Agent HUD.**

M10 is therefore not only an AGY integration milestone. It is the first real test of whether the **agent-agnostic architecture established in V1 actually works with a fundamentally different agent runtime.**
