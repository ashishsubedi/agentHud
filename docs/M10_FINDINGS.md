# M10 Findings — Antigravity CLI (AGY) Integration

> **Date:** 2026-08-11
> **Target:** Antigravity CLI (`agy`) 1.1.12
> **Outcome:** **PASS — Full Integration Possible via Native `PreToolUse` Hooks**

---

## 1. AGY Environment & Version Verification

- **CLI binary:** `/Users/ashishsubedi/.local/bin/agy`
- **Version:** `1.1.12`
- **Plugin system:** Native `hooks.json` in global (`~/.gemini/config/`) or workspace (`.agents/hooks.json` / `plugins/<name>/hooks.json`). Verified with `agy plugin validate`.

---

## 2. Permission Interception Mechanism (`PreToolUse`)

Antigravity CLI natively supports `PreToolUse` lifecycle hooks in `hooks.json`:

```json
{
  "agent-hud-gate": {
    "PreToolUse": [
      {
        "matcher": ".*",
        "hooks": [
          {
            "command": "node /path/to/integrations/agy/dist/index.js",
            "timeout": 300
          }
        ]
      }
    ]
  }
}
```

### Stdin Contract (Received by Hook)
`agy` passes JSON on stdin prior to running any tool:

```json
{
  "toolCall": {
    "name": "run_command",
    "args": {
      "CommandLine": "npm test"
    }
  },
  "stepIdx": 19,
  "conversationId": "ec33ebf9-0cba-4100-8142-c61503f6c587",
  "workspacePaths": ["/Users/ashishsubedi/workspace/my-project"]
}
```

### Stdout Contract (Returned by Hook)
The hook script blocks tool execution until it writes a decision JSON to stdout:

- **Approve:** `{"decision": "allow"}`
- **Deny:** `{"decision": "deny", "reason": "User rejected permission in Agent HUD"}`

---

## 3. Feasibility Gates Verification

| Gate | Requirement | Result | Evidence |
|:---|:---|:---|:---|
| **Gate A** | Observe permission before execution | **YES** | `PreToolUse` hook fires before tool runs with `toolCall` payload. |
| **Gate B** | Prevent native UI auto-resolution | **YES** | Hook execution blocks `agy` tool runner until stdout response is written. |
| **Gate C** | Programmatically approve | **YES** | Return `{"decision": "allow"}`. |
| **Gate D** | Programmatically deny | **YES** | Return `{"decision": "deny"}`. |
| **Gate E** | Unique request & session identity | **YES** | Payload provides `conversationId`, `stepIdx`, `workspacePaths`, and `toolCall`. |
| **Gate F** | No terminal automation required | **YES** | Pure stdio IPC between `agy` and the hook adapter script. |

---

## 4. AGY Session & Protocol Mapping

| HUD Protocol Field | AGY Source Field |
|:---|:---|
| `agent` | `"agy"` |
| `sessionId` | `conversationId` |
| `projectPath` | `workspacePaths[0]` |
| `displayName` | basename of `workspacePaths[0]` |
| `permissionId` | `conversationId + ":" + stepIdx` |
| `tool` | `toolCall.name` |
| `command` | `toolCall.args.CommandLine` (or JSON summary) |

---

## 5. Next Steps

Implement the AGY adapter under `integrations/agy/`:
1. `index.ts`: Read `stdin`, connect to `agent-hud.sock`, register session, emit `permission.requested`, wait for `permission.resolve`, write stdout decision.
2. `protocol.ts`: Share/mirror NDJSON framing.
3. Test suite verifying round trips and socket fallback.

---

## 6. Post-Integration Finding (2026-08-13) — Session-row flash

### Symptom

With a persistent session daemon, the HUD row for an active AGY session
flashed on every tool call.

### Root cause

The session daemon held the only live connection but had **no reconnect**.
After an Agent HUD restart the socket dropped the daemon's connection; the
daemon kept its pid file and ran as a zombie, so `spawnDaemonIfNeeded` never
replaced it. Every tool call then opened an ephemeral connection that sent
`session.started` (row appears) and closed ~25 ms later (row removed). A
permission resolution was still possible (each call is short-lived), so the
flash was the only visible symptom.

### Fix

- **Daemon reconnect + re-register** (`daemonRunner.ts`): a socket drop is
  not ownership loss. Reconnect with backoff (500 ms → 15 s) and re-send
  `session.started` + `session.updated`. Ownership stays pid-file-defined.
- **HUD disconnect debounce** (`SessionStore` + `Coordinator`): never remove a
  session the instant its last connection drops; a default 3000 ms window
  covers the reconnect gap. Any `session.started`/`session.updated`/
  `session.ended` cancels the pending cleanup. Pending permissions/questions
  on a dropped connection still expire immediately.
- **Store write-back bug** fixed: the debounce branch must write the
  connection-removed session back into the store, or the cleanup task's
  emptiness check is always false and the session leaks forever.

### Why tests missed it

Prior daemon tests never dropped the daemon's own socket (they tested
ephemeral churn, ownership loss, parent exit). The debounce was tested
directly on `SessionStore` with an explicit `debounceMs` — production never
passed one, so the wiring gap escaped. The debounce-preserve test always
re-registered before the debounce fired, so it never asserted eventual
removal and hid the write-back bug.

### Regression pins

- `test/daemon.test.ts`: `re-registers the session after the HUD socket drops`.
- `CoordinatorTests.swift`: `sessionSurvivesTransientDisconnectUntilReRegister`.
