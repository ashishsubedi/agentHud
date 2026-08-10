# M0 Findings — Research & Proof of Concept

**Date:** 2026-08-11
**Environment:** opencode 1.18.16 (binary), macOS 26 (Tahoe), Swift 6.2
**Status:** M0 GATE PASSED — programmatic permission round-trip verified end-to-end.

---

## M0 Result Summary

| Item | Result |
|:-----|:-------|
| M0a SDK types | Done — `@opencode-ai/plugin` 1.15.0 installed |
| M0b Event discovery | Done — `permission.asked`, `permission.replied` observed |
| M0c Permission interception | **GATE PASSED** — HTTP reply API works both directions |
| M0d Ask-tier verification | Done — `allow` config never emits `permission.asked` |
| M0e Timeout behavior | No timeout observed; permission waits indefinitely |
| M0f Plugin socket lifecycle | Done — connect / hold / read / write verified |
| M0g Swift socket prototype | Done — accept, NDJSON read, ACK verified |
| M0h Notification prototype | Done — Approve/Deny callback verified (see caveat) |
| M0i Documentation | This document |

---

## 1. Critical Findings

### 1.1 The `permission.ask` hook is NOT wired (confirmed empirically)

The SDK type exists (`@opencode-ai/plugin` `index.d.ts` line ~224):

```ts
"permission.ask"?: (input: Permission, output: {
    status: "ask" | "deny" | "allow";
}) => Promise<void>;
```

