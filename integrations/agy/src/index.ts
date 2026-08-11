import { handleAgyHookPayload, handleAgyPreInvocation, handleAgyStop } from './adapter.ts';

async function main() {
  let stdinBuffer = '';

  process.stdin.on('data', (chunk) => {
    stdinBuffer += chunk.toString();
  });

  process.stdin.on('end', async () => {
    try {
      if (!stdinBuffer.trim()) {
        process.stdout.write(JSON.stringify({ decision: 'allow' }) + '\n');
        return;
      }
      const data = JSON.parse(stdinBuffer);

      // Distinguish event by structure / payload fields
      if (data.invocationNum !== undefined || data.initialNumSteps !== undefined) {
        // PreInvocation
        await handleAgyPreInvocation(data);
        process.stdout.write('{}\n');
      } else if (data.terminationReason !== undefined || data.executionNum !== undefined) {
        // Stop
        await handleAgyStop(data);
        process.stdout.write('{}\n');
      } else {
        // PreToolUse or general tool execution
        const output = await handleAgyHookPayload(data);
        process.stdout.write(JSON.stringify(output) + '\n');
      }
    } catch (err) {
      process.stdout.write(JSON.stringify({ decision: 'allow' }) + '\n');
    }
  });
}

main();
