# Agent HUD — OpenCode Session Activation Plan

> **Status:** IMPLEMENTED AND VERIFIED (2026-08-11). Session rows activate the owning terminal app; Git log: `9fc0692 feat(hud): session rows activate terminal window`, `b9265e7 fix(activation): verify process identity before activating`, `7df5d1c fix(adapter): activate any terminal, not just Ghostty`, `44511d6 feat(adapter): derive activation app from process ancestry`. Limitations in §27.
> **Target:** OpenCode + Ghostty
> **Goal:** Make Agent HUD sessions clickable so the user can jump directly to the running OpenCode instance.
>
> **Scope:** OpenCode only. This feature should not introduce generic terminal-control behavior into the Agent HUD core.

---

# 1. Objective

Allow the user to click an OpenCode session in Agent HUD and bring the terminal containing that running OpenCode instance to the foreground.

Current workflow:

```text
Ghostty
├── OpenCode session 1
├── OpenCode session 2
└── OpenCode session 3
```

Desired workflow:

```text
Agent HUD
    │
    │ click "OpenCode · backend"
    ▼
Running Ghostty/OpenCode instance
    │
    ▼
User is immediately returned to that session
```

The feature must **activate the existing running instance**.

It must not:

* launch a new OpenCode process
* launch a new Ghostty window
* inject keyboard input
* scrape terminal output
* manipulate terminal contents
* execute commands
* replace the existing OpenCode workflow

---

# 2. Recommended UX

The session list remains clickable.

Example:

```text
┌─────────────────────────────────────┐
│ Agent HUD                       ⚙  │
├─────────────────────────────────────┤
│                                     │
│ ● OpenCode · backend                │
│   Working                           │
│                                     │
│ ● OpenCode · frontend               │
│   Idle                              │
│                                     │
│ ⚠ OpenCode · api                   │
│   Permission required               │
│   bash: npm install                 │
│                                     │
│   [ Deny ]              [ Approve ] │
│                                     │
└─────────────────────────────────────┘
```

Clicking:

```text
OpenCode · backend
```

should activate the corresponding running terminal instance.

The permission card may also be clickable to activate the associated session.

Recommended behavior:

```text
Single click session
        ↓
Activate associated terminal
        ↓
Return user to OpenCode
```

Avoid adding an explicit `Open` button unless macOS interaction constraints make single-click behavior confusing.

---

# 3. Architectural Principle

Do **not** add Ghostty-specific logic to the generic Agent HUD core.

Maintain:

```text
                    ┌──────────────────────┐
                    │    Agent HUD Core    │
                    │                      │
                    │ Session              │
                    │ Agent                │
                    │ Permission           │
                    │ Activation Context   │
                    └──────────┬───────────┘
                               │
                               │
                    ┌──────────▼───────────┐
                    │ OpenCode Adapter     │
                    │                      │
                    │ OpenCode session     │
                    │ terminal context     │
                    └──────────┬───────────┘
                               │
                               ▼
                           Ghostty
```

The Swift core should not contain:

```text
if agent == "opencode"
```

or:

```text
if terminal == "ghostty"
```

The OpenCode integration supplies the context required for activation.

---

# 4. Session Activation Context

Extend the protocol with an optional activation context.

Example:

```json
{
  "version": 1,
  "id": "uuid",
  "type": "session.started",
  "timestamp": "2026-08-11T00:00:00Z",
  "agent": "opencode",
  "sessionId": "ses_123",
  "payload": {
    "projectPath": "/Users/me/backend",
    "displayName": "backend",
    "activationContext": {
      "application": "Ghostty",
      "pid": 12345
    }
  }
}
```

The exact representation should be determined during the feasibility investigation.

The important architectural property is:

```text
activationContext = optional
```

Existing agents and sessions remain valid without it.

---

# 5. Do Not Assume Session ID == Terminal Instance

OpenCode's:

```text
sessionId
```

identifies the OpenCode session.

It does **not automatically identify**:

```text
Ghostty window
Ghostty tab
Ghostty pane
```

Therefore:

```text
sessionId
    ≠
terminal instance
```

The implementation needs a reliable mapping.

This is the primary technical question for this feature.

---

# 6. Feasibility Gate

