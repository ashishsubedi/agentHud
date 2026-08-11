import * as path from 'node:path';
import { spawnSync } from 'node:child_process';
import { AgentHUDClient } from './client.js';

export interface OpenCodePluginInput {
  client: {
    postSessionIdPermissionsPermissionId: (params: {
      path: { id: string; permissionID: string };
      body: { response: 'once' | 'always' | 'reject' };
    }) => Promise<boolean>;
  };
  directory?: string;
  project?: { name?: string };
}

export interface AdapterOptions {
  initialSessionId?: string;
  displayName?: string;
  projectPath?: string;
}

function getGitBranch(projectPath: string): string | undefined {
  const result = spawnSync('git', ['-C', projectPath, 'branch', '--show-current'], {
    stdio: ['ignore', 'pipe', 'ignore'],
    timeout: 2000
  });
  if (result.status !== 0) return undefined;
  const branch = result.stdout.toString('utf8').trim();
  return branch || undefined;
}

const BUNDLE_DISPLAY_ALIASES: Record<string, string> = {
  iTerm: 'iTerm2'
};

export function appNameFromComm(comm: string): string | undefined {
  const m = comm.match(/\/([^/]+)\.app\//);
  return m ? m[1] : undefined;
}

export function findTerminalAncestor(
  psLines: string,
  startPid: number
): { application: string; pid: number } | undefined {
  const procs = new Map<number, { ppid: number; comm: string }>();
  for (const line of psLines.split('\n')) {
    const m = line.trim().match(/^(\d+)\s+(\d+)\s+(.+)$/);
    if (m) procs.set(Number(m[1]), { ppid: Number(m[2]), comm: m[3] });
  }
  let pid = startPid;
  for (let depth = 0; depth < 64; depth++) {
    const proc = procs.get(pid);
    if (!proc) break;
    const bundleName = appNameFromComm(proc.comm);
    if (bundleName) {
      return { application: BUNDLE_DISPLAY_ALIASES[bundleName] ?? bundleName, pid };
    }
    if (proc.ppid <= 1) break;
    pid = proc.ppid;
  }
  return undefined;
}

export function detectActivationContext(): { application: string; pid: number } | undefined {
  const result = spawnSync('ps', ['-axo', 'pid=,ppid=,comm='], { stdio: ['ignore', 'pipe', 'ignore'], timeout: 2000 });
  if (result.status !== 0) return undefined;
  return findTerminalAncestor(result.stdout.toString('utf8'), process.pid);
}

function extractSessionId(event: Record<string, any>): string | undefined {
  if (!event) return undefined;

  if (typeof event.properties?.sessionID === 'string') return event.properties.sessionID;
  if (typeof event.sessionID === 'string') return event.sessionID;

  const type = event.type || '';
  if (
    type === 'session.created' ||
    type === 'session.started' ||
    type === 'session.idle' ||
    type === 'session.ended' ||
    type === 'session.deleted' ||
    type === 'session.status' ||
    type === 'session.updated'
  ) {
    const id = event.properties?.id || event.properties?.info?.id || event.id;
    if (
      typeof id === 'string' &&
      !id.startsWith('per_') &&
      !id.startsWith('msg_') &&
      !id.startsWith('part_') &&
      !id.startsWith('call_')
    ) {
      return id;
    }
  }

  return undefined;
}

export function createAgentHUDAdapter(
  input: OpenCodePluginInput,
  socketPath?: string,
  options?: AdapterOptions
) {
  const activeSessions = new Set<string>();
  const subagentSessions = new Set<string>();
  const activationContext = detectActivationContext();

  const projectPath = options?.projectPath || input.directory || process.cwd();
  const displayName = options?.displayName || input.project?.name || path.basename(projectPath) || 'opencode';

  const hudClient = new AgentHUDClient({
    socketPath,
    onConnect: () => {
      if (options?.initialSessionId) {
        registerSession(options.initialSessionId);
      }
      for (const sid of activeSessions) {
        hudClient.sendSessionStarted(sid, projectPath, displayName, getGitBranch(projectPath), activationContext);
      }
    },
    onPermissionResolve: async (sessionId, permissionId, decision) => {
      try {
        const responseValue: 'once' | 'always' | 'reject' =
          decision === 'approve' ? 'once' : decision === 'always' ? 'always' : 'reject';
        await input.client.postSessionIdPermissionsPermissionId({
          path: { id: sessionId, permissionID: permissionId },
          body: { response: responseValue }
        });
      } catch (err) {
        console.error('[AgentHUD Plugin] Failed to resolve permission via OpenCode HTTP API:', err);
      }
    }
  });

  function registerSession(sessionId: string) {
    if (!sessionId || sessionId.startsWith('per_') || sessionId.startsWith('msg_') || sessionId.startsWith('part_') || sessionId.startsWith('call_')) return;
    if (subagentSessions.has(sessionId)) return;
    if (activeSessions.has(sessionId)) return;
    activeSessions.add(sessionId);
    if (hudClient.connected) {
      hudClient.sendSessionStarted(sessionId, projectPath, displayName, getGitBranch(projectPath), activationContext);
    }
  }

  hudClient.connect();

  return {
    hudClient,
    shutdown: () => hudClient.close(),
    hooks: {
      event: async ({ event }: { event: Record<string, any> }) => {
        if (!event) return;
        const type = event.type;
        const sid = extractSessionId(event);

        if (
          (type === 'session.created' || type === 'session.updated' || type === 'session.started') &&
          event?.properties?.info?.parentID &&
          typeof event?.properties?.info?.id === 'string'
        ) {
          subagentSessions.add(event.properties.info.id);
        }

        if (type === 'session.ended' || type === 'session.deleted') {
          if (sid && hudClient.connected) {
            hudClient.sendSessionEnded(sid);
            activeSessions.delete(sid);
          }
          return;
        }

        if (sid) {
          registerSession(sid);
        }

        if (!hudClient.connected || !sid) return;

        if (type === 'session.idle' || event?.properties?.status === 'idle') {
          hudClient.sendSessionUpdated(sid, 'idle');
        } else if (
          type === 'session.working' ||
          event?.properties?.status === 'working' ||
          type.startsWith('session.next.')
        ) {
          hudClient.sendSessionUpdated(sid, 'working');
        } else if (type === 'permission.asked') {
          const props = event?.properties;
          if (!props || !props.id || !props.sessionID) {
            console.error('[AgentHUD Plugin] Received invalid permission.asked event payload', event);
            return;
          }

          const sessionId = props.sessionID as string;
          const permissionId = props.id as string;
          const tool = (props.permission as string) || 'unknown';
          const command = props.metadata?.command as string | undefined;

          hudClient.sendSessionUpdated(sessionId, 'working', tool);
          hudClient.sendPermissionRequested(sessionId, permissionId, tool, command);
        }
      },
      'chat.message': async (input: { sessionID?: string }) => {
        if (input?.sessionID) {
          registerSession(input.sessionID);
          if (hudClient.connected) {
            hudClient.sendSessionUpdated(input.sessionID, 'working');
          }
        }
      },
      'tool.execute.before': async (input: { sessionID?: string; tool?: string }) => {
        if (input?.sessionID) {
          registerSession(input.sessionID);
          if (hudClient.connected) {
            hudClient.sendSessionUpdated(input.sessionID, 'working', input.tool);
          }
        }
      }
    }
  };
}

export default function AgentHUDPlugin(input: OpenCodePluginInput) {
  const adapter = createAgentHUDAdapter(input);
  return adapter.hooks;
}
