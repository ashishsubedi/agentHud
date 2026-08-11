import { ensureAgySession } from './daemon.ts';
import { getPidFilePath } from './adapter.ts';
import * as fs from 'node:fs';

const args = process.argv.slice(2);
const conversationId = args[0] || 'default-session';
const projectPath = args[1] || process.cwd();
const displayName = args[2] || 'AGY Session';

const pidFile = getPidFilePath(conversationId);

try {
  const dir = pidFile.substring(0, pidFile.lastIndexOf('/'));
  if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(pidFile, String(process.pid));
} catch {}

function cleanupPid() {
  try { if (fs.existsSync(pidFile)) fs.unlinkSync(pidFile); } catch {}
}

let idleTimer: NodeJS.Timeout | null = null;

function resetIdleTimer(session: any) {
  if (idleTimer) clearTimeout(idleTimer);
  idleTimer = setTimeout(() => {
    cleanupPid();
    session.close();
    process.exit(0);
  }, 15 * 60 * 1000); // 15 minute auto-cleanup
}

async function start() {
  try {
    const session = await ensureAgySession({
      conversationId,
      projectPath,
      displayName
    });

    session.updateStatus('working');
    resetIdleTimer(session);

    process.on('exit', cleanupPid);
    process.on('SIGTERM', () => {
      cleanupPid();
      session.close();
      process.exit(0);
    });

    process.on('SIGINT', () => {
      cleanupPid();
      session.close();
      process.exit(0);
    });
  } catch {
    cleanupPid();
    process.exit(1);
  }
}

start();