Before implementing the UI behavior, investigate how reliably the OpenCode plugin can identify the terminal process containing the current OpenCode instance.

Potential information sources include:

```text
OpenCode process PID
        ↓
parent process
        ↓
terminal process
        ↓
Ghostty
```

or environment/process information available to the OpenCode runtime.

The investigation should determine whether we can reliably obtain:

```text
OpenCode process PID
```

and/or:

```text
terminal/application PID
```

without:

* scraping terminals
* AppleScript automation
* keyboard injection
* launching processes
* relying on fragile window titles

---

# 7. Preferred Activation Mechanism

If the OpenCode adapter can reliably identify the relevant application PID, prefer native macOS application activation.

Conceptually:

```text
Agent HUD
    ↓
application PID
    ↓
NSRunningApplication
    ↓
activate()
    ↓
Ghostty comes to foreground
```

The objective is simply:

```text
activate existing application
```

rather than:

```text
control application
```

This distinction is important.

Agent HUD should not send:

```text
keystrokes
commands
AppleScript actions
```

to Ghostty.

---

# 8. Exact Pane/Tab Activation

There are two levels of functionality.

## Level 1 — Activate Ghostty

```text
Agent HUD
    ↓
click session
    ↓
Ghostty becomes foreground application
```

This is the preferred minimum viable implementation.

It is simple and robust if the user has a manageable number of Ghostty sessions.

---

## Level 2 — Activate Exact Ghostty Pane/Tab

Ideal behavior:

```text
Agent HUD
    ↓
click backend
    ↓
Ghostty
    ↓
backend OpenCode pane becomes active
```

This is significantly harder.

It requires a reliable mapping:

```text
OpenCode session
        ↓
Ghostty tab/pane
```

and a supported way to activate that specific pane.

This should **not** be implemented using:

```text
AppleScript keystrokes
```

or terminal input injection.

If exact pane activation requires fragile terminal automation, defer it.

---

# 9. Recommended V1.1 Scope

Implement:

```text
Click session
      ↓
Activate Ghostty
```

only if the correct Ghostty process can be identified reliably.

Do not block the feature on exact pane selection.

The experience is still valuable:

```text
Agent HUD
    ↓
click "OpenCode · backend"
    ↓
Ghostty foreground
```

---

# 10. Session Model

Add an optional activation context rather than Ghostty-specific properties.

Conceptually:

```swift
struct SessionActivationContext: Codable {
    let applicationPID: Int32?
}
```

Then:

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
    var activationContext: SessionActivationContext?
}
```

The activation context remains optional.

Therefore:

```text
activationContext == nil
```

simply means:

```text
session cannot currently be activated
```

The rest of Agent HUD continues working normally.

---

# 11. Protocol Changes

Extend `session.started`:

```json
{
  "type": "session.started",
  "sessionId": "ses_123",
  "payload": {
    "projectPath": "/Users/me/backend",
    "displayName": "backend",
    "activationContext": {
      "application": "Ghostty",
      "pid": 12345
    }
  }
}
```

Optionally support the same field in:

```text
session.updated
```

if the context can change.

Do not make `activationContext` mandatory.

---

# 12. OpenCode Adapter Responsibilities

The OpenCode adapter should:

1. Determine the current OpenCode process identity.
2. Determine the relevant terminal/application context if possible.
3. Include that context in `session.started`.
4. Update it if necessary.
5. Never control Ghostty.
6. Never execute terminal commands for activation.

The adapter remains responsible for OpenCode-specific knowledge.

---

# 13. Swift Core Responsibilities

The Swift side should:

1. Receive `activationContext`.
2. Store it with the session.
3. Expose the session as clickable.
4. Pass the context to an activation service.
5. Activate the corresponding macOS application.
6. Fail gracefully if the process no longer exists.

Recommended separation:

```text
SessionListView
      ↓
AgentHUDCoordinator
      ↓
SessionActivationService
      ↓
NSRunningApplication
```

Do not put AppKit activation logic directly inside `SessionListView`.

---

# 14. SessionActivationService

Create:

```text
macos/AgentHUD/Sources/Activation/
    SessionActivationService.swift
