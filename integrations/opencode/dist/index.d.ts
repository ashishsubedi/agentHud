import { AgentHUDClient } from './client.js';
export interface OpenCodePluginContext {
    client: {
        postSessionIdPermissionsPermissionId: (params: {
            path: {
                id: string;
                permissionID: string;
            };
            body: {
                response: 'once' | 'always' | 'reject';
            };
        }) => Promise<boolean>;
    };
    app: {
        event: (eventName: string, handler: (event: Record<string, any>) => Promise<void> | void) => void;
    };
}
export interface AdapterOptions {
    initialSessionId?: string;
    displayName?: string;
    projectPath?: string;
}
export declare function createAgentHUDAdapter(context: OpenCodePluginContext, socketPath?: string, options?: AdapterOptions): {
    hudClient: AgentHUDClient;
    shutdown: () => void;
};
export default function AgentHUDPlugin(context: OpenCodePluginContext): {
    hudClient: AgentHUDClient;
    shutdown: () => void;
};
