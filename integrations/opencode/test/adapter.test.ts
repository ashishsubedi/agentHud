import { test, describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert';
import * as net from 'node:net';
import * as path from 'node:path';
import * as os from 'node:os';
import * as fs from 'node:fs';
import { spawnSync } from 'node:child_process';
import { parseMessage, encodeMessage } from '../dist/protocol.js';
import { AgentHUDClient } from '../dist/client.js';
import { createAgentHUDAdapter, terminalAppFor } from '../dist/index.js';

describe('OpenCode Adapter', () => {
  let tmpDir: string;
  let socketPath: string;
  let server: net.Server | null = null;
  const prevTermProgram = process.env.TERM_PROGRAM;

  beforeEach(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ahud-adapter-test-'));
    socketPath = path.join(tmpDir, 'agent-hud.sock');
    delete process.env.TERM_PROGRAM;
  });

  afterEach(() => {
    if (server) {
      server.close();
      server = null;
    }
    if (fs.existsSync(tmpDir)) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
    if (prevTermProgram === undefined) {
      delete process.env.TERM_PROGRAM;
    } else {
      process.env.TERM_PROGRAM = prevTermProgram;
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

    let adapter: ReturnType<typeof createAgentHUDAdapter>;

    const mockInput = {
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
      }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockInput, socketPath);

      // Wait for handshake then trigger event
      setTimeout(() => {
        assert.ok(adapter.hooks.event);
        adapter.hooks.event({
          event: {
            type: 'permission.asked',
            properties: {
              id: 'per_456',
              sessionID: 'ses_123',
              permission: 'bash',
              metadata: { command: 'echo test' }
            }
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

    let adapter: ReturnType<typeof createAgentHUDAdapter>;

    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true
      }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockInput, socketPath, {
        initialSessionId: 'ses_init_1',
        displayName: 'my-project',
        projectPath: '/tmp/my-project'
      });

      setTimeout(() => {
        assert.strictEqual(receivedSessionStarted, true, 'expected session.started message');
        if (adapter.hooks.event) {
          adapter.hooks.event({ event: { type: 'session.idle', properties: { sessionID: 'ses_init_1' } } });
        }
        setTimeout(() => {
          assert.strictEqual(receivedSessionUpdatedIdle, true, 'expected session.updated idle');
          adapter.shutdown();
          done();
        }, 50);
      }, 50);
    });
  });

  it('includes activation context in session.started when a terminal app is detectable', (t, done) => {
    process.env.TERM_PROGRAM = 'Ghostty';

    const ps = spawnSync('ps', ['-axo', 'pid=,comm='], { stdio: ['ignore', 'pipe', 'ignore'] });
    const ghosttyPid = ps.stdout
      .toString('utf8')
      .split('\n')
      .map((l) => l.trim().match(/^(\d+)\s+(.+)$/))
      .find((m) => m && /Ghostty/i.test(m[2]) && m[2].includes('/Applications/Ghostty.app'));
    if (!ghosttyPid) {
      t.skip('no Ghostty process running');
      done();
      return;
    }

    let activationContext: { application?: string; pid?: number } | null = null;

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
            activationContext = msg.payload.activationContext ?? null;
          }
        }
      });
    });

    let adapter: ReturnType<typeof createAgentHUDAdapter>;
    const mockInput = {
      client: { postSessionIdPermissionsPermissionId: async () => true }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockInput, socketPath, { initialSessionId: 'ses_act_1' });
      setTimeout(() => {
        adapter.shutdown();
        assert.strictEqual(activationContext?.application, 'Ghostty');
        assert.ok(typeof activationContext?.pid === 'number' && activationContext!.pid! > 0);
        done();
      }, 100);
    });
  });

  it('maps TERM_PROGRAM token to the app identity used for activation', () => {
    assert.deepStrictEqual(terminalAppFor('Ghostty'), { bundle: 'Ghostty.app', display: 'Ghostty' });
    assert.deepStrictEqual(terminalAppFor('Apple_Terminal'), { bundle: 'Terminal.app', display: 'Terminal' });
    assert.deepStrictEqual(terminalAppFor('iTerm2'), { bundle: 'iTerm.app', display: 'iTerm2' });
    assert.deepStrictEqual(terminalAppFor('WezTerm'), { bundle: 'WezTerm.app', display: 'WezTerm' });
    assert.deepStrictEqual(terminalAppFor('some-unknown-app'), undefined);
  });

  it('does not register subagent (child) sessions, only top-level sessions', (t, done) => {
    const started: string[] = [];
    let permissionFromChild: string | null = null;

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
            started.push(msg.sessionId ?? '');
          } else if (msg?.type === 'permission.requested') {
            permissionFromChild = msg.sessionId ?? null;
          }
        }
      });
    });

    let adapter: ReturnType<typeof createAgentHUDAdapter>;
    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true
      }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockInput, socketPath);

      setTimeout(() => {
        const childSession = { id: 'ses_child_1', directory: '/tmp/p', parentID: 'ses_parent_1', title: 'Child session - x', time: { created: 1, updated: 1 } };
        const parentSession = { id: 'ses_parent_1', directory: '/tmp/p', title: 'New session - x', time: { created: 1, updated: 1 } };

        adapter.hooks.event({ event: { type: 'session.created', properties: { info: childSession } } });
        adapter.hooks.event({ event: { type: 'session.created', properties: { info: parentSession } } });
        adapter.hooks.event({ event: { type: 'session.idle', properties: { sessionID: 'ses_child_1' } } });
        adapter.hooks.event({
          event: {
            type: 'permission.asked',
            properties: { id: 'per_child_1', sessionID: 'ses_child_1', permission: 'bash', metadata: {} }
          }
        });

        setTimeout(() => {
          adapter.shutdown();
          assert.deepStrictEqual(started, ['ses_parent_1'], 'child session must not be registered as a HUD session');
          assert.strictEqual(permissionFromChild, 'ses_child_1', 'permission handling for child sessions must still work');
          done();
        }, 50);
      }, 50);
    });
  });

  it('includes the git branch in session.started when project is a git repo', (t, done) => {
    const repoDir = fs.mkdtempSync(path.join(tmpDir, 'repo-'));
    let receivedBranch: string | undefined;
    let gitAvailable = true;
    const init = spawnSync('git', ['-C', repoDir, 'init', '-b', 'main'], { stdio: 'ignore' });
    if (init.status !== 0) {
      gitAvailable = false;
    } else {
      spawnSync('git', ['-C', repoDir, 'config', 'user.email', 't@t'], { stdio: 'ignore' });
      spawnSync('git', ['-C', repoDir, 'config', 'user.name', 't'], { stdio: 'ignore' });
    }
    if (!gitAvailable) {
      t.skip('git not available');
      done();
      return;
    }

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
            receivedBranch = (msg.payload as { branch?: string }).branch;
          }
        }
      });
    });

    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true
      }
    };

    server.listen(socketPath, () => {
      const adapter = createAgentHUDAdapter(mockInput, socketPath, {
        initialSessionId: 'ses_git_1',
        projectPath: repoDir
      });
      setTimeout(() => {
        assert.strictEqual(receivedBranch, 'main', 'expected branch main in session.started');
        adapter.shutdown();
        done();
      }, 50);
    });
  });

  it('does not register non-session IDs (per_, msg_, part_, call_) as fake sessions', (t, done) => {
    const startedSessions: string[] = [];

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
            startedSessions.push(msg.sessionId);
          }
        }
      });
    });

    let adapter: ReturnType<typeof createAgentHUDAdapter>;

    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true
      }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockInput, socketPath);

      setTimeout(async () => {
        if (adapter.hooks.event) {
          // Fire event with sessionID ses_real, but item id per_123
          await adapter.hooks.event({
            event: {
              type: 'permission.asked',
              properties: { id: 'per_123', sessionID: 'ses_real', permission: 'bash' }
            }
          });

          // Fire message event with item id msg_456 and sessionID ses_real
          await adapter.hooks.event({
            event: {
              type: 'message.created',
              properties: { id: 'msg_456', sessionID: 'ses_real' }
            }
          });

          // Fire part event with item id part_789 and sessionID ses_real
          await adapter.hooks.event({
            event: {
              type: 'part.created',
              properties: { id: 'part_789', sessionID: 'ses_real' }
            }
          });
        }

        setTimeout(() => {
          // Should ONLY have registered ses_real, NOT per_123, msg_456, or part_789
          assert.deepStrictEqual(startedSessions, ['ses_real']);
          adapter.shutdown();
          done();
        }, 50);
      }, 50);
    });
  });
});
