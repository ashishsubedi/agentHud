# AGENTS.md — Agent HUD

Read this file first. It governs how work is done in this repository.

---

## Project in one paragraph

Agent HUD is a native macOS menu bar app that observes OpenCode sessions
and gives the user a native Approve/Deny UI for permission requests.
OpenCode → plugin adapter → Unix domain socket (NDJSON) → Swift app →
user decision → socket back → plugin resolves the permission via the
OpenCode HTTP reply API. The permission path was proven in M0; the gate
passed. The app is SwiftUI (`MenuBarExtra`), the adapter is TypeScript
running inside OpenCode's plugin runtime.

**Read before doing anything:**
- `docs/PLAN_revised_codex.md` — the implementation plan (milestones M1-M8).
- `docs/M0_FINDINGS.md` — verified OpenCode behavior. Do not re-research
  what M0 already answered; do not assume APIs the M0 findings contradict.

---

## Ground rules (non-negotiable)

1. **TDD is mandatory.** Every behavior change starts with a failing test.
2. **M0 findings are facts until a live test says otherwise.** The
   `permission.ask` hook is dead. The HTTP reply API is the resolution path.
   Live event is `permission.asked` (SDK 1.15 types are stale).
3. **No third-party dependencies** for the Swift app or plugin.
4. **No database, no persistence, no telemetry.** All state is in memory.
5. **Swift core stays agent-agnostic.** OpenCode specifics live only in
   `integrations/opencode/`.
6. **Agent HUD never executes commands and never touches Ghostty/terminal.**
7. **Follow the plan's milestone order** (M1 → M2 → ... ). Do not jump ahead.
8. **`swift build` + `swift test` must be green at the end of every task.**
   A red suite is a work-in-progress, not a deliverable.

---

## The TDD loop (this exact order, every time)

Do not skip steps. Do not reorder. Do not batch tests.

1. **Read the relevant milestone section in the plan.**
   Understand the behavior before writing anything.
