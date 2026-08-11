import { AgentHUDClient } from './client.js';
export function createAgentHUDAdapter(context, socketPath, options) {
    const activeSessions = new Set();
    const hudClient = new AgentHUDClient({
        socketPath,
        onConnect: () => {
            if (options?.initialSessionId) {
                registerSession(options.initialSessionId, options.projectPath || process.cwd(), options.displayName || 'opencode');
            }
        },
        onPermissionResolve: async (sessionId, permissionId, decision) => {
            try {
                const responseValue = decision === 'approve' ? 'once' : 'reject';
                await context.client.postSessionIdPermissionsPermissionId({
                    path: { id: sessionId, permissionID: permissionId },
                    body: { response: responseValue }
                });
            }
            catch (err) {
                console.error('[AgentHUD Plugin] Failed to resolve permission via OpenCode HTTP API:', err);
            }
        }
    });
    function registerSession(sessionId, projectPath, displayName) {
        if (!sessionId)
            return;
        const name = displayName || 'opencode';
        const path = projectPath || process.cwd();
        activeSessions.add(sessionId);
        if (hudClient.connected) {
            hudClient.sendSessionStarted(sessionId, path, name);
        }
    }
    hudClient.connect();
    // Listen to OpenCode event bus
    context.app.event('session.created', (event) => {
        const sid = event?.properties?.id || event?.properties?.sessionID;
        if (sid)
            registerSession(sid);
    });
    context.app.event('session.started', (event) => {
        const sid = event?.properties?.id || event?.properties?.sessionID;
        if (sid)
            registerSession(sid);
    });
    context.app.event('session.idle', (event) => {
        const sid = event?.properties?.id || event?.properties?.sessionID;
        if (sid && hudClient.connected) {
            hudClient.sendSessionUpdated(sid, 'idle');
        }
    });
    context.app.event('session.ended', (event) => {
        const sid = event?.properties?.id || event?.properties?.sessionID;
        if (sid && hudClient.connected) {
            hudClient.sendSessionEnded(sid);
            activeSessions.delete(sid);
        }
    });
    context.app.event('permission.asked', (event) => {
        const props = event?.properties;
        if (!props || !props.id || !props.sessionID) {
            console.error('[AgentHUD Plugin] Received invalid permission.asked event payload', event);
            return;
        }
        const sessionId = props.sessionID;
        const permissionId = props.id;
        const tool = props.permission || 'unknown';
        const command = props.metadata?.command;
        if (!activeSessions.has(sessionId)) {
            registerSession(sessionId);
        }
        if (hudClient.connected) {
            hudClient.sendPermissionRequested(sessionId, permissionId, tool, command);
        }
    });
    return {
        hudClient,
        shutdown: () => hudClient.close()
    };
}
export default function AgentHUDPlugin(context) {
    return createAgentHUDAdapter(context);
}
