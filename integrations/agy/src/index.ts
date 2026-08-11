import { handleAgyHookPayload } from './adapter.ts';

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
      const output = await handleAgyHookPayload(stdinBuffer);
      process.stdout.write(JSON.stringify(output) + '\n');
    } catch (err) {
      process.stdout.write(JSON.stringify({ decision: 'allow' }) + '\n');
    }
  });
}

main();