A plugin registering this hook logged nothing when a real permission prompt
was triggered. The core engine bypasses the hook and emits a bus event +
TUI prompt instead. Matches prior research (GitHub Issue #7006). **Do not
depend on this hook.**

### 1.2 Permission interception works via the HTTP reply API (THE gate)

Observed event (note: actual event name differs from SDK 1.15 types):

```json
{
  "type": "permission.asked",
  "properties": {
    "id": "per_fede35bdf001ZkFWw0WxgIjfN8",
    "sessionID": "ses_0121cab1affeqG7bWueychDsgF",
    "permission": "bash",
    "patterns": ["echo M0-observed"],
    "metadata": { "command": "echo M0-observed" },
    "always": ["echo *"],
    "tool": {
      "messageID": "msg_fede354fd001Cu8L0ZuTxY1dTi",
      "callID": "call_71951c1cfc204411bc2175c4"
    }
  }
}
```

The plugin resolves the pending permission programmatically:

```ts
await client.postSessionIdPermissionsPermissionId({
    path: { id: event.properties.sessionID,
            permissionID: event.properties.id },
    body: { response: "once" | "always" | "reject" }
});
// returns true on success
```

Verified behavior on 1.18.16:

| body.response | Server result | Effect |
|:--------------|:--------------|:-------|
| `"once"`      | `true` | Command executes. A subsequent different command asks again. |
| `"always"`    | `true` | Not tested for persistence; avoid in V1 (HUD supplies only once/reject). |
| `"reject"`    | `true` | Tool call fails with error: `The user rejected permission to use this specific tool call.` |

After a successful reply the core emits `permission.replied`:

```json
{
  "type": "permission.replied",
  "properties": {
    "sessionID": "ses_...",
    "requestID": "per_...",
    "reply": "reject"
  }
}
```

The TUI permission dialog is dismissed when the reply arrives, whether the
plugin replies instantly or 5 seconds later. The model continues with the
tool result (success or the rejection error).

**Decision mapping for V1:** Approve → `once`, Deny → `reject`.

### 1.3 SDK types lag the binary

npm `@opencode-ai/plugin`/`@opencode-ai/sdk` 1.15.0 types declare
`permission.updated`; the 1.18.16 binary emits `permission.asked` with a
different `properties` shape. The adapter should be written against the
observed live payloads (above) and tolerate both.

### 1.4 Ask-tier verification (M0d)

With `"permission": { "bash": "allow" }` in `opencode.json`, running a bash
command produced **no** `permission.asked` event — it executed directly.
Only `ask`-tier permissions reach the HUD. No special filtering needed.

### 1.5 Timeout behavior (M0e)

No permission timeout observed: a pending `permission.asked` remains pending
indefinitely until replied, session ends, or the process exits. HUD expiry
semantics remain driven by `session.ended` / socket disconnect, as planned.

---

## 2. Prototype Verifications

### M0g — Swift POSIX Unix socket server (`proto/socketserver`)

- `socket(AF_UNIX, SOCK_STREAM, 0)` + bind + listen + accept works.
- Newline-delimited JSON framing: read/parse per `\n`, send ACK line.
- Two sequential client connections and one persistent connection verified
  (`nc -U` and the plugin client). Server survived both.
- Prototype limit: one connection at a time, accept loop is sequential.
  M2 must add per-connection concurrency + real framing limits (64 KiB).

### M0f — Plugin socket lifecycle

The opencode in-process plugin (Bun runtime, `node:net`) connects to the
Unix socket at init, sends `hello`, receives the `ack`, and holds the
connection open for the session lifetime (verified 20s+, no reconnect
activity from client side). Server-side persistence (not closing the
connection after one message) is the M2 server's job.

### M0h — Notifications from an LSUIElement menu bar app

Prototype app (`proto/notify`): SwiftUI MenuBarExtra (`LSUIElement`),
`UNUserNotificationCenter` request, `PERMISSION` category with
Approve/Deny actions, sending to itself (identifier `per_test123`).

Verified on macOS 26:

- Request authorization → granted (only after the workaround below).
- `add(request)` → delivered; banner appears, `err = nil`.
- `userNotificationCenter(_:didReceive:) async` **fires while running as an
  accessory (menu bar) app**: both `com.apple.UNNotificationDefaultActionIdentifier` (body click) and the custom `approve` action identifier were received with the notification's request identifier.
- Removing the delivered notification by identifier works.

**Caveat — signing requirement on macOS 26:**

`requestAuthorization` fails immediately with
`UNErrorDomain Code=1 "Notifications are not allowed for this application"`
when the app is signed with:

- ad-hoc (`codesign --sign -`)
- a trusted self-signed "Code Signing" identity
- an Apple Development certificate (dev team)

No permission prompt is shown and the app never registers in
System Settings → Notifications (`com.apple.ncprefs.plist` absent).
`lsregister -f` registration and `.regular` activation-policy workarounds
do not help.

**Working path found:** after the user manually **enabled notifications for
the app in System Settings → Notifications**, `requestAuthorization`
returned granted and everything above worked. Reports in the wild confirm
this is a macOS 26-wide requirement: proper Developer ID (ideally
notarized) signing, or the manual System Settings grant for local builds.

**Consequence for the plan:**

- Notifications are confirmed feasible and the callback path works.
- Distribution signing must use Developer ID/notarization (previously
  deferred to publish time — now a hard requirement for the notification
  feature).
- The MenuBarExtra popover remains the primary, mandatory UI; notifications
  remain a convenience. If a user refuses the manual grant, the popover
  covers permission actions (plan §26 stands).
- `scripts/dev-install.sh` should print an instruction to enable
  notifications manually in System Settings when
  `authorizationStatus == .denied`-with-UNError-1, instead of nagging.

---

## 3. Approved V1 Architecture (updated from this evidence)

1. OpenCode core emits `permission.asked` (event hook in plugin).
2. Plugin adapter sends `permission.requested` over the Unix socket.
3. HUD shows popover + optional notification.
4. User clicks Approve/Deny → HUD sends `permission.resolve` back.
5. Plugin calls `postSessionIdPermissionsPermissionId`
   (`"once"` / `"reject"`). Core accepts. Command runs or fails cleanly.
6. No reliance on `permission.ask` hook; no fork/upstream patch needed.

### Protocol field alignment

`payload.permissionId` in the HUD protocol = `permission.asked.properties.id`
(`per_...`). `sessionId` = `properties.sessionID` (`ses_...`).
`metadata.command` provides the command string for display; `permission`
gives the tool name (`bash`, `edit`, ...). `patterns` may repeat identical
commands — dedup by `permissionId`, never by pattern (each tool call has a
unique `callID`; a repeated command is a new `permission.asked` with a new
`permissionId` — confirmed: the `always` field hints "echo *" would silence
subsequent asks only when the user picks Always).

## 4. M0 Gate Verdict

**PASSED (Preferred path).** Round trip verified:

```
OpenCode → permission.asked → plugin → (simulated HUD decision)
        → HTTP reply → core resolves → command executes / rejection error
```

No upstream contribution required. Proceed to M1.