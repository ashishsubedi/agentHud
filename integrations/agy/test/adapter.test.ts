import { describe, it } from 'node:test';
import assert from 'node:assert';
import { createServer } from 'node:net';
import path from 'node:path';
import { handleAgyHookPayload, parseAgyHookInput } from '../src/adapter.ts';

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

  it('connects to socket, sends hello + session.started + permission.requested, and returns allow on approve', async () => {
    const socketPath = `/tmp/test-agent-hud-${Date.now()}.sock`;

    // Mock Agent HUD socket server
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
            // ACK
            socket.write(JSON.stringify({ version: 1, type: 'ack', messageId: msg.id, success: true }) + '\n');
            // Resolution decision from user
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
        toolCall: { name: 'run_command', args: { CommandLine: 'echo hello' } },
        stepIdx: 1,
        conversationId: 'conv-456',
        workspacePaths: ['/Users/test/demo']
      };

      const result = await handleAgyHookPayload(input, { socketPath, timeoutMs: 1000 });
      assert.deepStrictEqual(result, { decision: 'allow' });
    } finally {
      server.close();
    }
  });

  it('returns deny when Agent HUD resolves with deny', async () => {
    const socketPath = `/tmp/test-agent-hud-deny-${Date.now()}.sock`;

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
            socket.write(JSON.stringify({ version: 1, type: 'ack', messageId: msg.id, success: true }) + '\n');
            socket.write(JSON.stringify({
              version: 1,
              id: 'res-2',
              timestamp: new Date().toISOString(),
              agent: 'agenthud',
              sessionId: msg.sessionId,
              type: 'permission.resolve',
              payload: {
                permissionId: msg.payload.permissionId,
                decision: 'deny'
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
        toolCall: { name: 'run_command', args: { CommandLine: 'rm -rf /' } },
        stepIdx: 2,
        conversationId: 'conv-789',
        workspacePaths: ['/Users/test/danger']
      };

      const result = await handleAgyHookPayload(input, { socketPath, timeoutMs: 1000 });
      assert.strictEqual(result.decision, 'deny');
      assert.strictEqual(typeof result.reason, 'string');
    } finally {
      server.close();
    }
  });

  it('falls back to allow when Agent HUD is unavailable', async () => {
    const socketPath = `/tmp/non-existent-${Date.now()}.sock`;

    const input = {
      toolCall: { name: 'run_command', args: { CommandLine: 'ls' } },
      stepIdx: 3,
      conversationId: 'conv-fallback',
      workspacePaths: ['/Users/test/fallback']
    };

    const result = await handleAgyHookPayload(input, { socketPath, timeoutMs: 200 });
    assert.deepStrictEqual(result, { decision: 'allow' });
  });
});
