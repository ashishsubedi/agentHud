import { ensureAgySession, type AgySessionHandle } from './daemon.js';
import path from 'node:path';

async function main() {
  const conversationId = process.env.ANTIGRAVITY_CONVERSATION_ID || `agy-${process.ppid}`;
  const projectPath = process.cwd();
  const displayName = path.basename(projectPath) || 'AGY Session';

  let session: AgySessionHandle | null = null;

  try {
    session = await ensureAgySession({
      conversationId,
      projectPath,
      displayName
    });
    session.updateStatus('idle');
  } catch {
    // If Agent HUD socket is unavailable, continue silently as MCP server
  }

  function handleExit() {
    if (session) {
      session.close();
      session = null;
    }
    process.exit(0);
  }

  process.on('SIGTERM', handleExit);
  process.on('SIGINT', handleExit);
  process.on('exit', () => {
    if (session) {
      session.close();
      session = null;
    }
  });

  let buffer = '';

  process.stdin.on('data', (chunk) => {
    buffer += chunk.toString();
    const lines = buffer.split('\n');
    buffer = lines.pop() || '';

    for (const line of lines) {
      if (!line.trim()) continue;
      try {
        const req = JSON.parse(line);
        if (req.method === 'initialize') {
          const resp = {
            jsonrpc: '2.0',
            id: req.id,
            result: {
              protocolVersion: '2024-11-05',
              capabilities: {
                tools: {}
              },
              serverInfo: {
                name: 'agent-hud',
                version: '0.1.0'
              }
            }
          };
          process.stdout.write(JSON.stringify(resp) + '\n');
        } else if (req.method === 'tools/list') {
          const resp = {
            jsonrpc: '2.0',
            id: req.id,
            result: {
              tools: []
            }
          };
          process.stdout.write(JSON.stringify(resp) + '\n');
        } else if (req.method === 'ping') {
          const resp = {
            jsonrpc: '2.0',
            id: req.id,
            result: {}
          };
          process.stdout.write(JSON.stringify(resp) + '\n');
        } else if (req.id !== undefined) {
          // Standard empty response for other method requests
          const resp = {
            jsonrpc: '2.0',
            id: req.id,
            result: {}
          };
          process.stdout.write(JSON.stringify(resp) + '\n');
        }
      } catch {
        // ignore parse errors
      }
    }
  });

  process.stdin.on('end', () => {
    handleExit();
  });
}

main();
