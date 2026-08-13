import { ensureAgySession, type AgySessionHandle } from './daemon.js';
import { getPidFilePath, isProcessAlive } from './adapter.js';
import * as fs from 'node:fs';

const args = process.argv.slice(2);
const conversationId = args[0] || 'default-session';
const projectPath = args[1] || process.cwd();
const displayName = args[2] || 'AGY Session';
const parentPid = args[3] ? parseInt(args[3], 10) : undefined;

const instanceKey = parentPid ? `p${parentPid}` : conversationId;
const pidFile = getPidFilePath(instanceKey);

try {
  const dir = pidFile.substring(0, pidFile.lastIndexOf('/'));
  if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(pidFile, `${process.pid}:${conversationId}`);
} catch {}

function cleanupPid() {
  try {
    if (fs.existsSync(pidFile)) {
      const content = fs.readFileSync(pidFile, 'utf8').trim();
      if (content.startsWith(`${process.pid}:`) || content === String(process.pid)) {
        fs.unlinkSync(pidFile);
      }
    }
  } catch {}
}

const INACTIVITY_TIMEOUT_MS = 15 * 60 * 1000; // 15 minutes
const CHECK_INTERVAL_MS = Number(process.env.AGY_DAEMON_CHECK_MS || 1000);
const RECONNECT_BASE_MS = Number(process.env.AGY_RECONNECT_MS || 500);
const MAX_RECONNECT_MS = 15_000;

let currentSession: AgySessionHandle | null = null;
let checkInterval: NodeJS.Timeout | null = null;
let reconnectTimer: NodeJS.Timeout | null = null;
let reconnectDelay = RECONNECT_BASE_MS;
let stopping = false;

/// Stop the daemon. `sendEnded` controls whether the HUD gets a
/// session.ended: ownership loss for same conversation must NOT
/// send it, but conversation change or process exit should.
function stop(sendEnded: boolean) {
  if (stopping) return;
  stopping = true;
  if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = null; }
  if (checkInterval) { clearInterval(checkInterval); checkInterval = null; }
  cleanupPid();
  const session = currentSession;
  currentSession = null;
  if (session) {
    if (sendEnded) {
      session.close();
    } else {
      try { session.client.destroy(); } catch {}
    }
  }
  setTimeout(() => process.exit(0), 100);
}

function scheduleReconnect() {
  if (stopping || reconnectTimer) return;
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    connectAndHold();
  }, reconnectDelay);
  reconnectDelay = Math.min(reconnectDelay * 2, MAX_RECONNECT_MS);
}

/// Connect to the HUD, register the session, and hold the socket.
/// On a socket drop (HUD restart) reconnect with backoff and re-register —
/// a dropped socket is NOT ownership loss, so the pid file stays ours.
async function connectAndHold(): Promise<void> {
  if (stopping) return;
  let session: AgySessionHandle;
  try {
    session = await ensureAgySession({ conversationId, projectPath, displayName, parentPid });
  } catch {
    scheduleReconnect();
    return;
  }
  if (stopping) { session.close(); return; }

  currentSession = session;
  session.updateStatus('working');
  reconnectDelay = RECONNECT_BASE_MS;

  session.client.on('close', () => {
    if (stopping) return;
    currentSession = null;
    scheduleReconnect();
  });
  if (session.client.destroyed) {
    currentSession = null;
    scheduleReconnect();
  }
}

function startInactivityCheck() {
  if (checkInterval) clearInterval(checkInterval);
  checkInterval = setInterval(() => {
    // If parent agy CLI process has terminated, clean up and exit immediately
    if (parentPid && !isProcessAlive(parentPid)) {
      stop(true);
      return;
    }

    const myPid = String(process.pid);
    try {
      if (!fs.existsSync(pidFile)) {
        stop(false);
        return;
      }
      const content = fs.readFileSync(pidFile, 'utf8').trim();
      const [ownerPid, ownerConvId] = content.split(':');
      if (ownerPid !== myPid) {
        const differentConversation = Boolean(ownerConvId && ownerConvId !== conversationId);
        stop(differentConversation);
        return;
      }
      const stat = fs.statSync(pidFile);
      const idleTime = Date.now() - stat.mtimeMs;
      if (idleTime >= INACTIVITY_TIMEOUT_MS) {
        stop(true);
        return;
      }
    } catch {
      stop(false);
    }
  }, CHECK_INTERVAL_MS);
}

async function start() {
  startInactivityCheck();
  await connectAndHold();

  process.on('exit', cleanupPid);
  process.on('SIGTERM', () => stop(true));
  process.on('SIGINT', () => stop(true));
}

start();
