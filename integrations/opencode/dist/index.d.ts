import { AgentHUDClient } from './client.js';
export interface OpenCodePluginInput {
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
    directory?: string;
    project?: {
        name?: string;
    };
}
export interface AdapterOptions {
    initialSessionId?: string;
    displayName?: string;
    projectPath?: string;
}
export declare function appNameFromComm(comm: string): string | undefined;
export declare function findTerminalAncestor(psLines: string, startPid: number): {
    application: string;
    pid: number;
} | undefined;
export declare function detectActivationContext(): {
    application: string;
    pid: number;
} | undefined;
export declare function createAgentHUDAdapter(input: OpenCodePluginInput, socketPath?: string, options?: AdapterOptions): {
    hudClient: AgentHUDClient;
    shutdown: () => void;
    hooks: {
        event: ({ event }: {
            event: Record<string, any>;
        }) => Promise<void>;
        'chat.message': (input: {
            sessionID?: string;
        }) => Promise<void>;
        'tool.execute.before': (input: {
            sessionID?: string;
            tool?: string;
        }) => Promise<void>;
    };
};
export default function AgentHUDPlugin(input: OpenCodePluginInput): {
    event: ({ event }: {
        event: Record<string, any>;
    }) => Promise<void>;
    'chat.message': (input: {
        sessionID?: string;
    }) => Promise<void>;
    'tool.execute.before': (input: {
        sessionID?: string;
        tool?: string;
    }) => Promise<void>;
};
