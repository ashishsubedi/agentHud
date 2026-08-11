// Feasibility probe: can the OpenCode adapter identify its terminal app?
// Prints own PID, environment hints, and the parent-process chain up to the
// terminal app. Research artifact for PLAN_session_control_codex.md gate A/B.
import { execFileSync } from 'node:child_process';

const ps = execFileSync('ps', ['-axo', 'pid=,ppid=,comm='], { encoding: 'utf8' });
const proc = new Map<number, { ppid: number; name: string }>();
for (const line of ps.split('\n')) {
  const m = line.trim().match(/^(\d+)\s+(\d+)\s+(.+)$/);
  if (m) proc.set(Number(m[1]), { ppid: Number(m[2]), name: m[3].trim() });
}

console.log('=== gate A: own pid ===');
console.log('process.pid =', process.pid);

console.log('\n=== env hints (TERM_*) ===');
for (const key of Object.keys(process.env).filter((k) => k.startsWith('TERM'))) {
  console.log(`${key}=${process.env[key]}`);
}

console.log('\n=== gate B: parent chain ===');
let pid: number | null = process.pid;
const seen = new Set<number>();
while (pid !== null && pid > 0 && !seen.has(pid)) {
  seen.add(pid);
  const p = proc.get(pid);
  const name = p?.name ?? '(unknown)';
  console.log(`pid=${pid} ppid=${p?.ppid ?? '?'} name=${name} ${/ghostty|Ghostty/i.test(name) ? '<== GHOSTTY' : ''}`);
  pid = p?.ppid ?? null;
}

console.log('\n=== gate B: any Ghostty process alive ===');
const ghostty = [...proc.entries()].filter(([, v]) => /ghostty/i.test(v.name));
console.log(ghostty.length === 0 ? 'none' : ghostty.map(([pid2, v]) => `pid=${pid2} name=${v.name}`).join('\n'));
