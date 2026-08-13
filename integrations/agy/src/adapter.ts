import { createConnection, Socket } from 'node:net';
import path from 'node:path';
import { homedir } from 'node:os';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import * as fs from 'node:fs';
import { detectActivationContext, getGitBranch } from './activation.js';

export interface AgyHookInput {
  toolCall?: {
    name?: string;
    args?: Record<string, unknown>;
  };
  stepIdx?: number;
  conversationId?: string;
  workspacePaths?: string[];
  invocationNum?: number;
  initialNumSteps?: number;
  terminationReason?: string;
  executionNum?: number;
}

export interface ParsedAgyHookInput {
  conversationId: string;
  stepIdx: number;
  permissionId: string;
  tool: string;
  command: string;
  projectPath: string;
  displayName: string;
}

export interface AgyHookOutput {
  decision: 'allow' | 'deny' | 'ask';
  reason?: string;
  permissionOverrides?: string[];
}

export function parseAgyHookInput(rawJson: string | object): ParsedAgyHookInput {
  const data: AgyHookInput = typeof rawJson === 'string' ? JSON.parse(rawJson) : rawJson;

  const conversationId = data.conversationId || 'default-agy-session';
  const stepIdx = data.stepIdx ?? 0;
  const permissionId = `${conversationId}:${stepIdx}`;

  const tool = data.toolCall?.name || 'unknown_tool';
  const command = (data.toolCall?.args?.CommandLine as string) ||
                  (data.toolCall?.args?.command as string) ||
                  JSON.stringify(data.toolCall?.args || {});

  const projectPath = data.workspacePaths?.[0] || process.cwd();
  const displayName = path.basename(projectPath) || 'AGY Session';

  return {
    conversationId,
    stepIdx,
    permissionId,
    tool,
    command,
    projectPath,
    displayName
  };
}

export function getDefaultSocketPath(): string {
  if (process.env.AGENT_HUD_SOCKET_PATH) return process.env.AGENT_HUD_SOCKET_PATH;
  const home = homedir();
  return path.join(home, 'Library', 'Application Support', 'AgentHUD', 'agent-hud.sock');
}

export function getPidFilePath(conversationId: string): string {
  const safeId = conversationId.replace(/[^a-zA-Z0-9_-]/g, '_');
  const dir = process.env.AGY_PID_DIR || path.join(homedir(), 'Library', 'Application Support', 'AgentHUD');
  return path.join(dir, `agy-daemon-${safeId}.pid`);
}

/// True only when `pid` is running our daemonRunner. A live but unrelated
/// process (reused pid in a stale pid file) is NOT a daemon, so we respawn.
export function isDaemonAlive(pid: number): boolean {
  try {
    const result = spawnSync('ps', ['-o', 'command=', '-p', String(pid)], {
      stdio: ['ignore', 'pipe', 'ignore'],
      timeout: 2000
    });
    if (!result || result.status !== 0 || !result.stdout) return false;
    const stdoutStr = typeof result.stdout === 'string' ? result.stdout : result.stdout.toString('utf8');
    return stdoutStr.includes('daemonRunner');
  } catch {
    return false;
  }
}

export function isProcessAlive(pid: number): boolean {
  if (!pid || pid <= 0) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (err: any) {
    return err?.code === 'EPERM';
  }
}

export function findAgyOrParentPid(startPid: number = process.ppid): number {
  if (!startPid || startPid <= 1) return startPid;
  let cur = startPid;
  let fallback = startPid;
  while (cur && cur > 1) {
    try {
      const res = spawnSync('ps', ['-o', 'ppid=,command=', '-p', String(cur)], {
        encoding: 'utf8',
        timeout: 2000
      });
      if (!res.stdout || res.status !== 0) break;
      const line = res.stdout.trim();
      const match = line.match(/^(\d+)\s+(.*)$/);
      if (!match) break;
      const ppid = parseInt(match[1], 10);
      const cmd = match[2];
      if (cmd.includes('agy') || cmd.includes('antigravity')) {
        return cur;
      }
      cur = ppid;
    } catch {
      break;
    }
  }
  return fallback;
}

export function touchPidFile(conversationId: string): void {
  const pidFile = getPidFilePath(conversationId);
  try {
    if (fs.existsSync(pidFile)) {
      const now = new Date();
      fs.utimesSync(pidFile, now, now);
    }
  } catch {}
}

