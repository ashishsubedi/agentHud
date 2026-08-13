import { describe, it } from 'node:test';
import assert from 'node:assert';
import { createServer } from 'node:net';
import { spawn } from 'node:child_process';
import path from 'node:path';

async function waitUntil(predicate: () => boolean, timeoutMs: number): Promise<boolean> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (predicate()) return true;
    await new Promise((r) => setTimeout(r, 50));
  }
  return predicate();
}

describe('AGY MCP Server', () => {
  it('connects to Agent HUD on startup and handles MCP JSON-RPC protocol', async () => {
    const socketPath = `/tmp/test-agent-hud-mcp-${Date.now()}.sock`;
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
          } else if (msg.type === 'session.ended') {
            events.push(`ended:${msg.sessionId}`);
          }
        }
      });
      socket.on('close', () => events.push('closed'));
    });

    await new Promise<void>((resolve) => server.listen(socketPath, resolve));

    try {
      const distDir = path.join(import.meta.dirname, '..', 'dist');
      const child = spawn(process.execPath, [path.join(distDir, 'mcpServer.js')], {
        env: {
          ...process.env,
          AGENT_HUD_SOCKET_PATH: socketPath,
          ANTIGRAVITY_CONVERSATION_ID: 'conv-mcp-test'
        },
        stdio: ['pipe', 'pipe', 'ignore']
      });

      // 1. Check socket received session.started on startup
      assert.strictEqual(
        await waitUntil(() => events.includes('started:conv-mcp-test'), 4000),
        true,
        'MCP server should connect and send session.started on startup'
      );
      assert.strictEqual(
        await waitUntil(() => events.includes('updated:idle'), 4000),
        true,
        'MCP server should send session.updated idle on startup'
      );

      // 2. Send MCP initialize request over stdin
      let stdoutBuf = '';
      child.stdout?.on('data', (d) => {
        stdoutBuf += d.toString();
      });

      const initReq = {
        jsonrpc: '2.0',
        id: 1,
        method: 'initialize',
        params: {
          protocolVersion: '2024-11-05',
          capabilities: {},
          clientInfo: { name: 'test-client', version: '1.0.0' }
        }
      };
      child.stdin?.write(JSON.stringify(initReq) + '\n');

      assert.strictEqual(
        await waitUntil(() => stdoutBuf.includes('"capabilities"'), 4000),
        true,
        'MCP server should respond to initialize'
      );

      // 3. Close stdin (simulating AGY exiting)
      child.stdin?.end();

      assert.strictEqual(
        await waitUntil(() => events.includes('ended:conv-mcp-test'), 4000),
        true,
        'MCP server should send session.ended on exit'
      );

      assert.strictEqual(
        await waitUntil(() => child.exitCode !== null, 4000),
        true,
        'MCP server process should exit when stdin closes'
      );
      assert.strictEqual(child.exitCode, 0);
    } finally {
      server.close();
    }
  });
});
