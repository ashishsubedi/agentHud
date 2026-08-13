import * as path from 'node:path';
import { spawnSync } from 'node:child_process';
import { AgentHUDClient } from './client.js';
import { detectActivationContext } from './activation.js';

export interface OpenCodePluginInput {
  client: {
    postSessionIdPermissionsPermissionId: (params: {
      path: { id: string; permissionID: string };
      body: { response: 'once' | 'always' | 'reject' };
    }) => Promise<boolean>;
    question?: {
      reply: (params: { requestID: string; answers: string[][] }) => Promise<unknown>;
      reject: (params: { requestID: string }) => Promise<unknown>;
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
        addActiveSession(options.initialSessionId);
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
    },
    onQuestionResolve: async (_sessionId, questionId, decision, answers) => {
      if (!input.client.question) return;
      try {
        if (decision === 'answer') {
          await input.client.question.reply({ requestID: questionId, answers });
        } else {
          await input.client.question.reject({ requestID: questionId });
        }
      } catch (err) {
        console.error('[AgentHUD Plugin] Failed to answer question via OpenCode HTTP API:', err);
      }
    }
  });

  function addActiveSession(sessionId: string): boolean {
    if (!sessionId || sessionId.startsWith('per_') || sessionId.startsWith('msg_') || sessionId.startsWith('part_') || sessionId.startsWith('call_')) return false;
    if (subagentSessions.has(sessionId)) return false;
    if (activeSessions.has(sessionId)) return false;
    activeSessions.add(sessionId);
    return true;
  }

  function registerSession(sessionId: string) {
    if (addActiveSession(sessionId) && hudClient.connected) {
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

          hudClient.sendSessionUpdated(sessionId, 'working', tool);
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
