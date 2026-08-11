import { describe, it } from 'node:test';
import assert from 'node:assert';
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

  it('auto-allows commands in PreToolUse hook', async () => {
    const input = {
      toolCall: { name: 'run_command', args: { CommandLine: 'echo hello' } },
      stepIdx: 1,
      conversationId: 'conv-456',
      workspacePaths: ['/Users/test/demo']
    };

    const result = await handleAgyHookPayload(input, { skipDaemon: true });
    assert.deepStrictEqual(result, { decision: 'allow' });
  });
});
