import { AgentHUDClient } from './client.ts';

export interface OpenCodePluginContext {
  client: {
    postSessionIdPermissionsPermissionId: (params: {
      path: { id: string; permissionID: string };
      body: { response: 'once' | 'always' | 'reject' };
    }) => Promise<boolean>;
  };
  app: {
    event: (eventName: string, handler: (event: Record<string, any>) => Promise<void> | void) => void;
  };
}

export function createAgentHUDAdapter(context: OpenCodePluginContext, socketPath?: string) {
  const hudClient = new AgentHUDClient({
    socketPath,
    onPermissionResolve: async (sessionId, permissionId, decision) => {
      try {
        const responseValue = decision === 'approve' ? 'once' : 'reject';
        await context.client.postSessionIdPermissionsPermissionId({
          path: { id: sessionId, permissionID: permissionId },
          body: { response: responseValue }
        });
      } catch (err) {
        console.error('[AgentHUD Plugin] Failed to resolve permission via OpenCode HTTP API:', err);
      }
    }
  });

  hudClient.connect();

  // Listen to live OpenCode event bus for permission.asked
  context.app.event('permission.asked', (event: Record<string, any>) => {
    const props = event?.properties;
    if (!props || !props.id || !props.sessionID) {
      console.error('[AgentHUD Plugin] Received invalid permission.asked event payload', event);
      return;
    }

    const sessionId = props.sessionID as string;
    const permissionId = props.id as string;
    const tool = (props.permission as string) || 'unknown';
    const command = props.metadata?.command as string | undefined;

    if (hudClient.connected) {
      hudClient.sendPermissionRequested(sessionId, permissionId, tool, command);
    }
  });

  return {
    hudClient,
    shutdown: () => hudClient.close()
  };
}

export default function AgentHUDPlugin(context: OpenCodePluginContext) {
  return createAgentHUDAdapter(context);
}
