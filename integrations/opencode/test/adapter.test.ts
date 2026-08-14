import { test, describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert';
import * as net from 'node:net';
import * as path from 'node:path';
import * as os from 'node:os';
import * as fs from 'node:fs';
import { spawnSync } from 'node:child_process';
import { parseMessage, encodeMessage } from '../dist/protocol.js';
import { AgentHUDClient } from '../dist/client.js';
import { createAgentHUDAdapter } from '../dist/adapter.js';
import { appNameFromComm, findTerminalAncestor, detectActivationContext, detectTerminalTarget, setTerminalTitle } from '../dist/activation.js';
import * as pluginMod from '../dist/index.js';

describe('OpenCode Adapter', () => {
  let tmpDir: string;
  let socketPath: string;
  let server: net.Server | null = null;
  const envSnapshot: Record<string, string | undefined> = {};
  const terminalEnvVars = [
    'TERM_PROGRAM', 'GHOSTTY_RESOURCES_DIR', 'KITTY_WINDOW_ID', 'ALACRITTY_SOCKET',
    'VSCODE_INJECTION', 'VSCODE_PID', 'LC_TERMINAL',
    'HERDR_ENV', 'HERDR_PANE_ID', 'HERDR_TAB_ID', 'HERDR_WORKSPACE_ID', 'HERDR_SOCKET_PATH',
    'TMUX', 'TMUX_PANE', 'ITERM_SESSION_ID'
  ];

  beforeEach(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ahud-adapter-test-'));
    socketPath = path.join(tmpDir, 'agent-hud.sock');
    for (const k of terminalEnvVars) {
      envSnapshot[k] = process.env[k];
      delete process.env[k];
    }
  });

  afterEach(() => {
    if (server) {
      server.close();
      server = null;
    }
    if (fs.existsSync(tmpDir)) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
    for (const k of terminalEnvVars) {
      if (envSnapshot[k] === undefined) delete process.env[k];
      else process.env[k] = envSnapshot[k];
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

  describe('plugin entry exports (opencode loader boundary)', () => {
    it('exports only the plugin factory so opencode does not call helpers as plugins', () => {
      assert.deepStrictEqual(Object.keys(pluginMod).sort(), ['default']);
      assert.strictEqual(typeof pluginMod.default, 'function');
    });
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

  it('detectActivationContext matches the ancestry walk of the current process', () => {
    const ps = spawnSync('ps', ['-axo', 'pid=,ppid=,comm='], { stdio: ['ignore', 'pipe', 'ignore'] });
    const expected = findTerminalAncestor(ps.stdout.toString('utf8'), process.pid);
    const actual = detectActivationContext();
    assert.deepStrictEqual(actual, expected);
  });

  it('does not throw when comm is not a string', () => {
    assert.strictEqual(appNameFromComm(undefined as any), undefined);
    assert.strictEqual(appNameFromComm(42 as any), undefined);
    assert.strictEqual(appNameFromComm('' as any), undefined);
  });

  it('findTerminalAncestor handles undefined, null, or non-string psLines without throwing', () => {
    assert.strictEqual(findTerminalAncestor(undefined as any, 100), undefined);
    assert.strictEqual(findTerminalAncestor(null as any, 100), undefined);
    assert.strictEqual(findTerminalAncestor(42 as any, 100), undefined);
  });

  it('derives the app name from an executable path inside a .app bundle', () => {
    assert.strictEqual(appNameFromComm('/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal'), 'Terminal');
    assert.strictEqual(appNameFromComm('/Applications/Ghostty.app/Contents/MacOS/Ghostty'), 'Ghostty');
    assert.strictEqual(appNameFromComm('/Applications/iTerm.app/Contents/MacOS/iTerm'), 'iTerm');
    assert.strictEqual(appNameFromComm('/bin/zsh'), undefined);
    assert.strictEqual(appNameFromComm('/usr/local/bin/opencode'), undefined);
  });

  it('walks process ancestry to the owning terminal app without hardcoded names', () => {
    const ps = [
      '1 0 /sbin/launchd',
      '100 1 /usr/libexec/logd',
      '200 100 /System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal',
      '300 200 /bin/zsh',
      '400 300 /usr/local/bin/opencode'
    ].join('\n');

    const found = findTerminalAncestor(ps, 400);
    assert.deepStrictEqual(found, { application: 'Terminal', pid: 200 });
  });

  it('returns undefined when no .app ancestor exists in the tree', () => {
    const ps = ['1 0 /sbin/launchd', '300 1 /bin/zsh', '400 300 /usr/local/bin/opencode'].join('\n');
    assert.strictEqual(findTerminalAncestor(ps, 400), undefined);
  });

  it('aliases iTerm.app bundle to its display name iTerm2', () => {
    const ps = ['200 1 /Applications/iTerm.app/Contents/MacOS/iTerm', '300 200 /bin/zsh', '400 300 /usr/local/bin/opencode'].join('\n');
    assert.deepStrictEqual(findTerminalAncestor(ps, 400), { application: 'iTerm2', pid: 200 });
  });

  it('detectActivationContext falls back to TERM_PROGRAM or terminal env when ancestry has no .app', () => {
    process.env.TERM_PROGRAM = 'ghostty';
    const ctx = detectActivationContext();
    assert.strictEqual(ctx?.application, 'Ghostty');

    process.env.TERM_PROGRAM = 'Apple_Terminal';
    const ctx2 = detectActivationContext();
    assert.strictEqual(ctx2?.application, 'Terminal');

    process.env.TERM_PROGRAM = 'vscode';
    const ctx3 = detectActivationContext();
    assert.strictEqual(ctx3?.application, 'Code');

    delete process.env.TERM_PROGRAM;
    process.env.GHOSTTY_RESOURCES_DIR = '/Applications/Ghostty.app/Contents/Resources/ghostty';
    const ctx4 = detectActivationContext();
    assert.strictEqual(ctx4?.application, 'Ghostty');
    delete process.env.GHOSTTY_RESOURCES_DIR;
  });

  describe('detectTerminalTarget', () => {
    it('detects Herdr pane target from environment variables', () => {
      const target = detectTerminalTarget({
        HERDR_ENV: '1',
        HERDR_PANE_ID: 'pane-999',
        HERDR_TAB_ID: 'tab-888',
        HERDR_WORKSPACE_ID: 'ws-777',
        HERDR_SOCKET_PATH: '/tmp/herdr.sock'
      });
      assert.deepStrictEqual(target, {
        kind: 'herdr',
        paneId: 'pane-999',
        tabId: 'tab-888',
        workspaceId: 'ws-777',
        socketPath: '/tmp/herdr.sock'
      });
    });

    it('detects tmux pane target from TMUX_PANE and TMUX', () => {
      const target = detectTerminalTarget({
        TMUX_PANE: '%5',
        TMUX: '/tmp/tmux-501/default,1234,0'
      });
      assert.deepStrictEqual(target, {
        kind: 'tmux',
        paneId: '%5',
        socketPath: '/tmp/tmux-501/default'
      });
    });

    it('detects Ghostty target from TERM_PROGRAM and includes PID', () => {
      const target = detectTerminalTarget({
        TERM_PROGRAM: 'ghostty'
      }, 12345);
      assert.strictEqual(target?.kind, 'ghostty');
      assert.strictEqual(target?.processPid, 12345);
    });

    it('detects iTerm2 target from ITERM_SESSION_ID', () => {
      const target = detectTerminalTarget({
        ITERM_SESSION_ID: 'w0t0p0:guid-123'
      }, 12345);
      assert.strictEqual(target?.kind, 'iterm2');
      assert.strictEqual(target?.sessionGuid, 'w0t0p0:guid-123');
    });

    it('returns undefined when no target environment is present', () => {
      const target = detectTerminalTarget({});
      assert.strictEqual(target, undefined);
    });

    it('attaches terminalTarget in detectActivationContext when present', () => {
      process.env.HERDR_PANE_ID = 'pane-123';
      process.env.HERDR_TAB_ID = 'tab-abc';
      const ctx = detectActivationContext();
      assert.strictEqual(ctx?.terminalTarget?.kind, 'herdr');
      assert.strictEqual(ctx?.terminalTarget?.paneId, 'pane-123');
      assert.strictEqual(ctx?.terminalTarget?.tabId, 'tab-abc');
      delete process.env.HERDR_PANE_ID;
      delete process.env.HERDR_TAB_ID;
    });
  });

  it('maps the always decision to the always HTTP response', (t, done) => {
    let httpApiBody: any = null;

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
          } else if (msg?.type === 'permission.requested') {
            socket.write(JSON.stringify({
              version: 1, id: 'res-1', type: 'permission.resolve',
              timestamp: new Date().toISOString(), agent: 'agenthud',
              sessionId: 'ses_123',
              payload: { permissionId: 'per_456', decision: 'always' }
            }) + '\n');
          }
        }
      });
    });

    let adapter: ReturnType<typeof createAgentHUDAdapter>;

    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async (params: any) => {
          httpApiBody = params.body;
          assert.strictEqual(params.body.response, 'always');
          adapter.shutdown();
          done();
          return true;
        }
      }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockInput, socketPath);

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

  it('sets terminal title with short sessionId via OSC sequence', () => {
    let written = '';
    const mockStream = {
      write: (str: string) => {
        written += str;
      }
    };
    setTerminalTitle('OpenCode', 'ses_123456789abc', mockStream);
    assert.strictEqual(written, '\x1b]0;OpenCode [789abc]\x07');
  });

  it('writes OSC sequence directly to target tty path when provided', () => {
    const openedPaths: string[] = [];
    const writtenData: string[] = [];
    let closed = false;

    setTerminalTitle('OpenCode', 'ses_123456789abc', {
      ttyPath: '/dev/ttys042',
      openSync: (p) => {
        openedPaths.push(p);
        return 99;
      },
      writeSync: (fd, data) => {
        writtenData.push(data);
        return data.length;
      },
      closeSync: (fd) => {
        closed = true;
      }
    });

    assert.deepStrictEqual(openedPaths, ['/dev/ttys042']);
    assert.deepStrictEqual(writtenData, ['\x1b]0;OpenCode [789abc]\x07']);
    assert.strictEqual(closed, true);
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

  it('translates question.asked to question.requested and answers via client.question.reply', (t, done) => {
    let receivedQuestionRequested = false;
    let replyCalled: any = null;
    let mockSocket: net.Socket | null = null;
    const questions = [
      { question: 'Which framework?', header: 'Framework',
        options: [{ label: 'SwiftUI', description: 'native' }, { label: 'AppKit' }],
        multiple: false, custom: true }
    ];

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
          } else if (msg?.type === 'question.requested') {
            receivedQuestionRequested = true;
            assert.strictEqual(msg.sessionId, 'ses_q1');
            assert.strictEqual(msg.payload.questionId, 'que_789');
            assert.deepStrictEqual(msg.payload.questions, questions);
            socket.write(JSON.stringify({
              version: 1, id: 'res-1', type: 'question.resolve',
              timestamp: new Date().toISOString(), agent: 'agenthud',
              sessionId: 'ses_q1',
              payload: { questionId: 'que_789', decision: 'answer', answers: [['SwiftUI']] }
            }) + '\n');
          }
        }
      });
    });

    let adapter: ReturnType<typeof createAgentHUDAdapter>;
    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true,
        question: {
          reply: async (params: any) => {
            replyCalled = params;
            assert.strictEqual(receivedQuestionRequested, true);
            assert.strictEqual(params.requestID, 'que_789');
            assert.deepStrictEqual(params.answers, [['SwiftUI']]);
            assert.strictEqual(params.directory, '/tmp/qproj', 'reply must route to the owning directory instance');
            adapter.shutdown();
            done();
          },
          reject: async () => {
            assert.fail('reject should not be called');
          }
        }
      }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockInput, socketPath, { projectPath: '/tmp/qproj' });
      setTimeout(() => {
        assert.ok(adapter.hooks.event);
        adapter.hooks.event({
          event: {
            type: 'question.asked',
            properties: { id: 'que_789', sessionID: 'ses_q1', questions, tool: { messageID: 'msg_1', callID: 'call_1' } }
          }
        });
      }, 50);
    });
  });

  it('maps a question reject decision to client.question.reject', (t, done) => {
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
          } else if (msg?.type === 'question.requested') {
            socket.write(JSON.stringify({
              version: 1, id: 'res-1', type: 'question.resolve',
              timestamp: new Date().toISOString(), agent: 'agenthud',
              sessionId: msg.sessionId,
              payload: { questionId: msg.payload.questionId, decision: 'reject', answers: [] }
            }) + '\n');
          }
        }
      });
    });

    let adapter: ReturnType<typeof createAgentHUDAdapter>;
    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true,
        question: {
          reply: async () => {
            assert.fail('reply should not be called');
          },
          reject: async (params: any) => {
            assert.strictEqual(params.requestID, 'que_999');
            assert.strictEqual(params.directory, '/tmp/qproj', 'reject must route to the owning directory instance');
            adapter.shutdown();
            done();
          }
        }
      }
    };

    server.listen(socketPath, () => {
      adapter = createAgentHUDAdapter(mockInput, socketPath, { projectPath: '/tmp/qproj' });
      setTimeout(() => {
        adapter.hooks.event({
          event: {
            type: 'question.asked',
            properties: { id: 'que_999', sessionID: 'ses_q2',
              questions: [{ question: 'Continue?', header: 'Proceed' }] }
          }
        });
      }, 50);
    });
  });

  it('ignores malformed question.asked payloads (no forward)', (t, done) => {
    let questionRequestedCount = 0;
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
          } else if (msg?.type === 'question.requested') {
            questionRequestedCount += 1;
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
        await adapter.hooks.event({ event: { type: 'question.asked', properties: { sessionID: 'ses_x' } } });
        await adapter.hooks.event({ event: { type: 'question.asked', properties: { id: 'que_x' } } });
        await adapter.hooks.event({ event: { type: 'question.asked', properties: {} } });
        setTimeout(() => {
          assert.strictEqual(questionRequestedCount, 0);
          adapter.shutdown();
          done();
        }, 50);
      }, 50);
    });
  });

  it('does not invent an answer when there is no HUD socket connection', (t, done) => {
    let replyCalled = false;
    let rejectCalled = false;
    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true,
        question: {
          reply: async () => { replyCalled = true; },
          reject: async () => { rejectCalled = true; }
        }
      }
    };

    const adapter = createAgentHUDAdapter(mockInput, path.join(tmpDir, 'no-such-server.sock'));
    setTimeout(async () => {
      await adapter.hooks.event({
        event: {
          type: 'question.asked',
          properties: { id: 'que_123', sessionID: 'ses_x',
            questions: [{ question: 'Go?', header: 'Next' }] }
        }
      });
      setTimeout(() => {
        assert.strictEqual(replyCalled, false, 'must not invent an answer while disconnected');
        assert.strictEqual(rejectCalled, false);
        adapter.shutdown();
        done();
      }, 100);
    }, 100);
  });

  it('re-registers active sessions with session.started after a reconnect (no session flash)', (t, done) => {
    let startedCount = 0;
    let connections = 0;
    const mockInput = {
      client: { postSessionIdPermissionsPermissionId: async () => true }
    };

    server = net.createServer((socket) => {
      connections += 1;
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
            startedCount += 1;
            if (connections === 1) {
              setTimeout(() => socket.destroy(), 20); // simulate a connection blip
            }
          }
        }
      });
    });

    server.listen(socketPath, () => {
      const adapter = createAgentHUDAdapter(mockInput, socketPath, {
        initialSessionId: 'ses_reconnect_1',
        projectPath: '/tmp/p'
      });

      const startedAt = Date.now();
      const poll = setInterval(() => {
        if (connections >= 2 && startedCount >= 2) {
          clearInterval(poll);
          adapter.shutdown();
          assert.strictEqual(startedCount, 2, 'session.started must be sent once per connection');
          done();
        } else if (Date.now() - startedAt > 5000) {
          clearInterval(poll);
          adapter.shutdown();
          assert.fail(`expected a real reconnect (${connections} conns, ${startedCount} started)`);
        }
      }, 50);
    });
  });

  it('maps busy / message.created / tool.execute.before and status.type to session status', (t, done) => {
    const received: string[] = [];
    const mockInput = {
      client: { postSessionIdPermissionsPermissionId: async () => true }
    };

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
          } else if (msg?.type === 'session.updated') {
            received.push(msg.payload.status as string);
          }
        }
      });
    });

    server.listen(socketPath, () => {
      const adapter = createAgentHUDAdapter(mockInput, socketPath, {
        initialSessionId: 'ses_map_1',
        projectPath: '/tmp/p'
      });

      setTimeout(async () => {
        const event = adapter.hooks.event;
        await event({ event: { type: 'session.busy', properties: { sessionID: 'ses_map_1' } } });
        await event({ event: { type: 'message.created', properties: { sessionID: 'ses_map_1' } } });
        await event({ event: { type: 'tool.execute.before', properties: { sessionID: 'ses_map_1' } } });
        await event({ event: { type: 'session.updated', properties: { sessionID: 'ses_map_1', status: { type: 'working' } } } });
        await event({ event: { type: 'session.updated', properties: { sessionID: 'ses_map_1', status: { type: 'idle' } } } });

        setTimeout(() => {
          assert.deepStrictEqual(received, ['working', 'working', 'working', 'working', 'idle']);
          adapter.shutdown();
          done();
        }, 100);
      }, 50);
    });
  });

  it('syncs existing sessions on startup from client.session.list without waiting for a message event', (t, done) => {
    let receivedSessionStarted = false;
    let startedSessionId = '';
    const beforeStart = Date.now();

    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true,
        session: {
          list: async () => [
            { id: 'ses_startup_1', directory: '/tmp/my-proj', time: { created: beforeStart + 1000, updated: beforeStart + 1000 } }
          ]
        }
      },
      directory: '/tmp/my-proj'
    };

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
            startedSessionId = msg.sessionId ?? '';
          }
        }
      });
    });

    server.listen(socketPath, () => {
      const adapter = createAgentHUDAdapter(mockInput, socketPath, {
        projectPath: '/tmp/my-proj'
      });

      setTimeout(() => {
        try {
          assert.strictEqual(receivedSessionStarted, true, 'session.started should be sent on startup');
          assert.strictEqual(startedSessionId, 'ses_startup_1');
          adapter.shutdown();
          done();
        } catch (err) {
          adapter.shutdown();
          done(err);
        }
      }, 150);
    });
  });

  it('ends previous session and replaces it with new session when new session starts (/new or /clear)', (t, done) => {
    const events: { type: string; sessionId: string }[] = [];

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
          } else if (msg?.type === 'session.started' || msg?.type === 'session.ended') {
            events.push({ type: msg.type, sessionId: msg.sessionId ?? '' });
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
        initialSessionId: 'ses_first',
        projectPath: '/tmp/proj'
      });

      setTimeout(async () => {
        // User runs /new or /clear -> session.created for ses_second
        await adapter.hooks.event({
          event: {
            type: 'session.created',
            properties: {
              info: { id: 'ses_second', directory: '/tmp/proj', title: 'New session 2' }
            }
          }
        });

        setTimeout(() => {
          try {
            assert.deepStrictEqual(events, [
              { type: 'session.started', sessionId: 'ses_first' },
              { type: 'session.ended', sessionId: 'ses_first' },
              { type: 'session.started', sessionId: 'ses_second' }
            ]);
            adapter.shutdown();
            done();
          } catch (err) {
            adapter.shutdown();
            done(err);
          }
        }, 50);
      }, 50);
    });
  });

  it('does not sync a stale history session, only registers the session the user starts chatting in', (t, done) => {
    const events: { type: string; sessionId: string }[] = [];
    const beforeStart = Date.now();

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
          } else if (msg?.type === 'session.started' || msg?.type === 'session.ended') {
            events.push({ type: msg.type, sessionId: msg.sessionId ?? '' });
          }
        }
      });
    });

    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true,
        session: {
          list: async () => [
            // Old session left over from a previous run / sibling instance.
            { id: 'ses_history_old', directory: '/tmp/proj', time: { created: beforeStart - 60000, updated: beforeStart - 60000 } }
          ]
        }
      }
    };

    server.listen(socketPath, () => {
      const adapter = createAgentHUDAdapter(mockInput, socketPath, {
        projectPath: '/tmp/proj'
      });

      setTimeout(async () => {
        // User starts chatting in a fresh session -> chat.message for ses_chat_new
        await adapter.hooks['chat.message']({ sessionID: 'ses_chat_new' });

        setTimeout(() => {
          try {
            assert.deepStrictEqual(events, [
              { type: 'session.started', sessionId: 'ses_chat_new' }
            ]);
            adapter.shutdown();
            done();
          } catch (err) {
            adapter.shutdown();
            done(err);
          }
        }, 50);
      }, 50);
    });
  });

  it('multiple independent adapter instances (simulating separate terminal tabs) maintain independent sessions', (t, done) => {
    const events: { type: string; sessionId: string }[] = [];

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
          } else if (msg?.type === 'session.started' || msg?.type === 'session.ended') {
            events.push({ type: msg.type, sessionId: msg.sessionId ?? '' });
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
      // Tab 1
      const adapter1 = createAgentHUDAdapter(mockInput, socketPath, {
        initialSessionId: 'ses_tab1',
        projectPath: '/tmp/proj1'
      });

      // Tab 2
      const adapter2 = createAgentHUDAdapter(mockInput, socketPath, {
        initialSessionId: 'ses_tab2',
        projectPath: '/tmp/proj2'
      });

      setTimeout(async () => {
        // Tab 1 runs /new
        await adapter1.hooks.event({
          event: {
            type: 'session.created',
            properties: { info: { id: 'ses_tab1_new', directory: '/tmp/proj1' } }
          }
        });

        setTimeout(() => {
          try {
            // Both tabs started; tab 1 replaced its session; tab 2 was never ended
            assert.deepStrictEqual(events, [
              { type: 'session.started', sessionId: 'ses_tab1' },
              { type: 'session.started', sessionId: 'ses_tab2' },
              { type: 'session.ended', sessionId: 'ses_tab1' },
              { type: 'session.started', sessionId: 'ses_tab1_new' }
            ]);
            adapter1.shutdown();
            adapter2.shutdown();
            done();
          } catch (err) {
            adapter1.shutdown();
            adapter2.shutdown();
            done(err);
          }
        }, 50);
      }, 50);
    });
  });

  it('does not claim a sibling tab session on startup sync when it predates the adapter', (t, done) => {
    const beforeStart = Date.now();
    let receivedSessionStarted = false;
    let startedSessionId = '';

    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true,
        session: {
          list: async () => [
            // Another tab's session already running in the same directory; it was
            // created before THIS adapter started and must never be claimed.
            { id: 'ses_sibling', directory: '/tmp/my-proj', time: { created: beforeStart - 60000, updated: beforeStart - 1000 } }
          ]
        }
      },
      directory: '/tmp/my-proj'
    };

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
            startedSessionId = msg.sessionId ?? '';
          }
        }
      });
    });

    server.listen(socketPath, () => {
      const adapter = createAgentHUDAdapter(mockInput, socketPath, { projectPath: '/tmp/my-proj' });

      setTimeout(() => {
        try {
          assert.strictEqual(receivedSessionStarted, false, 'must not claim a sibling tab session');
          assert.strictEqual(startedSessionId, '');
          adapter.shutdown();
          done();
        } catch (err) {
          adapter.shutdown();
          done(err);
        }
      }, 150);
    });
  });

  it('same-directory tabs sync their own session only and never end a sibling session', (t, done) => {
    const beforeStart = Date.now();
    const events: { type: string; sessionId: string }[] = [];

    const mockInput = {
      client: {
        postSessionIdPermissionsPermissionId: async () => true,
        session: {
          list: async () => [
            // Sibling tab 1's session: created long ago but actively being used
            // (most recently updated) — the exact case that fools a naive sync.
            { id: 'ses_sibling', directory: '/tmp/proj', time: { created: beforeStart - 60000, updated: beforeStart + 70000 } },
            // This tab's own session: created after the adapter started.
            { id: 'ses_mine', directory: '/tmp/proj', time: { created: beforeStart + 60000, updated: beforeStart + 60000 } }
          ]
        }
      },
      directory: '/tmp/proj'
    };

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
          } else if (msg?.type === 'session.started' || msg?.type === 'session.ended') {
            events.push({ type: msg.type, sessionId: msg.sessionId ?? '' });
          }
        }
      });
    });

    server.listen(socketPath, () => {
      const adapter = createAgentHUDAdapter(mockInput, socketPath, { projectPath: '/tmp/proj' });

      setTimeout(async () => {
        // User starts chatting in this tab's own session
        await adapter.hooks['chat.message']({ sessionID: 'ses_mine' });

        setTimeout(() => {
          try {
            assert.ok(events.some((e) => e.type === 'session.started' && e.sessionId === 'ses_mine'),
              'this tab must register its own session');
            assert.ok(!events.some((e) => e.type === 'session.started' && e.sessionId === 'ses_sibling'),
              'must never claim the sibling tab session');
            assert.ok(!events.some((e) => e.type === 'session.ended' && e.sessionId === 'ses_sibling'),
              'must never end the sibling tab session');
            adapter.shutdown();
            done();
          } catch (err) {
            adapter.shutdown();
            done(err);
          }
        }, 50);
      }, 50);
    });
  });
});

