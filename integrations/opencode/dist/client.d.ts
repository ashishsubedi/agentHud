import type { MessageEnvelope } from './protocol.js';
export interface AgentHUDClientOptions {
    socketPath?: string;
    agentVersion?: string;
    onPermissionResolve?: (sessionId: string, permissionId: string, decision: 'approve' | 'always' | 'deny') => void;
    onQuestionResolve?: (sessionId: string, questionId: string, decision: 'answer' | 'reject', answers: string[][]) => void;
    onConnect?: () => void;
    onDisconnect?: () => void;
}
export declare class AgentHUDClient {
    private socketPath;
    private agentVersion;
    private client;
    private buffer;
    private isConnected;
    private isHandshaken;
    private reconnectTimeout;
    private backoffDelay;
    private maxBackoffDelay;
    private isClosedExplicitly;
    private clientId;
    private onPermissionResolve?;
    private onQuestionResolve?;
    private onConnect?;
    private onDisconnect?;
    constructor(options?: AgentHUDClientOptions);
    connect(): void;
    close(): void;
    get connected(): boolean;
    send(msg: MessageEnvelope): boolean;
    sendSessionStarted(sessionId: string, projectPath: string, displayName: string, branch?: string, activationContext?: {
        application: string;
        pid: number;
    }): boolean;
    sendSessionUpdated(sessionId: string, status: 'idle' | 'working', currentTool?: string, detail?: string): boolean;
    sendSessionEnded(sessionId: string): boolean;
    sendQuestionRequested(sessionId: string, questionId: string, questions: unknown[], tool?: string): boolean;
    sendPermissionRequested(sessionId: string, permissionId: string, tool: string, command?: string, workingDirectory?: string, description?: string): boolean;
    private sendHello;
    private handleMessage;
    private handleDisconnect;
    private scheduleReconnect;
}
