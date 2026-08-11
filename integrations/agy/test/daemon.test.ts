import { describe, it } from 'node:test';
import assert from 'node:assert';
import { createServer } from 'node:net';
import path from 'node:path';
import { startOrGetDaemon, ensureAgySession } from '../src/daemon.ts';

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
});