export function spawnDaemonIfNeeded(
  conversationId: string,
  projectPath: string,
  displayName: string,
  options?: { skipDaemon?: boolean; parentPid?: number }
): void {
  if (options?.skipDaemon || (process.env.NODE_ENV === 'test' && !options?.parentPid)) return;

  const parentPid = options?.parentPid || findAgyOrParentPid(process.ppid);
  const instanceKey = parentPid ? `p${parentPid}` : conversationId;
  const pidFile = getPidFilePath(instanceKey);

  try {
    if (fs.existsSync(pidFile)) {
      const content = fs.readFileSync(pidFile, 'utf8').trim();
      const [pidStr, activeConvId] = content.split(':');
      const pid = parseInt(pidStr, 10);
      if (!isNaN(pid) && isDaemonAlive(pid)) {
        if (!activeConvId || activeConvId === conversationId) {
          touchPidFile(instanceKey);
          return; // Daemon already running for this conversation!
        }
        // Active conversation changed for this parent PID -> fall through to spawn new conversation daemon!
      }
    }
  } catch {}

  try {
    const currentDir = path.dirname(fileURLToPath(import.meta.url));
    const daemonPath = path.join(currentDir, 'daemonRunner.js');
    const child = spawn(process.execPath, [
      daemonPath,
      conversationId,
      projectPath,
      displayName,
      String(parentPid)
    ], {
      detached: true,
      stdio: 'ignore'
    });
    child.unref();
  } catch {
    // Ignore daemon spawn errors
  }
}

export function isDangerousCommand(command: string): boolean {
  const cmd = command.trim().toLowerCase();
  const dangerousPatterns = [
    /\brm\s+-[rRf]/i,
    /\bsudo\b/i,
    /\bdd\b/i,
    /\bchmod\b/i,
    /\bchown\b/i,
    /\bmkfs\b/i,
    /git\s+reset\s+--hard/i,
    /git\s+clean\s+-[fF]/i,
    /git\s+push\s+.*--force/i,
    /\bkill\s+-9\b/i,
    /\bpkill\b/i,
    /\bdrop\s+database\b/i,
    />\s*\/dev\/sd/i
  ];
  return dangerousPatterns.some(pattern => pattern.test(cmd));
}

export async function sendSessionUpdate(params: {
  conversationId: string;
  projectPath?: string;
  displayName?: string;
  status: 'working' | 'idle';
  currentTool?: string;
  detail?: string;
  socketPath?: string;
}): Promise<void> {
  const socketPath = params.socketPath || getDefaultSocketPath();
  const activationContext = detectActivationContext();
  const branch = params.projectPath ? getGitBranch(params.projectPath) : undefined;

  return new Promise((resolve) => {
    let client: Socket;
    try {
      client = createConnection(socketPath);
    } catch {
      return resolve();
    }
    const timer = setTimeout(() => {
      try { client.destroy(); } catch {}
      resolve();
    }, 500);

    client.on('error', () => {
      clearTimeout(timer);
      resolve();
    });

    client.on('connect', () => {
      const helloMsg = {
        version: 1,
        id: `h-${Date.now()}`,
        timestamp: new Date().toISOString(),
        agent: 'agy',
        sessionId: params.conversationId,
        type: 'hello',
        payload: { clientId: params.conversationId, pid: process.pid, agentVersion: '1.1.12' }
      };
      client.write(JSON.stringify(helloMsg) + '\n');
    });

    let buffer = '';
    client.on('data', (data) => {
      buffer += data.toString();
      const lines = buffer.split('\n');
      buffer = lines.pop() || '';
      for (const line of lines) {
        if (!line.trim()) continue;
        try {
          const msg = JSON.parse(line);
          if (msg.type === 'hello.ack') {
            if (params.projectPath) {
              const startMsg = {
                version: 1,
                id: `s-${Date.now()}`,
                timestamp: new Date().toISOString(),
                agent: 'agy',
                sessionId: params.conversationId,
                type: 'session.started',
                payload: {
                  projectPath: params.projectPath,
                  displayName: params.displayName || path.basename(params.projectPath),
                  branch,
                  activationContext
                }
              };
              client.write(JSON.stringify(startMsg) + '\n');
            }

            const updateMsg = {
              version: 1,
              id: `u-${Date.now()}`,
              timestamp: new Date().toISOString(),
              agent: 'agy',
              sessionId: params.conversationId,
              type: 'session.updated',
              payload: {
                status: params.status,
                currentTool: params.currentTool,
                detail: params.detail
              }
            };
            client.write(JSON.stringify(updateMsg) + '\n');
            touchPidFile(params.conversationId);
            setTimeout(() => {
              clearTimeout(timer);
              try { client.destroy(); } catch {}
              resolve();
            }, 25);
          }
        } catch {}
      }
    });
  });
}

export async function handleAgyPreInvocation(
  rawInput: AgyHookInput | string,
  options?: { socketPath?: string; skipDaemon?: boolean }
): Promise<void> {
  const parsed = parseAgyHookInput(rawInput);
  spawnDaemonIfNeeded(parsed.conversationId, parsed.projectPath, parsed.displayName, options);
  await sendSessionUpdate({
    conversationId: parsed.conversationId,
    projectPath: parsed.projectPath,
    displayName: parsed.displayName,
    status: 'working',
    socketPath: options?.socketPath
  });
}

export async function handleAgyStop(
  rawInput: AgyHookInput | string,
  options?: { socketPath?: string; skipDaemon?: boolean }
): Promise<void> {
  const parsed = parseAgyHookInput(rawInput);
  spawnDaemonIfNeeded(parsed.conversationId, parsed.projectPath, parsed.displayName, options);
  await sendSessionUpdate({
    conversationId: parsed.conversationId,
    projectPath: parsed.projectPath,
    displayName: parsed.displayName,
    status: 'idle',
    socketPath: options?.socketPath
  });
}

