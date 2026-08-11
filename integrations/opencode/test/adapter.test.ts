import { test, describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert';
import * as net from 'node:net';
import * as path from 'node:path';
import * as os from 'node:os';
import * as fs from 'node:fs';
import { parseMessage, encodeMessage } from '../dist/protocol.js';
import { AgentHUDClient } from '../dist/client.js';
import { createAgentHUDAdapter } from '../dist/index.js';

describe('OpenCode Adapter', () => {
  let tmpDir: string;
  let socketPath: string;
  let server: net.Server | null = null;

  beforeEach(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ahud-adapter-test-'));
    socketPath = path.join(tmpDir, 'agent-hud.sock');
  });

  afterEach(() => {
    if (server) {
      server.close();
      server = null;
    }
    if (fs.existsSync(tmpDir)) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('parses and encodes messages correctly', () => {
    const raw = '{"version":1,"id":"123","type":"hello","timestamp":"2026-08-11T00:00:00Z","agent":"opencode","payload":{}}\n';
    const parsed = parseMessage(raw);
    assert.strictEqual(parsed?.version, 1);
    assert.strictEqual(parsed?.type, 'hello');

    const encoded = encodeMessage(parsed!);
    assert.ok(encoded.endsWith('\n'));
    assert.ok(encoded.includes('"version":1'));
  });

  it('connects to mock HUD socket and completes handshake', (t, done) => {
    server = net.createServer((socket) => {
      let buf = '';
      socket.on('data', (data) => {
        buf += data.toString();
        if (buf.includes('\n')) {
          const line = buf.trim();
          const msg = parseMessage(line);
          if (msg?.type === 'hello') {
            socket.write(JSON.stringify({
              version: 1,
              id: 'ack-1',
              type: 'hello.ack',
              timestamp: new Date().toISOString(),
              agent: 'agenthud',
              payload: { serverVersion: '0.1.0' }
            }) + '\n');
          }
        }
      });
    });

    server.listen(socketPath, () => {
      const client = new AgentHUDClient({
        socketPath,
        onConnect: () => {
          assert.strictEqual(client.connected, true);
          client.close();
          done();
        }
      });
      client.connect();
    });
  });

  it('translates permission.asked event to socket message and resolves via HTTP API', (t, done) => {
    let receivedPermissionRequested = false;
    let httpApiResolved = false;
    let mockSocket: net.Socket | null = null;

    server = net.createServer((socket) => {
      mockSocket = socket;
      let buf = '';
      socket.on('data', (data) => {
        buf += data.toString();
        const lines = buf.split('\n');
        buf = lines.pop() ?? '';
        for (const line of lines) {
          if (!line.trim()) continue;
          const msg = parseMessage(line);
          if (msg?.type === 'hello') {
            socket.write(JSON.stringify({
              version: 1, id: 'ack-1', type: 'hello.ack',
              timestamp: new Date().toISOString(), agent: 'agenthud',
              payload: { serverVersion: '0.1.0' }
            }) + '\n');
          } else if (msg?.type === 'permission.requested') {
            receivedPermissionRequested = true;
            assert.strictEqual(msg.sessionId, 'ses_123');
            assert.strictEqual(msg.payload.permissionId, 'per_456');

            // Send permission.resolve decision from mock HUD back over socket
            socket.write(JSON.stringify({
              version: 1, id: 'res-1', type: 'permission.resolve',
              timestamp: new Date().toISOString(), agent: 'agenthud',
              sessionId: 'ses_123',
              payload: { permissionId: 'per_456', decision: 'approve' }
            }) + '\n');
          }
        }
      });
    });

    let permissionAskedHandler: ((e: any) => void) | null = null;
    let adapter: ReturnType<typeof createAgentHUDAdapter>;

    const mockContext = {
      client: {
        postSessionIdPermissionsPermissionId: async (params: any) => {
          assert.strictEqual(params.path.id, 'ses_123');
          assert.strictEqual(params.path.permissionID, 'per_456');
          assert.strictEqual(params.body.response, 'once');
          httpApiResolved = true;
          assert.strictEqual(receivedPermissionRequested, true);
          assert.strictEqual(httpApiResolved, true);
          adapter.shutdown();
          done();
          return true;
        }
      },
      app: {
        event: (eventName: string, handler: any) => {
          if (eventName === 'permission.asked') {
            permissionAskedHandler = handler;
          }
        }
      }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockContext, socketPath);

      // Wait for handshake then trigger event
      setTimeout(() => {
        assert.ok(permissionAskedHandler);
        permissionAskedHandler!({
          type: 'permission.asked',
          properties: {
            id: 'per_456',
            sessionID: 'ses_123',
            permission: 'bash',
            metadata: { command: 'echo test' }
          }
        });
      }, 50);
    });
  });

  it('registers session.started immediately on connection and handles session activity events', (t, done) => {
    let receivedSessionStarted = false;
    let receivedSessionUpdatedWorking = false;
    let receivedSessionUpdatedIdle = false;

    server = net.createServer((socket) => {
      let buf = '';
      socket.on('data', (data) => {
        buf += data.toString();
        const lines = buf.split('\n');
        buf = lines.pop() ?? '';
        for (const line of lines) {
          if (!line.trim()) continue;
          const msg = parseMessage(line);
          if (msg?.type === 'hello') {
            socket.write(JSON.stringify({
              version: 1, id: 'ack-1', type: 'hello.ack',
              timestamp: new Date().toISOString(), agent: 'agenthud',
              payload: { serverVersion: '0.1.0' }
            }) + '\n');
          } else if (msg?.type === 'session.started') {
            receivedSessionStarted = true;
            assert.strictEqual(msg.sessionId, 'ses_init_1');
          } else if (msg?.type === 'session.updated') {
            if (msg.payload.status === 'working') {
              receivedSessionUpdatedWorking = true;
            } else if (msg.payload.status === 'idle') {
              receivedSessionUpdatedIdle = true;
            }
          }
        }
      });
    });

    let sessionCreatedHandler: ((e: any) => void) | null = null;
    let sessionIdleHandler: ((e: any) => void) | null = null;
    let adapter: ReturnType<typeof createAgentHUDAdapter>;

    const mockContext = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true
      },
      app: {
        event: (eventName: string, handler: any) => {
          if (eventName === 'session.created' || eventName === 'session.started') {
            sessionCreatedHandler = handler;
          } else if (eventName === 'session.idle') {
            sessionIdleHandler = handler;
          }
        }
      }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockContext, socketPath, {
        initialSessionId: 'ses_init_1',
        displayName: 'my-project',
        projectPath: '/tmp/my-project'
      });

      setTimeout(() => {
        assert.strictEqual(receivedSessionStarted, true, 'expected session.started message');
        if (sessionIdleHandler) {
          sessionIdleHandler({ properties: { sessionID: 'ses_init_1' } });
        }
        setTimeout(() => {
          assert.strictEqual(receivedSessionUpdatedIdle, true, 'expected session.updated idle');
          adapter.shutdown();
          done();
        }, 50);
      }, 50);
    });
  });
});
