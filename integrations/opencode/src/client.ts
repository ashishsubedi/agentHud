import * as net from 'node:net';
import * as path from 'node:path';
import * as os from 'node:os';
import * as crypto from 'node:crypto';
import type {
  MessageEnvelope,
  PermissionResolvePayload,
  QuestionResolvePayload,
  SessionActivationContext
} from './protocol.js';
import {
  encodeMessage,
  parseMessage
} from './protocol.js';

export interface AgentHUDClientOptions {
  socketPath?: string;
  agentVersion?: string;
  onPermissionResolve?: (sessionId: string, permissionId: string, decision: 'approve' | 'always' | 'deny') => void;
  onQuestionResolve?: (sessionId: string, questionId: string, decision: 'answer' | 'reject', answers: string[][]) => void;
  onConnect?: () => void;
  onDisconnect?: () => void;
}

export class AgentHUDClient {
  private socketPath: string;
  private agentVersion: string;
  private client: net.Socket | null = null;
  private buffer = '';
  private isConnected = false;
  private isHandshaken = false;
  private reconnectTimeout: NodeJS.Timeout | null = null;
  private backoffDelay = 1000;
  private maxBackoffDelay = 30000;
  private isClosedExplicitly = false;
  private clientId: string;
  private onPermissionResolve?: (sessionId: string, permissionId: string, decision: 'approve' | 'always' | 'deny') => void;
  private onQuestionResolve?: (sessionId: string, questionId: string, decision: 'answer' | 'reject', answers: string[][]) => void;
  private onConnect?: () => void;
  private onDisconnect?: () => void;

  constructor(options: AgentHUDClientOptions = {}) {
    this.socketPath =
      options.socketPath ||
      path.join(os.homedir(), 'Library', 'Application Support', 'AgentHUD', 'agent-hud.sock');
    this.agentVersion = options.agentVersion || '1.0.0';
    this.clientId = crypto.randomUUID();
    this.onPermissionResolve = options.onPermissionResolve;
    this.onQuestionResolve = options.onQuestionResolve;
    this.onConnect = options.onConnect;
    this.onDisconnect = options.onDisconnect;
  }

  public connect(): void {
    if (this.isConnected || this.isClosedExplicitly) return;

    this.client = net.createConnection(this.socketPath, () => {
      this.isConnected = true;
      this.backoffDelay = 1000;
      this.sendHello();
    });

    this.client.on('data', (data) => {
      this.buffer += data.toString('utf8');
      const lines = this.buffer.split('\n');
      this.buffer = lines.pop() ?? '';

      for (const line of lines) {
        if (!line.trim()) continue;
        this.handleMessage(line);
      }
    });

    this.client.on('end', () => {
      this.handleDisconnect();
    });

    this.client.on('error', () => {
      this.handleDisconnect();
    });
  }

  public close(): void {
    this.isClosedExplicitly = true;
    if (this.reconnectTimeout) {
      clearTimeout(this.reconnectTimeout);
      this.reconnectTimeout = null;
    }
    if (this.client) {
      this.client.destroy();
      this.client = null;
    }
    this.isConnected = false;
    this.isHandshaken = false;
  }

  public get connected(): boolean {
    return this.isConnected && this.isHandshaken;
  }

  public send(msg: MessageEnvelope): boolean {
    if (!this.client || !this.isConnected) return false;
    try {
      this.client.write(encodeMessage(msg));
      return true;
    } catch {
      return false;
    }
  }

  public sendSessionStarted(
    sessionId: string,
    projectPath: string,
    displayName: string,
    branch?: string,
    activationContext?: SessionActivationContext
  ): boolean {
    return this.send({
      version: 1,
      id: crypto.randomUUID(),
      type: 'session.started',
      timestamp: new Date().toISOString(),
      agent: 'opencode',
      sessionId,
      payload: { projectPath, displayName, branch, activationContext }
    });
  }

  public sendSessionUpdated(sessionId: string, status: 'idle' | 'working', currentTool?: string, detail?: string): boolean {
    return this.send({
      version: 1,
      id: crypto.randomUUID(),
      type: 'session.updated',
      timestamp: new Date().toISOString(),
      agent: 'opencode',
      sessionId,
      payload: { status, currentTool, detail }
    });
  }

  public sendSessionEnded(sessionId: string): boolean {
    return this.send({
      version: 1,
      id: crypto.randomUUID(),
      type: 'session.ended',
      timestamp: new Date().toISOString(),
      agent: 'opencode',
      sessionId,
      payload: {}
    });
  }

  public sendQuestionRequested(
    sessionId: string,
    questionId: string,
    questions: unknown[],
    tool?: string
  ): boolean {
    return this.send({
      version: 1,
      id: crypto.randomUUID(),
      type: 'question.requested',
      timestamp: new Date().toISOString(),
      agent: 'opencode',
      sessionId,
      payload: { questionId, tool, questions }
    });
  }

  public sendPermissionRequested(
    sessionId: string,
    permissionId: string,
    tool: string,
    command?: string,
    workingDirectory?: string,
    description?: string
  ): boolean {
    return this.send({
      version: 1,
      id: crypto.randomUUID(),
      type: 'permission.requested',
      timestamp: new Date().toISOString(),
      agent: 'opencode',
      sessionId,
      payload: {
        permissionId,
        tool,
        command,
        workingDirectory,
        description
      }
    });
  }

  private sendHello(): void {
    this.send({
      version: 1,
      id: crypto.randomUUID(),
      type: 'hello',
      timestamp: new Date().toISOString(),
      agent: 'opencode',
      payload: {
        clientId: this.clientId,
        pid: process.pid,
        agentVersion: this.agentVersion
      }
    });
  }

  private handleMessage(rawLine: string): void {
    const msg = parseMessage(rawLine);
    if (!msg) return;

    if (msg.type === 'hello.ack') {
      this.isHandshaken = true;
      if (this.onConnect) this.onConnect();
    } else if (msg.type === 'permission.resolve') {
      const payload = msg.payload as unknown as PermissionResolvePayload;
      if (msg.sessionId && payload?.permissionId && payload?.decision) {
        if (this.onPermissionResolve) {
          this.onPermissionResolve(msg.sessionId, payload.permissionId, payload.decision);
        }
      }
    } else if (msg.type === 'question.resolve') {
      const payload = msg.payload as unknown as QuestionResolvePayload;
      if (msg.sessionId && payload?.questionId && payload?.decision) {
        if (this.onQuestionResolve) {
          this.onQuestionResolve(msg.sessionId, payload.questionId, payload.decision, payload.answers ?? []);
        }
      }
    }
  }

  private handleDisconnect(): void {
    const wasConnected = this.isConnected;
    this.isConnected = false;
    this.isHandshaken = false;
    if (this.client) {
      this.client.destroy();
      this.client = null;
    }
    if (wasConnected && this.onDisconnect) {
      this.onDisconnect();
    }

    if (!this.isClosedExplicitly) {
      this.scheduleReconnect();
    }
  }

  private scheduleReconnect(): void {
    if (this.reconnectTimeout) return;
    const jitter = 0.8 + Math.random() * 0.4;
    const delay = Math.min(Math.floor(this.backoffDelay * jitter), this.maxBackoffDelay);
    this.backoffDelay = Math.min(this.backoffDelay * 2, this.maxBackoffDelay);

    this.reconnectTimeout = setTimeout(() => {
      this.reconnectTimeout = null;
      this.connect();
    }, delay);
  }
}
