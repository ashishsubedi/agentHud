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
});
