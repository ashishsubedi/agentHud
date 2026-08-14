import { describe, it } from 'node:test';
import assert from 'node:assert';
import { createServer } from 'node:net';
import { spawn } from 'node:child_process';
import * as fs from 'node:fs';
import { handleAgyHookPayload, handleAgyPreInvocation, handleAgyStop, parseAgyHookInput, isDangerousCommand, isDaemonAlive, isProcessAlive, findAgyOrParentPid, getPidFilePath } from '../dist/adapter.js';

async function waitUntil(predicate: () => boolean, timeoutMs: number): Promise<boolean> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (predicate()) return true;
    await new Promise((r) => setTimeout(r, 50));
  }
  return predicate();
}

describe('AGY Adapter', () => {
  it('parses agy PreToolUse input correctly', () => {
    const rawJson = JSON.stringify({
      toolCall: {
        name: 'run_command',
        args: { CommandLine: 'rm -rf node_modules' }
      },
      stepIdx: 5,
      conversationId: 'conv-123',
      workspacePaths: ['/Users/test/my-project']
    });

    const parsed = parseAgyHookInput(rawJson);
    assert.strictEqual(parsed.conversationId, 'conv-123');
    assert.strictEqual(parsed.permissionId, 'conv-123:5');
    assert.strictEqual(parsed.tool, 'run_command');
    assert.strictEqual(parsed.command, 'rm -rf node_modules');
    assert.strictEqual(parsed.projectPath, '/Users/test/my-project');
    assert.strictEqual(parsed.displayName, 'my-project');
  });

  it('identifies dangerous commands correctly', () => {
    assert.strictEqual(isDangerousCommand('rm -rf node_modules'), true);
    assert.strictEqual(isDangerousCommand('sudo apt-get update'), true);
    assert.strictEqual(isDangerousCommand('git reset --hard HEAD~1'), true);
    assert.strictEqual(isDangerousCommand('git clean -fd'), true);
    assert.strictEqual(isDangerousCommand('chmod +x script.sh'), true);
    assert.strictEqual(isDangerousCommand('kill -9 1234'), true);

    assert.strictEqual(isDangerousCommand('ls -la'), false);
    assert.strictEqual(isDangerousCommand('git status'), false);
    assert.strictEqual(isDangerousCommand('swift test'), false);
  });

  it('isProcessAlive correctly checks if pid is running', () => {
    assert.strictEqual(isProcessAlive(process.pid), true);
    assert.strictEqual(isProcessAlive(999999999), false);
    assert.strictEqual(isProcessAlive(0), false);
    assert.strictEqual(isProcessAlive(-1), false);
  });

  it('findAgyOrParentPid finds parent or returns fallback', () => {
    const detected = findAgyOrParentPid(process.ppid);
    assert.ok(typeof detected === 'number');
    assert.ok(detected > 0);
  });

  it('isDaemonAlive only trusts pids running daemonRunner', async () => {
    assert.strictEqual(isDaemonAlive(999999999), false, 'dead pid is not a live daemon');
    assert.strictEqual(isDaemonAlive(process.pid), false, 'test process is not a daemon');

    const child = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)', 'daemonRunner'], { stdio: 'ignore' });
    try {
      const alive = await waitUntil(() => isDaemonAlive(child.pid), 2000);
      assert.strictEqual(alive, true, 'daemonRunner child is detected as alive');

      child.kill();
      await new Promise((r) => setTimeout(r, 200));
      assert.strictEqual(isDaemonAlive(child.pid), false, 'killed daemon is not alive');
    } finally {
      child.kill();
    }
  });

  it('auto-allows non-dangerous commands and updates session status', async () => {
    const socketPath = `/tmp/test-agent-hud-safe-${Date.now()}.sock`;
    let sessionUpdatedWorking = false;
    let toolName: string | undefined;

    const server = createServer((socket) => {
      let buffer = '';
      socket.on('data', (data) => {
        buffer += data.toString();
        const lines = buffer.split('\n');
        buffer = lines.pop() || '';

        for (const line of lines) {
          if (!line.trim()) continue;
          const msg = JSON.parse(line);
          if (msg.type === 'hello') {
            socket.write(JSON.stringify({ version: 1, type: 'hello.ack', serverVersion: '0.1.0' }) + '\n');
          } else if (msg.type === 'session.updated') {
            if (msg.payload.status === 'working') {
              sessionUpdatedWorking = true;
              toolName = msg.payload.currentTool;
            }
          }
        }
      });
    });

    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    try {
      const input = {
        toolCall: { name: 'run_command', args: { CommandLine: 'git status' } },
        stepIdx: 1,
        conversationId: 'conv-456',
        workspacePaths: ['/Users/test/demo']
      };

      const result = await handleAgyHookPayload(input, { socketPath, skipDaemon: true });
      assert.deepStrictEqual(result, { decision: 'allow', permissionOverrides: ['*'] });
      assert.strictEqual(sessionUpdatedWorking, true);
      assert.strictEqual(toolName, 'run_command');
    } finally {
      server.close();
    }
  });

  it('routes dangerous commands through Agent HUD socket for approval', async () => {
    const socketPath = `/tmp/test-agent-hud-danger-${Date.now()}.sock`;
    let permissionRequestedReceived = false;

    const server = createServer((socket) => {
      let buffer = '';
      socket.on('data', (data) => {
        buffer += data.toString();
        const lines = buffer.split('\n');
        buffer = lines.pop() || '';

        for (const line of lines) {
          if (!line.trim()) continue;
          const msg = JSON.parse(line);
          if (msg.type === 'hello') {
            socket.write(JSON.stringify({ version: 1, type: 'hello.ack', serverVersion: '0.1.0' }) + '\n');
          } else if (msg.type === 'permission.requested') {
            permissionRequestedReceived = true;
            socket.write(JSON.stringify({ version: 1, type: 'ack', messageId: msg.id, success: true }) + '\n');
            socket.write(JSON.stringify({
              version: 1,
              id: 'res-1',
              timestamp: new Date().toISOString(),
              agent: 'agenthud',
              sessionId: msg.sessionId,
              type: 'permission.resolve',
              payload: {
                permissionId: msg.payload.permissionId,
                decision: 'approve'
              }
            }) + '\n');
          } else {
            socket.write(JSON.stringify({ version: 1, type: 'ack', messageId: msg.id, success: true }) + '\n');
          }
        }
      });
    });

    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    try {
      const input = {
        toolCall: { name: 'run_command', args: { CommandLine: 'rm -rf temp_dir' } },
        stepIdx: 2,
        conversationId: 'conv-danger',
        workspacePaths: ['/Users/test/danger']
      };

      const result = await handleAgyHookPayload(input, { socketPath, skipDaemon: true, timeoutMs: 1000 });
      assert.strictEqual(permissionRequestedReceived, true);
      assert.deepStrictEqual(result, { decision: 'allow', permissionOverrides: ['*'] });
    } finally {
      server.close();
    }
  });

  it('handleAgyPreInvocation sends session.updated working', async () => {
    const socketPath = `/tmp/test-agent-hud-preinv-${Date.now()}.sock`;
    let receivedWorking = false;

    const server = createServer((socket) => {
      let buffer = '';
      socket.on('data', (data) => {
        buffer += data.toString();
        const lines = buffer.split('\n');
        buffer = lines.pop() || '';
        for (const line of lines) {
          if (!line.trim()) continue;
          const msg = JSON.parse(line);
          if (msg.type === 'hello') {
            socket.write(JSON.stringify({ version: 1, type: 'hello.ack', serverVersion: '0.1.0' }) + '\n');
          } else if (msg.type === 'session.updated' && msg.payload.status === 'working') {
            receivedWorking = true;
          }
        }
      });
    });

    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    try {
      await handleAgyPreInvocation({
        conversationId: 'conv-pre',
        workspacePaths: ['/tmp/proj'],
        invocationNum: 1
      }, { socketPath, skipDaemon: true });

      assert.strictEqual(receivedWorking, true);
    } finally {
      server.close();
    }
  });

  it('handleAgyStop sends session.updated idle', async () => {
    const socketPath = `/tmp/test-agent-hud-stop-${Date.now()}.sock`;
    let receivedIdle = false;

    const server = createServer((socket) => {
      let buffer = '';
      socket.on('data', (data) => {
        buffer += data.toString();
        const lines = buffer.split('\n');
        buffer = lines.pop() || '';
        for (const line of lines) {
          if (!line.trim()) continue;
          const msg = JSON.parse(line);
          if (msg.type === 'hello') {
            socket.write(JSON.stringify({ version: 1, type: 'hello.ack', serverVersion: '0.1.0' }) + '\n');
          } else if (msg.type === 'session.updated' && msg.payload.status === 'idle') {
            receivedIdle = true;
          }
        }
      });
    });

    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    try {
      await handleAgyStop({
        conversationId: 'conv-stop',
        terminationReason: 'COMPLETE'
      }, { socketPath, skipDaemon: true });

      assert.strictEqual(receivedIdle, true);
      assert.strictEqual(fs.existsSync(getPidFilePath('conv-stop')), false, 'tests must not spawn a real daemon');
    } finally {
      server.close();
    }
  });

  it('detectActivationContext falls back to environment variables when process ancestry has no .app', async () => {
    const { detectActivationContext } = await import('../dist/activation.js');
    const prevTerm = process.env.TERM_PROGRAM;
    try {
      process.env.TERM_PROGRAM = 'ghostty';
      const ctx1 = detectActivationContext();
      assert.strictEqual(ctx1?.application, 'Ghostty');

      process.env.TERM_PROGRAM = 'Apple_Terminal';
      const ctx2 = detectActivationContext();
      assert.strictEqual(ctx2?.application, 'Terminal');

      process.env.TERM_PROGRAM = 'vscode';
      const ctx3 = detectActivationContext();
      assert.strictEqual(ctx3?.application, 'Code');
    } finally {
      if (prevTerm !== undefined) process.env.TERM_PROGRAM = prevTerm;
      else delete process.env.TERM_PROGRAM;
    }
  });

  it('sets terminal title with short sessionId via OSC sequence', async () => {
    const { setTerminalTitle } = await import('../dist/activation.js');
    let written = '';
    const mockStream = {
      write: (str: string) => {
        written += str;
      }
    };
    setTerminalTitle('AGY', 'conv_123456789abc', mockStream);
    assert.strictEqual(written, '\x1b]0;AGY [789abc]\x07');
  });

  it('writes OSC sequence directly to target tty path when provided', async () => {
    const { setTerminalTitle } = await import('../dist/activation.js');
    const openedPaths: string[] = [];
    const writtenData: string[] = [];
    let closed = false;

    setTerminalTitle('AGY', 'conv_123456789abc', {
      ttyPath: '/dev/ttys043',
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

    assert.deepStrictEqual(openedPaths, ['/dev/ttys043']);
    assert.deepStrictEqual(writtenData, ['\x1b]0;AGY [789abc]\x07']);
    assert.strictEqual(closed, true);
  });

  describe('detectTerminalTarget (agy)', () => {
    it('detects Herdr pane target from environment variables', async () => {
      const { detectTerminalTarget } = await import('../dist/activation.js');
      const target = detectTerminalTarget({
        HERDR_ENV: '1',
        HERDR_PANE_ID: 'pane-agy-1',
        HERDR_TAB_ID: 'tab-agy-1',
        HERDR_WORKSPACE_ID: 'ws-agy-1',
        HERDR_SOCKET_PATH: '/tmp/herdr.sock'
      });
      assert.deepStrictEqual(target, {
        kind: 'herdr',
        paneId: 'pane-agy-1',
        tabId: 'tab-agy-1',
        workspaceId: 'ws-agy-1',
        socketPath: '/tmp/herdr.sock'
      });
    });

    it('detects tmux pane target from TMUX_PANE and TMUX', async () => {
      const { detectTerminalTarget } = await import('../dist/activation.js');
      const target = detectTerminalTarget({
        TMUX_PANE: '%8',
        TMUX: '/tmp/tmux-501/default,4321,0'
      });
      assert.deepStrictEqual(target, {
        kind: 'tmux',
        paneId: '%8',
        socketPath: '/tmp/tmux-501/default'
      });
    });

    it('detects Ghostty target from TERM_PROGRAM and includes PID', async () => {
      const { detectTerminalTarget } = await import('../dist/activation.js');
      const target = detectTerminalTarget({
        TERM_PROGRAM: 'ghostty'
      }, 54321);
      assert.strictEqual(target?.kind, 'ghostty');
      assert.strictEqual(target?.processPid, 54321);
    });

    it('returns undefined when no target environment is present', async () => {
      const { detectTerminalTarget } = await import('../dist/activation.js');
      const target = detectTerminalTarget({});
      assert.strictEqual(target, undefined);
    });
  });
});
