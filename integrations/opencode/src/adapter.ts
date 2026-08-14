import * as path from 'node:path';
import { spawnSync } from 'node:child_process';
import { AgentHUDClient } from './client.js';
import { detectActivationContext, setTerminalTitle } from './activation.js';

export interface OpenCodePluginInput {
  client: {
    postSessionIdPermissionsPermissionId: (params: {
      path: { id: string; permissionID: string };
      body: { response: 'once' | 'always' | 'reject' };
    }) => Promise<boolean>;
    question?: {
      reply: (params: { requestID: string; directory?: string; answers: string[][] }) => Promise<unknown>;
      reject: (params: { requestID: string; directory?: string }) => Promise<unknown>;
    };
    session?: {
      list?: (params?: { directory?: string; roots?: boolean }) => Promise<unknown>;
      get?: (params: { path: { id: string } }) => Promise<unknown>;
    };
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
  try {
    const result = spawnSync('git', ['-C', projectPath, 'branch', '--show-current'], {
      stdio: ['ignore', 'pipe', 'ignore'],
      timeout: 2000
    });
    if (!result || result.status !== 0 || !result.stdout) return undefined;
    const stdoutStr = typeof result.stdout === 'string' ? result.stdout : result.stdout.toString('utf8');
    const branch = stdoutStr.trim();
    return branch || undefined;
  } catch {
    return undefined;
  }
}

function extractSessionId(event: Record<string, any>): string | undefined {
  if (!event) return undefined;

  if (typeof event.properties?.sessionID === 'string') return event.properties.sessionID;
  if (typeof event.properties?.sessionId === 'string') return event.properties.sessionId;
  if (typeof event.sessionID === 'string') return event.sessionID;
  if (typeof event.sessionId === 'string') return event.sessionId;

  const props = event.properties || event.payload?.properties || event.payload;
  const type = event.type || event.payload?.type || '';
  if (
    type === 'session.created' ||
    type === 'session.started' ||
    type === 'session.idle' ||
    type === 'session.ended' ||
    type === 'session.deleted' ||
    type === 'session.status' ||
    type === 'session.updated'
  ) {
    const id = props?.id || props?.info?.id || props?.session?.id || props?.sessionID || props?.sessionId || event.id;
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
  let currentSessionId: string | null = options?.initialSessionId || null;
  const subagentSessions = new Set<string>();
  const activationContext = detectActivationContext();
  const adapterStartTime = Date.now();

  const projectPath = options?.projectPath || input.directory || process.cwd();
  const displayName = options?.displayName || input.project?.name || path.basename(projectPath) || 'opencode';

  async function syncExistingSessions() {
    if (currentSessionId) return;
    try {
      if (typeof input.client?.session?.list === 'function') {
        const res = await input.client.session.list({ directory: projectPath });
        const list = Array.isArray(res) ? res : Array.isArray((res as any)?.data) ? (res as any).data : [];
        const rootSessions = list.filter((s: any) => !s?.parent_id && !s?.parentID && !s?.info?.parentID);
        // session.list reads opencode's shared DB, so it returns every concurrent
        // instance's sessions for the directory. A session created before this
        // adapter started belongs to a sibling tab and must never be claimed;
        // only this instance's own freshly-created session qualifies.
        const ownSessions = rootSessions.filter((s: any) => {
          const created = Number(s?.time?.created ?? s?.created_at ?? 0);
          return created >= adapterStartTime;
        });
        if (ownSessions.length > 0) {
          const sorted = [...ownSessions].sort((a: any, b: any) => {
            const timeA = a?.time?.updated || a?.updated_at || a?.time?.created || a?.created_at || 0;
            const timeB = b?.time?.updated || b?.updated_at || b?.time?.created || b?.created_at || 0;
            return Number(timeB) - Number(timeA);
          });
          const active = sorted[0];
          const activeId = active?.id || active?.info?.id;
          if (activeId && typeof activeId === 'string') {
            registerSession(activeId);
          }
        }
      }
    } catch {
      // Ignore session list error
    }
  }

  const hudClient = new AgentHUDClient({
    socketPath,
    onConnect: () => {
      if (currentSessionId) {
        hudClient.sendSessionStarted(currentSessionId, projectPath, displayName, getGitBranch(projectPath), activationContext);
      }
      syncExistingSessions();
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
    },
    onQuestionResolve: async (_sessionId, questionId, decision, answers) => {
      if (!input.client.question) return;
      try {
        if (decision === 'answer') {
          await input.client.question.reply({ requestID: questionId, answers, directory: projectPath });
        } else {
          await input.client.question.reject({ requestID: questionId, directory: projectPath });
        }
      } catch (err) {
        console.error('[AgentHUD Plugin] Failed to answer question via OpenCode HTTP API:', err);
      }
    }
  });

  function registerSession(sessionId: string) {
    if (!sessionId || sessionId.startsWith('per_') || sessionId.startsWith('msg_') || sessionId.startsWith('part_') || sessionId.startsWith('call_')) return;
    if (subagentSessions.has(sessionId)) return;

    if (currentSessionId && currentSessionId !== sessionId) {
      if (hudClient.connected) {
        hudClient.sendSessionEnded(currentSessionId);
      }
    }

    const isNew = currentSessionId !== sessionId;
    currentSessionId = sessionId;

    if (isNew) {
      setTerminalTitle('OpenCode', sessionId, { ttyPath: activationContext?.terminalTarget?.tty });
      if (hudClient.connected) {
        hudClient.sendSessionStarted(sessionId, projectPath, displayName, getGitBranch(projectPath), activationContext);
      }
    }
  }

  function unregisterSession(sessionId: string) {
    if (!sessionId) return;
    if (currentSessionId === sessionId) {
      currentSessionId = null;
    }
    if (hudClient.connected) {
      hudClient.sendSessionEnded(sessionId);
    }
  }

  hudClient.connect();
  syncExistingSessions();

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
          if (sid) {
            unregisterSession(sid);
          }
          return;
        }

        if (sid) {
          registerSession(sid);
        }

        if (!hudClient.connected || !sid) return;

        const statusValue = event?.properties?.status?.type || event?.properties?.status;
        if (type === 'session.idle' || statusValue === 'idle') {
          hudClient.sendSessionUpdated(sid, 'idle');
        } else if (
          type === 'session.working' ||
          type === 'session.busy' ||
          statusValue === 'working' ||
          statusValue === 'busy' ||
          type.startsWith('session.next.') ||
          type === 'message.created' ||
          type === 'tool.execute.before'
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

          hudClient.sendSessionUpdated(sessionId, 'working', tool, command);
          hudClient.sendPermissionRequested(sessionId, permissionId, tool, command);
        } else if (type === 'question.asked') {
          const props = event?.properties;
          if (!props || !props.id || !props.sessionID || !Array.isArray(props.questions)) {
            console.error('[AgentHUD Plugin] Received invalid question.asked event payload', event);
            return;
          }

          const sessionId = props.sessionID as string;
          hudClient.sendSessionUpdated(sessionId, 'working', 'question');
          hudClient.sendQuestionRequested(sessionId, props.id as string, props.questions);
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
      'tool.execute.before': async (input: { sessionID?: string; tool?: string; args?: any; description?: string }) => {
        if (input?.sessionID) {
          registerSession(input.sessionID);
          if (hudClient.connected) {
            const detail = input?.description || (typeof input?.args?.command === 'string' ? input.args.command : (typeof input?.args?.path === 'string' ? input.args.path : undefined));
            hudClient.sendSessionUpdated(input.sessionID, 'working', input.tool, detail);
          }
        }
      }
    }
  };
}
