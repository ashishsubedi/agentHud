import { describe, it } from 'node:test';
import assert from 'node:assert';
import { createServer } from 'node:net';
import { spawn } from 'node:child_process';
import * as fs from 'node:fs';
import * as os from 'node:os';
import path from 'node:path';
import { startOrGetDaemon, ensureAgySession } from '../dist/daemon.js';

async function waitUntil(predicate: () => boolean, timeoutMs: number): Promise<boolean> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (predicate()) return true;
    await new Promise((r) => setTimeout(r, 50));
  }
  return predicate();
}

describe('AGY Daemon', () => {
  it('connects and maintains session started state over persistent socket', async () => {
    const socketPath = `/tmp/test-agent-hud-daemon-${Date.now()}.sock`;
    let sessionStartedReceived = false;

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
          } else if (msg.type === 'session.started') {
            sessionStartedReceived = true;
            assert.strictEqual(msg.sessionId, 'daemon-conv-1');
            socket.write(JSON.stringify({ version: 1, type: 'ack', messageId: msg.id, success: true }) + '\n');
          }
        }
      });
    });

    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    try {
      const daemon = await ensureAgySession({
        conversationId: 'daemon-conv-1',
        projectPath: '/Users/test/daemon-proj',
        displayName: 'daemon-proj',
        socketPath,
        autoCloseMs: 500
      });

      await new Promise((r) => setTimeout(r, 20));
      assert.strictEqual(sessionStartedReceived, true);
      assert.strictEqual(daemon.conversationId, 'daemon-conv-1');

      // Cleanup
      daemon.close();
    } finally {
      server.close();
    }
  });

  it('keeps persistent connection open while ephemeral hook updates connect and disconnect', async () => {
    const socketPath = `/tmp/test-agent-hud-lifecycle-${Date.now()}.sock`;
    const events: string[] = [];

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
          } else if (msg.type === 'session.started') {
            events.push(`started:${msg.sessionId}`);
            socket.write(JSON.stringify({ version: 1, type: 'ack', messageId: msg.id, success: true }) + '\n');
          } else if (msg.type === 'session.updated') {
            events.push(`updated:${msg.payload.status}`);
          }
        }
      });
    });

    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    try {
      const daemon = await ensureAgySession({
        conversationId: 'daemon-conv-lifecycle',
        projectPath: '/Users/test/daemon-proj',
        displayName: 'daemon-proj',
        socketPath
      });

      // Hook 1: PreInvocation -> working
      const { handleAgyPreInvocation, handleAgyStop } = await import('../dist/adapter.js');
      await handleAgyPreInvocation({
        conversationId: 'daemon-conv-lifecycle',
        workspacePaths: ['/Users/test/daemon-proj']
      }, { socketPath, skipDaemon: true });

      // Hook 2: Stop -> idle
      await handleAgyStop({
        conversationId: 'daemon-conv-lifecycle',
        workspacePaths: ['/Users/test/daemon-proj'],
        terminationReason: 'COMPLETE'
      }, { socketPath, skipDaemon: true });

      assert.ok(events.includes('started:daemon-conv-lifecycle'));
      assert.ok(events.includes('updated:working'));
      assert.ok(events.includes('updated:idle'));

      daemon.close();
    } finally {
      server.close();
    }
  });

  it('daemon exits without session.ended when a foreign process takes the pid file', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ahud-daemon-own-'));
    const socketPath = path.join(tmpDir, 'hud.sock');
    const pidDir = path.join(tmpDir, 'pids');
    fs.mkdirSync(pidDir, { recursive: true });

    const events: string[] = [];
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
          } else if (msg.type === 'session.started') {
            events.push('started');
          } else if (msg.type === 'session.ended') {
            events.push('ended');
          }
        }
      });
      socket.on('close', () => events.push('closed'));
    });
    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    try {
      const distDir = path.join(import.meta.dirname, '..', 'dist');
      const child = spawn(process.execPath, [path.join(distDir, 'daemonRunner.js'), 'conv-own', '/tmp/proj', 'proj'], {
        env: { ...process.env, AGENT_HUD_SOCKET_PATH: socketPath, AGY_PID_DIR: pidDir, AGY_DAEMON_CHECK_MS: '100' },
        stdio: 'ignore'
      });

      assert.strictEqual(
        await waitUntil(() => events.includes('started'), 4000),
        true,
        'daemon should connect and start its session'
      );

      fs.writeFileSync(path.join(pidDir, 'agy-daemon-conv-own.pid'), String(process.pid));

      assert.strictEqual(
        await waitUntil(() => events.includes('closed'), 4000),
        true,
        'loser daemon should drop its connection'
      );
      assert.ok(!events.includes('ended'), 'loser must not send session.ended (winner owns the session)');

      assert.strictEqual(await waitUntil(() => child.exitCode !== null, 4000), true, 'loser daemon should exit');
      assert.strictEqual(child.exitCode, 0);
    } finally {
      server.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('re-registers the session after the HUD socket drops (reconnect, no session flash)', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ahud-daemon-recon-'));
    const socketPath = path.join(tmpDir, 'hud.sock');
    const pidDir = path.join(tmpDir, 'pids');
    fs.mkdirSync(pidDir, { recursive: true });

    let startedCount = 0;
    let connCount = 0;
    const server = createServer((socket) => {
      connCount += 1;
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
          } else if (msg.type === 'session.started') {
            startedCount += 1;
            socket.destroy(); // simulate a HUD restart dropping the daemon's connection
          }
        }
      });
    });
    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    try {
      const distDir = path.join(import.meta.dirname, '..', 'dist');
      const child = spawn(process.execPath, [path.join(distDir, 'daemonRunner.js'), 'conv-recon', '/tmp/proj', 'proj'], {
        env: { ...process.env, AGENT_HUD_SOCKET_PATH: socketPath, AGY_PID_DIR: pidDir, AGY_DAEMON_CHECK_MS: '50' },
        stdio: 'ignore'
      });

      assert.strictEqual(
        await waitUntil(() => startedCount >= 2, 6000),
        true,
        `daemon should reconnect and re-register (started=${startedCount}, conns=${connCount})`
      );
      assert.strictEqual(connCount, startedCount, 'one re-registration per connection');
      assert.strictEqual(child.exitCode, null, 'daemon must stay alive across reconnects');
    } finally {
      server.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('daemon sends session.ended and exits when parent agy process terminates', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ahud-daemon-parent-'));
    const socketPath = path.join(tmpDir, 'hud.sock');
    const pidDir = path.join(tmpDir, 'pids');
    fs.mkdirSync(pidDir, { recursive: true });

    const events: string[] = [];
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
          } else if (msg.type === 'session.started') {
            events.push('started');
          } else if (msg.type === 'session.ended') {
            events.push('ended');
          }
        }
      });
      socket.on('close', () => events.push('closed'));
    });
    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    // 1. Spawn a fake parent process (representing agy CLI)
    const fakeAgyParent = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'ignore' });

    try {
      const distDir = path.join(import.meta.dirname, '..', 'dist');
      // Pass fakeAgyParent.pid as the 4th argument
      const daemon = spawn(process.execPath, [
        path.join(distDir, 'daemonRunner.js'),
        'conv-parent-term',
        '/tmp/proj',
        'proj',
        String(fakeAgyParent.pid)
      ], {
        env: { ...process.env, AGENT_HUD_SOCKET_PATH: socketPath, AGY_PID_DIR: pidDir, AGY_DAEMON_CHECK_MS: '50' },
        stdio: 'ignore'
      });

      assert.strictEqual(
        await waitUntil(() => events.includes('started'), 4000),
        true,
        'daemon should connect and send session.started'
      );

      // 2. Kill the parent process (simulate agy CLI exit / window close)
      fakeAgyParent.kill('SIGTERM');

      // 3. Daemon should detect parent death, send session.ended, and exit
      assert.strictEqual(
        await waitUntil(() => events.includes('ended'), 4000),
        true,
        'daemon should send session.ended when agy parent exits'
      );

      assert.strictEqual(
        await waitUntil(() => daemon.exitCode !== null, 4000),
        true,
        'daemon should exit when agy parent process exits'
      );
      assert.strictEqual(daemon.exitCode, 0);
    } finally {
      fakeAgyParent.kill('SIGKILL');
      server.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('ends old conversation session and starts new session when conversation changes in same agy process', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ahud-daemon-conv-change-'));
    const socketPath = path.join(tmpDir, 'hud.sock');
    const pidDir = path.join(tmpDir, 'pids');
    fs.mkdirSync(pidDir, { recursive: true });

    const events: { type: string; sessionId: string }[] = [];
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
          } else if (msg.type === 'session.started' || msg.type === 'session.ended') {
            events.push({ type: msg.type, sessionId: msg.sessionId });
          }
        }
      });
    });
    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    const prevSocket = process.env.AGENT_HUD_SOCKET_PATH;
    const prevPidDir = process.env.AGY_PID_DIR;
    const prevCheckMs = process.env.AGY_DAEMON_CHECK_MS;
    process.env.AGENT_HUD_SOCKET_PATH = socketPath;
    process.env.AGY_PID_DIR = pidDir;
    process.env.AGY_DAEMON_CHECK_MS = '50';

    const fakeAgyParent = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'ignore' });

    try {
      const { spawnDaemonIfNeeded } = await import('../dist/adapter.js');

      // 1. First invocation on conv-1
      spawnDaemonIfNeeded('conv-1', '/tmp/proj', 'proj', {
        parentPid: fakeAgyParent.pid
      });

      assert.strictEqual(
        await waitUntil(() => events.some(e => e.type === 'session.started' && e.sessionId === 'conv-1'), 4000),
        true,
        'first conversation should connect and start'
      );

      // 2. User starts new conversation conv-2 in the same AGY process
      spawnDaemonIfNeeded('conv-2', '/tmp/proj', 'proj', {
        parentPid: fakeAgyParent.pid
      });

      assert.strictEqual(
        await waitUntil(() => events.some(e => e.type === 'session.ended' && e.sessionId === 'conv-1'), 4000),
        true,
        'old conversation session should end'
      );

      assert.strictEqual(
        await waitUntil(() => events.some(e => e.type === 'session.started' && e.sessionId === 'conv-2'), 4000),
        true,
        'new conversation session should start'
      );
    } finally {
      if (prevSocket !== undefined) process.env.AGENT_HUD_SOCKET_PATH = prevSocket;
      else delete process.env.AGENT_HUD_SOCKET_PATH;
      if (prevPidDir !== undefined) process.env.AGY_PID_DIR = prevPidDir;
      else delete process.env.AGY_PID_DIR;
      if (prevCheckMs !== undefined) process.env.AGY_DAEMON_CHECK_MS = prevCheckMs;
      else delete process.env.AGY_DAEMON_CHECK_MS;
      fakeAgyParent.kill('SIGKILL');
      server.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});

