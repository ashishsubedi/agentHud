import { createConnection, Socket } from 'node:net';
import path from 'node:path';
import { homedir } from 'node:os';
import { detectActivationContext, getGitBranch, setTerminalTitle } from './activation.js';

export interface AgySessionParams {
  conversationId: string;
  projectPath: string;
  displayName: string;
  socketPath?: string;
  autoCloseMs?: number;
  parentPid?: number;
}

export interface AgySessionHandle {
  conversationId: string;
  client: Socket;
  updateStatus: (status: 'working' | 'idle', currentTool?: string, detail?: string) => void;
  close: () => void;
}

export function getDefaultSocketPath(): string {
  if (process.env.AGENT_HUD_SOCKET_PATH) return process.env.AGENT_HUD_SOCKET_PATH;
  const home = homedir();
  return path.join(home, 'Library', 'Application Support', 'AgentHUD', 'agent-hud.sock');
}

export async function ensureAgySession(params: AgySessionParams): Promise<AgySessionHandle> {
  const socketPath = params.socketPath || getDefaultSocketPath();
  const activationContext = detectActivationContext(params.parentPid);
  const branch = params.projectPath ? getGitBranch(params.projectPath) : undefined;

  return new Promise<AgySessionHandle>((resolve, reject) => {
    let client: Socket;
    try {
      client = createConnection(socketPath);
    } catch (err) {
      return reject(err);
    }

    let buffer = '';
    let handle: AgySessionHandle | null = null;

    client.on('error', (err) => {
      if (!handle) {
        reject(err);
      }
    });

    client.on('close', () => {
      if (!handle) {
        reject(new Error('socket closed before handshake'));
      }
    });

    client.on('connect', () => {
      // 1. Hello
      const helloMsg = {
        version: 1,
        id: `h-${Date.now()}`,
        timestamp: new Date().toISOString(),
        agent: 'agy',
        sessionId: params.conversationId,
        type: 'hello',
        payload: {
          clientId: params.conversationId,
          pid: process.pid,
          agentVersion: '1.1.12'
        }
      };
      client.write(JSON.stringify(helloMsg) + '\n');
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
              sessionId: params.conversationId,
              type: 'session.started',
              payload: {
                projectPath: params.projectPath,
                displayName: params.displayName,
                branch,
                activationContext
              }
            };
            setTerminalTitle('AGY', params.conversationId, { ttyPath: activationContext?.terminalTarget?.tty });
            client.write(JSON.stringify(sessionStartMsg) + '\n');

            handle = {
              conversationId: params.conversationId,
              client,
              updateStatus: (status, currentTool, detail) => {
                const updateMsg = {
                  version: 1,
                  id: `u-${Date.now()}`,
                  timestamp: new Date().toISOString(),
                  agent: 'agy',
                  sessionId: params.conversationId,
                  type: 'session.updated',
                  payload: {
                    status,
                    currentTool,
                    detail
                  }
                };
                client.write(JSON.stringify(updateMsg) + '\n');
              },
              close: () => {
                const endMsg = {
                  version: 1,
                  id: `e-${Date.now()}`,
                  timestamp: new Date().toISOString(),
                  agent: 'agy',
                  sessionId: params.conversationId,
                  type: 'session.ended',
                  payload: {}
                };
                try {
                  client.write(JSON.stringify(endMsg) + '\n', () => {
                    setTimeout(() => {
                      try { client.destroy(); } catch {}
                    }, 25);
                  });
                } catch {
                  try { client.destroy(); } catch {}
                }
              }
            };
            resolve(handle);
          }
        } catch {
          // ignore
        }
      }
    });
  });
}

export const startOrGetDaemon = ensureAgySession;