```

Responsibilities:

```text
activate(session)
```

The service should:

1. Validate the stored PID.
2. Find the corresponding `NSRunningApplication`.
3. Verify it is still running.
4. Activate it.
5. Log failure if activation is impossible.

Example conceptual API:

```swift
protocol SessionActivationService {
    func activate(_ session: AgentSession)
}
```

The protocol makes the behavior easy to unit test.

---

# 15. Process Lifetime

A PID is not permanently valid.

For example:

```text
OpenCode PID = 12345
       ↓
OpenCode exits
       ↓
PID 12345 disappears
```

The PID could eventually be reused by another process.

Therefore, do not blindly trust:

```text
PID == correct process
```

Before activation, verify the process identity where possible.

If the process is gone:

```text
click
 ↓
activation fails
 ↓
session remains visible
 ↓
log diagnostic
```

The failure must never crash Agent HUD.

---

# 16. Session Cleanup

When OpenCode sends:

```text
session.ended
```

remove the activation context together with the session.

If the process disappears unexpectedly:

```text
session
   ↓
process unavailable
```

the activation action should simply become unavailable.

Do not automatically terminate or modify the session merely because activation failed.

---

# 17. Permission Card Integration

A pending permission already contains:

```text
sessionId
```

Therefore:

```text
permission
    ↓
session lookup
    ↓
activationContext
    ↓
activate session
```

The permission card can support:

```text
click session header
        ↓
activate OpenCode
```

or:

```text
click permission card
        ↓
activate OpenCode
```

Do not make activation interfere with:

```text
Approve
Deny
```

Those remain explicit actions.

---

# 18. UI Behavior

Recommended visual treatment:

```text
┌─────────────────────────────────────┐
│ ● OpenCode · backend                │
│   Working                           │
│                                     │
│ ● OpenCode · frontend               │
│   Idle                              │
└─────────────────────────────────────┘
```

The session rows should have an obvious clickable affordance.

For example:

```text
hover → subtle highlight
click → activate terminal
```

Do not introduce complex animations.

---

# 19. Accessibility

The session activation action should have an accessible label such as:

```text
Open OpenCode session backend
```

The permission card should separately expose:

```text
Approve permission
Deny permission
Open OpenCode session
```

Do not make the entire permission card one ambiguous action.

---

# 20. Error Handling

Possible failures:

### Process no longer exists

```text
Session cannot be activated.
```

Do not show a disruptive alert.

---

### PID belongs to another process

Do not activate it.

Log the mismatch.

---

### Application cannot be activated

Log the failure.

Keep Agent HUD operational.

---

### No activation context

The session remains visible but is not clickable/activatable.

---

# 21. Security

This feature does **not** grant Agent HUD command execution capabilities.

It only allows:

```text
bring existing application to foreground
```

Agent HUD must still never:

```text
execute commands
send keyboard input
control Ghostty
scrape terminal output
```

The activation feature therefore remains consistent with the core security model.

---

# 22. Testing Strategy

## Unit Tests

Test:

* activation context decoding
* missing activation context
* invalid PID
* stale PID
* session lookup
* permission → session lookup
* activation failure handling

---

## Integration Tests

Create a fake session with:

```text
activationContext.pid
```

Verify:

```text
session click
    ↓
activation service invoked
```

Use a mock activation service rather than requiring Ghostty in unit tests.

---

## Manual Test

Run:

```text
Ghostty
├── OpenCode backend
├── OpenCode frontend
└── OpenCode api
```

Then:

```text
Agent HUD
    ↓
click backend
```

Verify Ghostty becomes active.

Then repeat:

```text
click frontend
click api
```

Verify the appropriate activation context is used.

---

# 23. Feasibility Gate

Before implementation, the coding agent must answer:

### A. Can OpenCode identify its own process PID?

```text
PASS / FAIL
```

### B. Can the plugin reliably identify the terminal/application containing it?

```text
PASS / FAIL
```

### C. Can Agent HUD safely activate that macOS application?

```text
PASS / FAIL
```

### D. Can this be done without:

```text
AppleScript
keystroke injection
terminal scraping
Ghostty control
```

```text
PASS / FAIL
```

If A–D pass:

```text
implement Level 1 activation
```

If exact Ghostty pane activation is not reliably possible:

```text
implement application-level activation
defer exact pane activation
```

---

# 24. Recommended Implementation Order

```text
1. Research OpenCode process identity
             ↓
