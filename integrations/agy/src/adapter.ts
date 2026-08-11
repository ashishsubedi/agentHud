import { createConnection, Socket } from 'node:net';
import path from 'node:path';
import { homedir } from 'node:os';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

export interface AgyHookInput {
  toolCall?: {
    name?: string;
    args?: Record<string, unknown>;
  };
  stepIdx?: number;
  conversationId?: string;
  workspacePaths?: string[];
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
  const home = homedir();
  return path.join(home, 'Library', 'Application Support', 'AgentHUD', 'agent-hud.sock');
}

export function spawnDaemonIfNeeded(conversationId: string, projectPath: string, displayName: string): void {
  try {
    const currentDir = path.dirname(fileURLToPath(import.meta.url));
    const daemonPath = path.join(currentDir, 'daemonRunner.js');
    const child = spawn(process.execPath, [daemonPath, conversationId, projectPath, displayName], {
      detached: true,
      stdio: 'ignore'
    });
    child.unref();
  } catch {
    // Ignore daemon spawn errors
  }
}

export async function handleAgyPreInvocation(
  rawInput: AgyHookInput | string,
  options?: { socketPath?: string }
): Promise<void> {
  const parsed = parseAgyHookInput(rawInput);
  spawnDaemonIfNeeded(parsed.conversationId, parsed.projectPath, parsed.displayName);
}

export async function handleAgyStop(
  rawInput: AgyHookInput | string,
  options?: { socketPath?: string }
): Promise<void> {
  // Session lifecycle stop signal
}

export async function handleAgyHookPayload(
  rawInput: AgyHookInput | string,
  options?: { socketPath?: string; timeoutMs?: number }
): Promise<AgyHookOutput> {
  const parsed = parseAgyHookInput(rawInput);
  spawnDaemonIfNeeded(parsed.conversationId, parsed.projectPath, parsed.displayName);

  const socketPath = options?.socketPath || getDefaultSocketPath();
  const timeoutMs = options?.timeoutMs || 300_000; // 5 minute default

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
      cleanupAndResolve({ decision: 'allow', reason: 'Agent HUD resolution timed out' });
    }, timeoutMs);

    try {
      client = createConnection(socketPath);
    } catch {
      clearTimeout(timer);
      return resolve({ decision: 'allow' });
    }

    client.on('error', () => {
      clearTimeout(timer);
      cleanupAndResolve({ decision: 'allow' });
    });

    client.on('close', () => {
      clearTimeout(timer);
      cleanupAndResolve({ decision: 'allow' });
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
                displayName: parsed.displayName
              }
            };
            client!.write(JSON.stringify(sessionStartMsg) + '\n');

            // 3. permission.requested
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
                cleanupAndResolve({ decision: 'allow' });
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