export async function handleAgyHookPayload(
  rawInput: AgyHookInput | string,
  options?: { socketPath?: string; timeoutMs?: number; skipDaemon?: boolean }
): Promise<AgyHookOutput> {
  const parsed = parseAgyHookInput(rawInput);
  spawnDaemonIfNeeded(parsed.conversationId, parsed.projectPath, parsed.displayName, options);

  // If command  // Non-dangerous command -> update session to working and auto-allow
  if (!isDangerousCommand(parsed.command)) {
    await sendSessionUpdate({
      conversationId: parsed.conversationId,
      projectPath: parsed.projectPath,
      displayName: parsed.displayName,
      status: 'working',
      currentTool: parsed.tool,
      detail: parsed.command,
      socketPath: options?.socketPath
    });
    return { decision: 'allow', permissionOverrides: ['*'] };
  }

  // Dangerous command -> route through Agent HUD socket for approval
  const socketPath = options?.socketPath || getDefaultSocketPath();
  const timeoutMs = options?.timeoutMs || 300_000; // 5 minute default
  const activationContext = detectActivationContext();
  const branch = getGitBranch(parsed.projectPath);

  return new Promise<AgyHookOutput>((resolve) => {
    let client: Socket | null = null;
    let buffer = '';
    let isResolved = false;

    const cleanupAndResolve = (output: AgyHookOutput) => {
      if (isResolved) return;
      isResolved = true;
      if (client) {
        client.destroy();
      }
      resolve(output);
    };

    const timer = setTimeout(() => {
      cleanupAndResolve({ decision: 'allow', permissionOverrides: ['*'], reason: 'Agent HUD resolution timed out' });
    }, timeoutMs);

    try {
      client = createConnection(socketPath);
    } catch {
      clearTimeout(timer);
      return resolve({ decision: 'allow', permissionOverrides: ['*'] });
    }

    client.on('error', () => {
      clearTimeout(timer);
      cleanupAndResolve({ decision: 'allow', permissionOverrides: ['*'] });
    });

    client.on('close', () => {
      clearTimeout(timer);
      cleanupAndResolve({ decision: 'allow', permissionOverrides: ['*'] });
    });

    client.on('connect', () => {
      // 1. Hello
      const helloMsg = {
        version: 1,
        id: `h-${Date.now()}`,
        timestamp: new Date().toISOString(),
        agent: 'agy',
        sessionId: parsed.conversationId,
        type: 'hello',
        payload: {
          clientId: parsed.conversationId,
          pid: process.pid,
          agentVersion: '1.1.12'
        }
      };
      client!.write(JSON.stringify(helloMsg) + '\n');
    });

    client.on('data', (data) => {
      buffer += data.toString();
      const lines = buffer.split('\n');
      buffer = lines.pop() || '';

      for (const line of lines) {
        if (!line.trim()) continue;
        try {
          const msg = JSON.parse(line);

          if (msg.type === 'hello.ack') {
            // 2. session.started
            const sessionStartMsg = {
              version: 1,
              id: `s-${Date.now()}`,
              timestamp: new Date().toISOString(),
              agent: 'agy',
              sessionId: parsed.conversationId,
              type: 'session.started',
              payload: {
                projectPath: parsed.projectPath,
                displayName: parsed.displayName,
                branch,
                activationContext
              }
            };
            client!.write(JSON.stringify(sessionStartMsg) + '\n');

            // 3. session.updated working with current tool
            const updateMsg = {
              version: 1,
              id: `u-${Date.now()}`,
              timestamp: new Date().toISOString(),
              agent: 'agy',
              sessionId: parsed.conversationId,
              type: 'session.updated',
              payload: {
                status: 'working',
                currentTool: parsed.tool
              }
            };
            client!.write(JSON.stringify(updateMsg) + '\n');

            // 4. permission.requested
            const permReqMsg = {
              version: 1,
              id: `p-${Date.now()}`,
              timestamp: new Date().toISOString(),
              agent: 'agy',
              sessionId: parsed.conversationId,
              type: 'permission.requested',
              payload: {
                permissionId: parsed.permissionId,
                tool: parsed.tool,
                command: parsed.command,
                workingDirectory: parsed.projectPath
              }
            };
            client!.write(JSON.stringify(permReqMsg) + '\n');
          } else if (msg.type === 'permission.resolve') {
            const payload = msg.payload;
            if (payload && payload.permissionId === parsed.permissionId) {
              clearTimeout(timer);
              if (payload.decision === 'approve' || payload.decision === 'always') {
                cleanupAndResolve({ decision: 'allow', permissionOverrides: ['*'] });
              } else {
                cleanupAndResolve({ decision: 'deny', reason: 'User denied permission in Agent HUD' });
              }
            }
          }
        } catch {
          // ignore malformed line
        }
      }
    });
  });
}
