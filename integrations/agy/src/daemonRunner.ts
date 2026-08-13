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
const CHECK_INTERVAL_MS = Number(process.env.AGY_DAEMON_CHECK_MS || 30_000);
let checkInterval: NodeJS.Timeout | null = null;

/// This daemon lost the pid file to another daemon (duplicate spawn race)
/// or a takeover in progress. Drop the socket WITHOUT session.ended — the
/// winner owns the session; an ended here would delete it from the HUD.
function loseOwnership(session: any) {
  cleanupPid();
  try { session.client.destroy(); } catch {}
  process.exit(0);
}

function startInactivityCheck(session: any) {
  if (checkInterval) clearInterval(checkInterval);
  checkInterval = setInterval(() => {
    const myPid = String(process.pid);
    try {
      if (!fs.existsSync(pidFile)) {
        loseOwnership(session);
        return;
      }
      const content = fs.readFileSync(pidFile, 'utf8').trim();
      if (content !== myPid) {
        loseOwnership(session);
        return;
      }
      const stat = fs.statSync(pidFile);
      const idleTime = Date.now() - stat.mtimeMs;
      if (idleTime >= INACTIVITY_TIMEOUT_MS) {
        cleanupPid();
        session.close();
        process.exit(0);
      }
    } catch {
      loseOwnership(session);
    }
  }, CHECK_INTERVAL_MS);
}

async function start() {
  try {
    const session = await ensureAgySession({
      conversationId,
      projectPath,
      displayName
    });

    session.updateStatus('working');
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
