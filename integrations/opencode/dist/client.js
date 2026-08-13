import * as net from 'node:net';
import * as path from 'node:path';
import * as os from 'node:os';
import * as crypto from 'node:crypto';
import { encodeMessage, parseMessage } from './protocol.js';
export class AgentHUDClient {
    socketPath;
    agentVersion;
    client = null;
    buffer = '';
    isConnected = false;
    isHandshaken = false;
    reconnectTimeout = null;
    backoffDelay = 1000;
    maxBackoffDelay = 30000;
    isClosedExplicitly = false;
    clientId;
    onPermissionResolve;
    onQuestionResolve;
    onConnect;
    onDisconnect;
    constructor(options = {}) {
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
    connect() {
        if (this.isConnected || this.isClosedExplicitly)
            return;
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
                if (!line.trim())
                    continue;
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
    close() {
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
    get connected() {
        return this.isConnected && this.isHandshaken;
    }
    send(msg) {
        if (!this.client || !this.isConnected)
            return false;
        try {
            this.client.write(encodeMessage(msg));
            return true;
        }
        catch {
            return false;
        }
    }
    sendSessionStarted(sessionId, projectPath, displayName, branch, activationContext) {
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
    sendSessionUpdated(sessionId, status, currentTool, detail) {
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
    sendSessionEnded(sessionId) {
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
    sendQuestionRequested(sessionId, questionId, questions, tool) {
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
    sendPermissionRequested(sessionId, permissionId, tool, command, workingDirectory, description) {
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
    sendHello() {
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
    handleMessage(rawLine) {
        const msg = parseMessage(rawLine);
        if (!msg)
            return;
        if (msg.type === 'hello.ack') {
            this.isHandshaken = true;
            if (this.onConnect)
                this.onConnect();
        }
        else if (msg.type === 'permission.resolve') {
            const payload = msg.payload;
            if (msg.sessionId && payload?.permissionId && payload?.decision) {
                if (this.onPermissionResolve) {
                    this.onPermissionResolve(msg.sessionId, payload.permissionId, payload.decision);
                }
            }
        }
        else if (msg.type === 'question.resolve') {
            const payload = msg.payload;
            if (msg.sessionId && payload?.questionId && payload?.decision) {
                if (this.onQuestionResolve) {
                    this.onQuestionResolve(msg.sessionId, payload.questionId, payload.decision, payload.answers ?? []);
                }
            }
        }
    }
    handleDisconnect() {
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
    scheduleReconnect() {
        if (this.reconnectTimeout)
            return;
        const jitter = 0.8 + Math.random() * 0.4;
        const delay = Math.min(Math.floor(this.backoffDelay * jitter), this.maxBackoffDelay);
        this.backoffDelay = Math.min(this.backoffDelay * 2, this.maxBackoffDelay);
        this.reconnectTimeout = setTimeout(() => {
            this.reconnectTimeout = null;
            this.connect();
        }, delay);
    }
}
