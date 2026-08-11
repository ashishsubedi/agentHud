import * as path from 'node:path';
import { spawnSync } from 'node:child_process';
import { AgentHUDClient } from './client.js';
function getGitBranch(projectPath) {
    const result = spawnSync('git', ['-C', projectPath, 'branch', '--show-current'], {
        stdio: ['ignore', 'pipe', 'ignore'],
        timeout: 2000
    });
    if (result.status !== 0)
        return undefined;
    const branch = result.stdout.toString('utf8').trim();
    return branch || undefined;
}
const TERMINAL_APPS = {
    Ghostty: { bundle: 'Ghostty.app', display: 'Ghostty' },
    Apple_Terminal: { bundle: 'Terminal.app', display: 'Terminal' },
    iTerm2: { bundle: 'iTerm.app', display: 'iTerm2' },
    WezTerm: { bundle: 'WezTerm.app', display: 'WezTerm' },
    kitty: { bundle: 'kitty.app', display: 'kitty' }
};
export function terminalAppFor(token) {
    if (!token)
        return undefined;
    return TERMINAL_APPS[token];
}
function getActivationContext() {
    const term = terminalAppFor(process.env.TERM_PROGRAM);
    if (!term)
        return undefined;
    const result = spawnSync('ps', ['-axo', 'pid=,comm='], { stdio: ['ignore', 'pipe', 'ignore'], timeout: 2000 });
    if (result.status !== 0)
        return undefined;
    const match = result.stdout
        .toString('utf8')
        .split('\n')
        .map((line) => line.trim().match(/^(\d+)\s+(.+)$/))
        .find((m) => m && m[2].includes(term.bundle));
    if (!match)
        return undefined;
    return { application: term.display, pid: Number(match[1]) };
}
function extractSessionId(event) {
    if (!event)
        return undefined;
    if (typeof event.properties?.sessionID === 'string')
        return event.properties.sessionID;
    if (typeof event.sessionID === 'string')
        return event.sessionID;
    const type = event.type || '';
    if (type === 'session.created' ||
        type === 'session.started' ||
        type === 'session.idle' ||
        type === 'session.ended' ||
        type === 'session.deleted' ||
        type === 'session.status' ||
        type === 'session.updated') {
        const id = event.properties?.id || event.properties?.info?.id || event.id;
        if (typeof id === 'string' &&
            !id.startsWith('per_') &&
            !id.startsWith('msg_') &&
            !id.startsWith('part_') &&
            !id.startsWith('call_')) {
            return id;
        }
    }
    return undefined;
}
export function createAgentHUDAdapter(input, socketPath, options) {
    const activeSessions = new Set();
    const subagentSessions = new Set();
    const activationContext = getActivationContext();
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
                const responseValue = decision === 'approve' ? 'once' : 'reject';
                await input.client.postSessionIdPermissionsPermissionId({
                    path: { id: sessionId, permissionID: permissionId },
                    body: { response: responseValue }
                });
            }
            catch (err) {
                console.error('[AgentHUD Plugin] Failed to resolve permission via OpenCode HTTP API:', err);
            }
        }
    });
    function registerSession(sessionId) {
        if (!sessionId || sessionId.startsWith('per_') || sessionId.startsWith('msg_') || sessionId.startsWith('part_') || sessionId.startsWith('call_'))
            return;
        if (subagentSessions.has(sessionId))
            return;
        if (activeSessions.has(sessionId))
            return;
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
            event: async ({ event }) => {
                if (!event)
                    return;
                const type = event.type;
                const sid = extractSessionId(event);
                if ((type === 'session.created' || type === 'session.updated' || type === 'session.started') &&
                    event?.properties?.info?.parentID &&
                    typeof event?.properties?.info?.id === 'string') {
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
                if (!hudClient.connected || !sid)
                    return;
                if (type === 'session.idle' || event?.properties?.status === 'idle') {
                    hudClient.sendSessionUpdated(sid, 'idle');
                }
                else if (type === 'session.working' ||
                    event?.properties?.status === 'working' ||
                    type.startsWith('session.next.')) {
                    hudClient.sendSessionUpdated(sid, 'working');
                }
                else if (type === 'permission.asked') {
                    const props = event?.properties;
                    if (!props || !props.id || !props.sessionID) {
                        console.error('[AgentHUD Plugin] Received invalid permission.asked event payload', event);
                        return;
                    }
                    const sessionId = props.sessionID;
                    const permissionId = props.id;
                    const tool = props.permission || 'unknown';
                    const command = props.metadata?.command;
                    hudClient.sendSessionUpdated(sessionId, 'working', tool);
                    hudClient.sendPermissionRequested(sessionId, permissionId, tool, command);
                }
            },
            'chat.message': async (input) => {
                if (input?.sessionID) {
                    registerSession(input.sessionID);
                    if (hudClient.connected) {
                        hudClient.sendSessionUpdated(input.sessionID, 'working');
                    }
                }
            },
            'tool.execute.before': async (input) => {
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
export default function AgentHUDPlugin(input) {
    const adapter = createAgentHUDAdapter(input);
    return adapter.hooks;
}
