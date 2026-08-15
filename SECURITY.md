# Security Policy

## Supported Versions

We actively maintain and provide security updates for the latest major version of Agent HUD:

| Version | Supported          |
| ------- | ------------------ |
| 0.1.x   | :white_check_mark: |
| < 0.1.0 | :x:                |

---

## Security Architecture & Design Principles

Agent HUD operates as a local-only permission gateway and session observer with strict security constraints:

1. **Local Boundary Isolation**: All inter-process communication occurs exclusively over local Unix domain sockets (`AF_UNIX`) with `0700` filesystem permissions inside the user's `~/Library/Application Support/AgentHUD` directory.
2. **Zero Network Egress**: The native Swift application makes zero external network calls, collects zero analytics, and maintains zero database persistence (100% volatile in-memory state).
3. **No Arbitrary Command Execution**: Agent HUD never executes commands on behalf of agents and never directly controls terminal inputs. It only forwards user decisions (`Approve`, `Deny`, `Always Allow`) back to the agent runtime over the local socket.
4. **Framing & Buffer Protection**: The POSIX socket server enforces strict 64 KiB per-message limits, rejects NUL bytes, and handles broken connections without crashing.

---

## Reporting a Vulnerability

If you discover a security vulnerability or potential exploit in Agent HUD, please report it responsibly:

1. **Do not** open a public issue on GitHub.
2. Send an email to **ashishsubedi.dev@gmail.com** (or report via [GitHub Private Vulnerability Reporting](https://github.com/ashishsubedi/agentHud/security/advisories/new)).
3. Please include:
   - A clear description of the vulnerability and affected components (Swift core, OpenCode adapter, or AGY adapter).
   - Steps to reproduce or proof-of-concept (PoC) code.
   - Any proposed mitigations or patches.

### Response Timeline
- **Acknowledgement**: Within 24–48 hours.
- **Assessment & Triage**: Within 5 business days.
- **Fix & Release**: As soon as a patch has been developed and verified through the automated test suite.
