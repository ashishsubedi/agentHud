import * as fs from 'node:fs';
import { spawnSync } from 'node:child_process';

const BUNDLE_DISPLAY_ALIASES: Record<string, string> = {
  iTerm: 'iTerm2'
};

export function appNameFromComm(comm: string): string | undefined {
  if (typeof comm !== 'string') return undefined;
  const m = comm.match(/\/([^/]+)\.app\//);
  return m ? m[1] : undefined;
}

export function findTerminalAncestor(
  psLines: string,
  startPid: number
): { application: string; pid: number } | undefined {
  if (typeof psLines !== 'string') return undefined;
  const procs = new Map<number, { ppid: number; comm: string }>();
  for (const line of psLines.split('\n')) {
    const m = line.trim().match(/^(\d+)\s+(\d+)\s+(.+)$/);
    if (m) procs.set(Number(m[1]), { ppid: Number(m[2]), comm: m[3] });
  }
  let pid = startPid;
  for (let depth = 0; depth < 64; depth++) {
    const proc = procs.get(pid);
    if (!proc) break;
    const bundleName = appNameFromComm(proc.comm);
    if (bundleName) {
      return { application: BUNDLE_DISPLAY_ALIASES[bundleName] ?? bundleName, pid };
    }
    if (proc.ppid <= 1) break;
    pid = proc.ppid;
  }
  return undefined;
}

export type TerminalTarget =
  | {
      kind: 'herdr';
      paneId: string;
      tabId?: string;
      workspaceId?: string;
      socketPath?: string;
      tty?: string;
      processPid?: number;
    }
  | {
      kind: 'tmux';
      paneId: string;
      socketPath?: string;
      tty?: string;
      processPid?: number;
    }
  | {
      kind: 'ghostty';
      tty?: string;
      processPid?: number;
    }
  | {
      kind: 'iterm2';
      sessionGuid?: string;
      tty?: string;
      processPid?: number;
    };

export interface SessionActivationContext {
  application?: string;
  pid?: number;
  terminalTarget?: TerminalTarget;
}

export function detectTerminalFromEnv(env: Record<string, string | undefined> = process.env): string | undefined {
  if (env.TERM_PROGRAM) {
    const tp = env.TERM_PROGRAM.toLowerCase();
    if (tp.includes('ghostty')) return 'Ghostty';
    if (tp.includes('apple_terminal') || tp === 'terminal') return 'Terminal';
    if (tp.includes('iterm')) return 'iTerm2';
    if (tp.includes('vscode')) return 'Code';
    if (tp.includes('wezterm')) return 'WezTerm';
    if (tp.includes('warp')) return 'Warp';
    if (tp.includes('alacritty')) return 'Alacritty';
    if (tp.includes('kitty')) return 'kitty';
    return env.TERM_PROGRAM;
  }
  if (env.GHOSTTY_RESOURCES_DIR) return 'Ghostty';
  if (env.VSCODE_INJECTION || env.VSCODE_PID) return 'Code';
  if (env.KITTY_WINDOW_ID) return 'kitty';
  if (env.ALACRITTY_SOCKET) return 'Alacritty';
  return undefined;
}

export function getProcessTTY(pid: number): string | undefined {
  try {
    const res = spawnSync('ps', ['-o', 'tty=', '-p', String(pid)], {
      stdio: ['ignore', 'pipe', 'ignore'],
      timeout: 2000
    });
    if (res && res.status === 0 && res.stdout) {
      const out = (typeof res.stdout === 'string' ? res.stdout : res.stdout.toString('utf8')).trim();
      if (out && out !== '?' && out !== '??') {
        return out.startsWith('/dev/') ? out : `/dev/${out}`;
      }
    }
  } catch {}
  return undefined;
}

export function detectTerminalTarget(
  env: Record<string, string | undefined> = process.env,
  startPid: number = process.pid
): TerminalTarget | undefined {
  // 1. Herdr (Priority 1)
  if (env.HERDR_PANE_ID) {
    return {
      kind: 'herdr',
      paneId: env.HERDR_PANE_ID,
      tabId: env.HERDR_TAB_ID || undefined,
      workspaceId: env.HERDR_WORKSPACE_ID || undefined,
      socketPath: env.HERDR_SOCKET_PATH || undefined
    };
  }

  // 2. tmux (Priority 2)
  if (env.TMUX_PANE) {
    const socketPath = env.TMUX ? env.TMUX.split(',')[0] : undefined;
    return {
      kind: 'tmux',
      paneId: env.TMUX_PANE,
      socketPath: socketPath || undefined
    };
  }

  // 3. Ghostty (Priority 3)
  const isGhostty = (env.TERM_PROGRAM && env.TERM_PROGRAM.toLowerCase().includes('ghostty')) || !!env.GHOSTTY_RESOURCES_DIR;
  if (isGhostty) {
    const tty = getProcessTTY(startPid);
    return {
      kind: 'ghostty',
      tty,
      processPid: startPid
    };
  }

  // 4. iTerm2
  if (env.ITERM_SESSION_ID) {
    const tty = getProcessTTY(startPid);
    return {
      kind: 'iterm2',
      sessionGuid: env.ITERM_SESSION_ID,
      tty
    };
  }

  return undefined;
}

export function detectActivationContext(
  startPid: number = process.pid,
  env: Record<string, string | undefined> = process.env
): SessionActivationContext | undefined {
  let application: string | undefined;
  let pid: number | undefined;

  try {
    const result = spawnSync('ps', ['-axo', 'pid=,ppid=,comm='], { stdio: ['ignore', 'pipe', 'ignore'], timeout: 2000 });
    if (result && result.status === 0 && result.stdout) {
      const stdoutStr = typeof result.stdout === 'string' ? result.stdout : result.stdout.toString('utf8');
      const ancestor = findTerminalAncestor(stdoutStr, startPid);
      if (ancestor) {
        application = ancestor.application;
        pid = ancestor.pid;
      }
    }
  } catch {}

  if (!application) {
    const envApp = detectTerminalFromEnv(env);
    if (envApp) {
      application = envApp;
      pid = startPid;
    }
  }

  const terminalTarget = detectTerminalTarget(env, startPid);

  if (application || pid || terminalTarget) {
    return {
      application,
      pid,
      terminalTarget
    };
  }

  return undefined;
}


export function getGitBranch(projectPath: string): string | undefined {
  try {
    const result = spawnSync('git', ['-C', projectPath, 'branch', '--show-current'], {
      stdio: ['ignore', 'pipe', 'ignore'],
      timeout: 2000
    });
    if (!result || result.status !== 0 || !result.stdout) return undefined;
    const stdoutStr = typeof result.stdout === 'string' ? result.stdout : result.stdout.toString('utf8');
    const branch = stdoutStr.trim();
    return branch || undefined;
  } catch {
    return undefined;
  }
}

export interface SetTerminalTitleOptions {
  ttyPath?: string;
  stream?: { write: (s: string) => boolean | void };
  openSync?: (path: string, flags: string) => number;
  writeSync?: (fd: number, data: string) => number;
  closeSync?: (fd: number) => void;
}

export function setTerminalTitle(agent: string, sessionId: string, optionsOrStream?: SetTerminalTitleOptions | { write: (s: string) => boolean | void }) {
  try {
    const shortId = sessionId.length > 6 ? sessionId.slice(-6) : sessionId;
    const title = `${agent} [${shortId}]`;
    const seq = `\x1b]0;${title}\x07`;

    // 1. If explicit stream passed
    if (optionsOrStream && 'write' in optionsOrStream && typeof optionsOrStream.write === 'function') {
      optionsOrStream.write(seq);
      return;
    }

    const options = (optionsOrStream as SetTerminalTitleOptions) || {};
    if (options.stream && typeof options.stream.write === 'function') {
      options.stream.write(seq);
      return;
    }

    // 2. Direct TTY write
    const openFn = options.openSync || fs.openSync;
    const writeFn = options.writeSync || fs.writeSync;
    const closeFn = options.closeSync || fs.closeSync;

    const ttyCandidates = [options.ttyPath, '/dev/tty'].filter(Boolean) as string[];
    for (const ttyPath of ttyCandidates) {
      try {
        const fd = openFn(ttyPath, 'w');
        writeFn(fd, seq);
        closeFn(fd);
        return;
      } catch {}
    }

    // 3. Fallback to process.stdout
    if (typeof process !== 'undefined' && process.stdout && typeof process.stdout.write === 'function') {
      process.stdout.write(seq);
    }
  } catch {}
}
