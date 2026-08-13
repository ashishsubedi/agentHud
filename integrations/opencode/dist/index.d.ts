import { type OpenCodePluginInput } from './adapter.js';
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
        args?: any;
        description?: string;
    }) => Promise<void>;
};
