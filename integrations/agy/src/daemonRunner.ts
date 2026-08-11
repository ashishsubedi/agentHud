import { ensureAgySession } from './daemon.ts';

const args = process.argv.slice(2);
const conversationId = args[0] || 'default-session';
const projectPath = args[1] || process.cwd();
const displayName = args[2] || 'AGY Session';

let idleTimer: NodeJS.Timeout | null = null;

function resetIdleTimer(session: any) {
  if (idleTimer) clearTimeout(idleTimer);
  idleTimer = setTimeout(() => {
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

    process.on('SIGTERM', () => {
      session.close();
      process.exit(0);
    });

    process.on('SIGINT', () => {
      session.close();
      process.exit(0);
    });
  } catch {
    process.exit(1);
  }
}

start();
