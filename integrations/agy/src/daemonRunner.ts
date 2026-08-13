import { ensureAgySession } from './daemon.js';
import { getPidFilePath } from './adapter.js';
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

const INACTIVITY_TIMEOUT_MS = 15 * 60 * 1000; // 15 minutes
let checkInterval: NodeJS.Timeout | null = null;

function startInactivityCheck(session: any) {
  if (checkInterval) clearInterval(checkInterval);
  checkInterval = setInterval(() => {
    try {
      if (!fs.existsSync(pidFile)) {
        cleanupPid();
        session.close();
        process.exit(0);
      }
      const stat = fs.statSync(pidFile);
      const idleTime = Date.now() - stat.mtimeMs;
      if (idleTime >= INACTIVITY_TIMEOUT_MS) {
        cleanupPid();
        session.close();
        process.exit(0);
      }
    } catch {
      cleanupPid();
      session.close();
      process.exit(0);
    }
  }, 30 * 1000);
}

async function start() {
  try {
    const session = await ensureAgySession({
      conversationId,
      projectPath,
      displayName
    });

    startInactivityCheck(session);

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