2. **Write one failing test** that pins the behavior you're about to build
   (or the fix you're about to make). The test must fail **for the right
   reason**: assertion fails, not compile error from missing
   boilerplate.
3. **Run that single test** and show it fails. `swift test --filter <name>`
   — a test you have never seen fail is a test you do not trust.
4. **Write the minimum code** to make it pass (ponytail: stdlib first,
   one-liner over five).
5. **Run the test again** — green. Then run the **full suite**.
6. **Refactor** only if the code is duplicated or the test is brittle.
   Tests must not need rewrites for unrelated changes.

Rule of thumb: red → green → (maybe) refactor. Never green → code.
If you wrote implementation code before its test, stop and write the
test for what exists, then continue TDD from there.

---

## Commands

All Swift work happens inside `macos/AgentHUD/`:

```bash
cd macos/AgentHUD

swift build                 # compile everything
swift test                  # run all tests
swift test --filter PermissionStateMachine  # one suite
swift test --filter "decode"                 # substring filter
```

Integration harness:

```bash
node scripts/fake-agent.ts            # fake agent against the HUD socket
node --test integrations/opencode/    # adapter unit tests (bun test also OK)
```

Naming: test target mirrors the source layout. One test file per source
file (e.g. `SocketServer.swift` → `SocketServerTests.swift`), plus
`ProtocolTests.swift` for the wire format.

Use **Swift Testing** (`import Testing`, `@Test`, `#expect`) — it is
native, async-friendly, and parameterizable. Avoid XCTest unless you hit
a Swift Testing limitation; if you do, say why in the PR.

---

## What "meaningful" means

Extensive does not mean many asserts. Meaningful tests pin **behavior and
boundaries**, not internals. Prefer:

```swift
@Test func rejectsMessageOver64KiB() { ... }        // behavior + boundary
@Test func duplicatePermissionIsIgnored() { ... }   // behavior + state rule
```

Over:

```swift
@Test func parsesHelloAck() { #expect(decoded.type == "hello.ack") } // fine as a unit, never the whole suite
```

A test suite should answer "will this break in production?" — fuzz the
decoder with garbage, drive the state machine through every transition,
race the connector against timeouts. Wire-format and CLI config tests
that only mirror the implementation (copy the same string literal into
the test) are smoke tests, not meaningful tests. Mirror a **fixture**
instead: golden JSON files in `Tests/Fixtures/`, committed once,
reviewed by a human.

### Test catalog (build these as the milestones land)

| Area | Behaviors the tests must pin |
|:-----|:------------------------------|
| Protocol encode/decode | round-trip each message; unknown `type` rejected; bad `version` rejected; missing/extra fields; timestamps parse; envelope id preserved |
| Message framing | split packets reassemble; two messages in one packet split; oversized line rejected (64 KiB); EOF mid-line handled; NUL bytes rejected |
| Socket server | bind/listen/accept; stale socket file (no live owner) reclaimed; live socket never deleted; per-connection isolation; clean shutdown closes all |
| SessionStore | started→updated→ended transitions; unknown session id ignored gracefully; ended cancels that session's pending permissions |
| Permission state machine | every valid transition; every invalid transition rejected (e.g. approved→denied); duplicate permissionId ignored; resolve-not-found → nack |
| Races | two decisions for one permission → first wins; session.ended racing a decision; client disconnect while permission pending → expired, never actionable |
| NotificationManager | delegate decoding of action identifiers; stale notification (no matching permission) ignored; category registration happens once |
| Adapter (TS) | event→message translation; decision→HTTP body mapping; socket down → no forwarding, no invented decision; reconnect backoff bounds |

### What NOT to test

- SwiftUI layout/gesture internals (test the state the view reads instead).
- `os.Logger` output.
- mDNS of stdlib — you do not test `JSONEncoder`.
- Golden-file drift from deliberately changed fixtures (update the fixture
  with intent, not by regenerating blindly).

---

## TDD for bug fixes

Same loop, root cause first: find the **shared** function all callers
route through, write a failing test that reproduces the reported symptom,
fix there. A test that only passes the one reported path leaves sibling
callers broken. If you cannot write the failing test, you have not found
the cause yet.

---

## Milestone completion gate (your end-of-task checklist)

Every task, before you report done:

```text
[ ] Test written first (red run captured in the summary when asked)
[ ] Implementation made it green
[ ] swift build passes
[ ] swift test passes — full suite, not just the new test
[ ] No new dependencies
[ ] Plan milestone's success criterion still holds
```

If the suite is red, your task is not done. Fix it before reporting.

---

## When the plan is ambiguous

1. Prefer what M0 verified over what the plan guessed (plan is updated to
   match M0; if they disagree, they only disagree in your head — reread).
2. Prefer the smallest change that keeps behavior correct.
3. If two reasonable designs exist, pick the boring one, mark the
   alternative in a sentence, move on. Do not block on bikeshedding.
4. If an instruction contradicts a security requirement (validation at
   the socket boundary, message-size limits, never executing commands),
   the security requirement wins.

---

## Reporting

Keep reports brief and factual:

- What changed (file list)
- Test before → after (name / red → green)
- Full suite result (counts pass/fail)
- Deviations from this file or the plan (with one-line reason)

---

## Orchestrator workflow (verify, then commit)

The orchestrator (main thread) owns verification and version control.
Subagents implement; they never commit.

Every task handed to a subagent is completed like this:

1. **Delegate** with the task prompt that restates this file's TDD loop
   and the milestone gate.
2. **Verify, don't trust the report.** After the subagent reports done,
   the orchestrator re-runs independently:
   - `swift build` and `swift test` (full suite) inside `macos/AgentHUD/`
   - reads the changed files (scope check: no files outside the task's
     allowed list, no unrequested dependencies, no stray files)
   - spot-checks that tests pin behavior, not just the implementation
   - if a red run was claimed, it must be reproducible from the report's
     test name; when in doubt, re-run filtered
3. **Commit only after verification passes.** A commit must not contain
   unverified work. If verification fails, the task goes back to the
   subagent (or gets fixed inline) and only then is committed.
4. Commits are conventional (`feat|fix|docs|test:` prefix), subject
   ≤ 50 chars, one logical change per commit.

Note: Make sure to let subagent tell to use caveman + ponytail skills if required

Delegation notes:

- `cavecrew-builder` for surgical edits (≤2 files, scope known)
- `cavecrew-investigator` for locate-only questions
- `cavecrew-reviewer` for diff audits after a build
- `general` for multi-file milestones, with this file's rules restated
  in the prompt
- Subagent output is terse; the orchestrator paraphrases findings for
  the human where ambiguity could mislead