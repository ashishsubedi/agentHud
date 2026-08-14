import { execFileSync } from 'node:child_process';
import * as fs from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import { detectActivationContext } from '../integrations/opencode/src/activation.js';

console.log('====================================================');
console.log('       Agent HUD Terminal & Multiplexer Probe');
console.log('====================================================\n');

// 1. Process Info
console.log('--- 1. Process Info ---');
console.log('PID:', process.pid);
console.log('CWD:', process.cwd());

// 2. Detected Activation Context
console.log('\n--- 2. Detected Activation Context (Agent HUD) ---');
const ctx = detectActivationContext();
console.log(JSON.stringify(ctx, null, 2));

// 3. Herdr Environment Variables
console.log('\n--- 3. Herdr Environment Variables ---');
const herdrKeys = Object.keys(process.env).filter((k) => k.startsWith('HERDR') || k.includes('HERDR'));
if (herdrKeys.length === 0) {
  console.log('No HERDR_* environment variables found in this shell.');
} else {
  for (const k of herdrKeys) {
    console.log(`  ${k}=${process.env[k]}`);
  }
}

// Check Herdr Socket
const defaultHerdrSocket = path.join(os.homedir(), '.local', 'share', 'herdr', 'herdr.sock');
const customHerdrSocket = process.env.HERDR_SOCKET_PATH;
console.log(`  Default Herdr socket (${defaultHerdrSocket}): ${fs.existsSync(defaultHerdrSocket) ? 'EXISTS' : 'NOT FOUND'}`);
if (customHerdrSocket) {
  console.log(`  Custom Herdr socket (${customHerdrSocket}): ${fs.existsSync(customHerdrSocket) ? 'EXISTS' : 'NOT FOUND'}`);
}

// 4. Other Multiplexer & Terminal Variables
console.log('\n--- 4. Multiplexer & Terminal Variables ---');
const termKeys = Object.keys(process.env).filter((k) => 
  k.startsWith('TERM') || k.startsWith('TMUX') || k.startsWith('GHOSTTY') || k.startsWith('ITERM') || k.startsWith('KITTY') || k.startsWith('ALACRITTY')
);
for (const k of termKeys) {
  console.log(`  ${k}=${process.env[k]}`);
}

// 5. Agent HUD Socket
const defaultHudSocket = path.join(os.homedir(), 'Library', 'Application Support', 'AgentHUD', 'agent-hud.sock');
console.log('\n--- 5. Agent HUD Daemon Socket ---');
console.log(`  HUD socket (${defaultHudSocket}): ${fs.existsSync(defaultHudSocket) ? 'EXISTS (Running)' : 'NOT FOUND (Agent HUD not running)'}`);

// 6. Process Ancestry
console.log('\n--- 6. Process Ancestry ---');
const ps = execFileSync('ps', ['-axo', 'pid=,ppid=,comm='], { encoding: 'utf8' });
const proc = new Map<number, { ppid: number; name: string }>();
for (const line of ps.split('\n')) {
  const m = line.trim().match(/^(\d+)\s+(\d+)\s+(.+)$/);
  if (m) proc.set(Number(m[1]), { ppid: Number(m[2]), name: m[3].trim() });
}
let pid: number | null = process.pid;
const seen = new Set<number>();
while (pid !== null && pid > 0 && !seen.has(pid)) {
  seen.add(pid);
  const p = proc.get(pid);
  const name = p?.name ?? '(unknown)';
  console.log(`  pid=${pid} ppid=${p?.ppid ?? '?'} name=${name}`);
  pid = p?.ppid ?? null;
}
console.log('\n====================================================\n');
