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
