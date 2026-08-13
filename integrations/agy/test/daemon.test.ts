import { describe, it } from 'node:test';
import assert from 'node:assert';
import { createServer } from 'node:net';
import path from 'node:path';
import { startOrGetDaemon, ensureAgySession } from '../dist/daemon.js';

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
});
