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

export function detectActivationContext(): { application: string; pid: number } | undefined {
  try {
    const result = spawnSync('ps', ['-axo', 'pid=,ppid=,comm='], { stdio: ['ignore', 'pipe', 'ignore'], timeout: 2000 });
    if (!result || result.status !== 0 || !result.stdout) return undefined;
    const stdoutStr = typeof result.stdout === 'string' ? result.stdout : result.stdout.toString('utf8');
    return findTerminalAncestor(stdoutStr, process.pid);
  } catch {
    return undefined;
  }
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
