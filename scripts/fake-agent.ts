import * as net from 'node:net';
import * as path from 'node:path';
import * as os from 'node:os';
import * as crypto from 'node:crypto';
import { detectActivationContext } from '../integrations/opencode/src/activation.js';

const defaultSocketPath = path.join(
  os.homedir(),
  'Library',
  'Application Support',
  'AgentHUD',
  'agent-hud.sock'
);

function flagValue(name: string): string | undefined {
  const idx = process.argv.indexOf(name);
  return idx !== -1 && process.argv[idx + 1] ? process.argv[idx + 1] : undefined;
}

const socketPath = flagValue('--socket') || defaultSocketPath;
const sessionId = flagValue('--session') || `ses_${crypto.randomUUID().slice(0, 8)}`;
const permissionId = `per_${crypto.randomUUID().slice(0, 8)}`;
const questionId = `que_${crypto.randomUUID().slice(0, 8)}`;
const questionOptions = [
  { label: 'SwiftUI', description: 'Native declarative macOS UI' },
  { label: 'AppKit', description: 'Legacy imperative macOS API' }
];

const askPermission = process.argv.includes('--permission');
const askQuestion = process.argv.includes('--question');
const sendEnded = process.argv.includes('--end');

console.log(`Connecting to Agent HUD socket at: ${socketPath}`);
console.log(`session=${sessionId} flags=[${[askPermission && 'permission', askQuestion && 'question', sendEnded && 'end'].filter(Boolean).join(', ') || 'keep-alive'}]`);

const client = net.createConnection(socketPath, () => {
  console.log('Connected to Agent HUD socket');
  sendHello();
});

let buffer = '';

client.on('data', (data) => {
  buffer += data.toString('utf8');
  const lines = buffer.split('\n');
  buffer = lines.pop() ?? '';

  for (const line of lines) {
    if (!line.trim()) continue;
    handleMessage(line);
  }
});

client.on('end', () => {
  console.log('Server disconnected');
  process.exit(0);
});

client.on('error', (err) => {
  console.error('Socket error:', err.message);
  process.exit(1);
});

// Ctrl+C: drop the socket. The HUD removes only this session's row
// (per-connection disconnect), never a sibling instance's row.
process.on('SIGINT', () => {
  console.log('\nClosing session connection (Ctrl+C)');
  client.destroy();
});

function sendMessage(msg: Record<string, unknown>): void {
  const json = JSON.stringify(msg) + '\n';
  client.write(json);
}

function sendHello(): void {
  const msg = {
    version: 1,
    id: crypto.randomUUID(),
    type: 'hello',
    timestamp: new Date().toISOString(),
    agent: 'opencode',
    payload: {
      clientId: crypto.randomUUID(),
      pid: process.pid,
      agentVersion: '1.0.0'
    }
  };
  console.log('-> Sending hello');
  sendMessage(msg);
}

function sendSessionStarted(): void {
  const activationContext = detectActivationContext();
  console.log(`-> Detected activation context:`, JSON.stringify(activationContext, null, 2));
  const msg = {
    version: 1,
    id: crypto.randomUUID(),
    type: 'session.started',
    timestamp: new Date().toISOString(),
    agent: 'opencode',
    sessionId,
    payload: {
      projectPath: process.cwd(),
      displayName: path.basename(process.cwd()),
      branch: 'main',
      activationContext
    }
  };
  console.log(`-> Sending session.started (${sessionId})`);
  sendMessage(msg);
}

function sendSessionUpdated(): void {
  const msg = {
    version: 1,
    id: crypto.randomUUID(),
    type: 'session.updated',
    timestamp: new Date().toISOString(),
    agent: 'opencode',
    sessionId,
    payload: {
      status: 'working',
      currentTool: 'bash'
    }
  };
  console.log('-> Sending session.updated (working, bash)');
  sendMessage(msg);
}

function sendPermissionRequested(): void {
  const msg = {
    version: 1,
    id: crypto.randomUUID(),
    type: 'permission.requested',
    timestamp: new Date().toISOString(),
    agent: 'opencode',
    sessionId,
    payload: {
      permissionId,
      tool: 'bash',
      description: 'Fake Agent permission test',
      command: 'echo "Hello from fake-agent"',
      workingDirectory: process.cwd()
    }
  };
  console.log(`-> Sending permission.requested (${permissionId})`);
  sendMessage(msg);
}

function sendSessionEnded(): void {
  const msg = {
    version: 1,
    id: crypto.randomUUID(),
    type: 'session.ended',
    timestamp: new Date().toISOString(),
    agent: 'opencode',
    sessionId,
    payload: {}
  };
  console.log(`-> Sending session.ended (${sessionId})`);
  sendMessage(msg);
}

function sendQuestionRequested(): void {
  const msg = {
    version: 1,
    id: crypto.randomUUID(),
    type: 'question.requested',
    timestamp: new Date().toISOString(),
    agent: 'opencode',
    sessionId,
    payload: {
      questionId,
      tool: 'question',
      questions: [
        {
          question: 'Which framework should I use?',
          header: 'Framework',
          options: questionOptions,
          multiple: false,
          custom: false
        }
      ]
    }
  };
  console.log(`-> Sending question.requested (${questionId})`);
  sendMessage(msg);
}

function hold(): void {
  console.log('Holding session open. Press Ctrl+C to close; the HUD removes only this row.');
}

let stage = 'hello';

function handleMessage(rawLine: string): void {
  try {
    const msg = JSON.parse(rawLine);
    console.log(`<- Received ${msg.type}`, msg);

    if (stage === 'hello' && msg.type === 'hello.ack') {
      stage = 'session';
      sendSessionStarted();
    } else if (stage === 'session' && msg.type === 'ack') {
      if (askPermission) {
        stage = 'permission';
        sendSessionUpdated();
        sendPermissionRequested();
      } else if (askQuestion) {
        stage = 'question';
        sendSessionUpdated();
        sendQuestionRequested();
      } else if (sendEnded) {
        stage = 'ended';
        sendSessionEnded();
      } else {
        stage = 'hold';
        hold();
      }
    } else if (stage === 'permission' && msg.type === 'permission.resolve') {
      console.log(`Permission decision received: ${msg.payload?.decision}`);
      if (sendEnded) {
        stage = 'ended';
        sendSessionEnded();
      } else {
        stage = 'hold';
        hold();
      }
    } else if (stage === 'question' && msg.type === 'question.resolve') {
      console.log(`Question decision received: ${msg.payload?.decision} answers=${JSON.stringify(msg.payload?.answers)}`);
      if (sendEnded) {
        stage = 'ended';
        sendSessionEnded();
      } else {
        stage = 'hold';
        hold();
      }
    } else if (stage === 'ended' && msg.type === 'ack') {
      console.log('Session lifecycle complete. Disconnecting.');
      client.end();
    }
  } catch (err) {
    console.error('Failed to parse line:', rawLine, err);
  }
}