2. Determine terminal/application mapping
             ↓
3. Add activationContext to protocol
             ↓
4. Add activationContext to AgentSession
             ↓
5. Implement SessionActivationService
             ↓
6. Make session rows clickable
             ↓
7. Add permission → session activation
             ↓
8. Add unit tests
             ↓
9. Run multi-session manual test
             ↓
10. Document limitations
```

---

# 25. Definition of Done

The feature is complete when:

* [ ] OpenCode can provide a reliable activation context
* [ ] Activation context is optional
* [ ] Swift core remains agent-agnostic
* [ ] OpenCode-specific logic remains in `integrations/opencode/`
* [ ] Session rows are clickable
* [ ] Clicking a session activates the existing terminal application
* [ ] No new OpenCode process is launched
* [ ] No new Ghostty instance is launched
* [ ] No keyboard input is injected
* [ ] No terminal scraping is used
* [ ] No AppleScript terminal automation is used
* [ ] Permission cards can activate their associated session
* [ ] Stale/dead PIDs are handled safely
* [ ] Activation failures do not crash Agent HUD
* [ ] Multiple OpenCode sessions remain isolated
* [ ] Unit tests cover activation logic
* [ ] Manual multi-session test passes
* [ ] Exact Ghostty pane activation is either implemented reliably or explicitly deferred

---

# 26. Final UX Goal

The ideal Agent HUD workflow becomes:

```text
                    Agent HUD
                        │
             ┌──────────┴──────────┐
             │                     │
       Permission              Session
             │                     │
       [Approve]               click
       [Deny]                    │
             │                   ▼
             │               Ghostty
             │                   │
             ▼                   ▼
       OpenCode continues    Existing OpenCode
                              session visible
```

Agent HUD remains what it was designed to be:

```text
Ghostty = workspace
OpenCode = agent
Agent HUD = attention + control surface
```

---

# 27. Limitations (documented 2026-08-11, after implementation)

## 27.1 App-level activation only

Level 1 activates the owning application (`NSRunningApplication.activate`).
With multiple Ghostty windows/tabs open, macOS brings the app forward but the
exact pane/tab shown is not controlled. Level 2 (exact pane activation) is
explicitly deferred in §8/§9.

## 27.2 Terminal-launched opencode only

`activationContext` is produced by walking the process ancestry from the
opencode PID to the first process running from a `.app` bundle (the app that
owns the terminal). Launching opencode under a bare-binary TUI wrapper that
launchd re-parents (e.g. `herdr`, `tmux` server, `screen`) can sever the
chain before any `.app` is reached; the session row stays visible but is not
activatable. This fails gracefully.

## 27.3 First-match .app ancestor

The ancestry walk stops at the first ancestor running from a `.app` bundle
(e.g. a terminal emulator). It does not introspect bundle metadata; the app
name is derived from the bundle directory name, with a known alias for
`iTerm.app` → `iTerm2`. Apps whose display name differs from their bundle
name beyond that alias will fail the Swift identity guard (no activation,
logged).

## 27.4 PID reuse is guarded, identity not perfect

`SessionActivationService` verifies the resolved process's `localizedName`
matches `activationContext.application` (case-insensitive) before activating,
so a recycled PID pointing at a different app is rejected (`pidMismatch`, no
activation, logged). When the context carries no application name, only
PID-existence is checked — an unverifiable identity is accepted.

## 27.5 Context is immutable per session

`activationContext` is sent once in `session.started`; `session.updated` never
carries it. A live opencode process's terminal cannot change, so the plan's
§11 conditional ("if the context can change") is not met and no
`session.updated` support was built (YAGNI).

## 27.6 In-memory context only

Context lives in `SessionStore` in memory. HUD restart loses it; it is
re-established on the next `session.started`. No persistence by design (ground
rule 4).

## 27.7 Best-effort activation

`NSRunningApplication.activate` is user-space best effort. Fullscreen apps,
Focus, or locked-screen states can swallow activation. No fallback is
attempted (no AppleScript, no injected input, ground rule 6).

Session activation simply closes the loop by making the HUD a fast way to return to the agent that needs attention, without turning Agent HUD into a terminal manager.
