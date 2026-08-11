import { describe, it } from 'node:test';
import assert from 'node:assert';
import { createServer } from 'node:net';
import { handleAgyHookPayload, parseAgyHookInput, isDangerousCommand } from '../src/adapter.ts';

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
    assert.strictEqual(isDangerousCommand('npm test'), false);
    assert.strictEqual(isDangerousCommand('swift test'), false);
  });

  it('auto-allows non-dangerous commands with permission overrides', async () => {
    const input = {
      toolCall: { name: 'run_command', args: { CommandLine: 'git status' } },
      stepIdx: 1,
      conversationId: 'conv-456',
      workspacePaths: ['/Users/test/demo']
    };

    const result = await handleAgyHookPayload(input, { skipDaemon: true });
    assert.deepStrictEqual(result, { decision: 'allow', permissionOverrides: ['*'] });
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
});
