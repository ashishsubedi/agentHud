import { AgentHUDClient } from './client.js';
export function createAgentHUDAdapter(context, socketPath) {
    const hudClient = new AgentHUDClient({
        socketPath,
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
    hudClient.connect();
    // Listen to live OpenCode event bus for permission.asked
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
