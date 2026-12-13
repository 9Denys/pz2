import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { cpSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const project = fileURLToPath(new URL('../../', import.meta.url));
const temporary = mkdtempSync(join(tmpdir(), 'pz2-abi-'));
const digest = (path) => createHash('sha256').update(readFileSync(path)).digest('hex');
try {
  if (/[^\x00-\x7f]/.test(temporary)) throw new Error('Set TEMP to a writable ASCII path for Foundry.');
  for (const entry of ['src', 'lib', 'foundry.toml']) {
    cpSync(join(project, entry), join(temporary, entry), { recursive: true });
  }
  const sources = ['foundry.toml', ...['src', 'lib'].flatMap((folder) =>
    readdirSync(join(project, folder), { recursive: true })
      .filter((name) => name.endsWith('.sol')).map((name) => join(folder, name)))];
  for (const source of sources) {
    if (digest(join(project, source)) !== digest(join(temporary, source))) throw new Error('Source copy differs.');
  }
  const env = {
    ...process.env,
    FOUNDRY_SOLC: join(project, '.tools', 'solc', 'solc.exe'),
    FOUNDRY_OFFLINE: 'true',
  };
  const abi = {};
  for (const name of ['CreatorRegistry', 'RewardToken', 'CampaignManager']) {
    const raw = execFileSync(join(project, '.tools', 'foundry', 'forge.exe'),
      ['inspect', name, 'abi', '--json'], { cwd: temporary, env, encoding: 'utf8' });
    abi[name] = JSON.parse(raw);
  }
  const output = join(project, 'frontend', 'src', 'abi.json');
  mkdirSync(dirname(output), { recursive: true });
  writeFileSync(output, JSON.stringify(abi, null, 2) + '\n');
  console.log('Exported three contract ABIs.');
} finally {
  rmSync(temporary, { recursive: true, force: true });
}
