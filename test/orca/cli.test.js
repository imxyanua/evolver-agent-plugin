import assert from 'node:assert/strict';
import { mkdtempSync, rmdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

import { runCli } from '../../orca/src/cli.mjs';
import { listCodexHooks } from '../../orca/src/codex-hooks.mjs';

function scratchHome(t) {
  const dir = mkdtempSync(join(tmpdir(), 'evolver-orca-home-'));
  t.after(() => rmdirSync(dir));
  return dir;
}

test('a missing HOME is distinct from a missing CLI', async (t) => {
  const home = scratchHome(t);
  const options = { env: { ...process.env, HOME: home }, timeoutMs: 5_000 };
  assert.equal((await runCli(process.execPath, ['--version'], options)).ok, true);
  assert.deepEqual(await runCli(join(home, 'missing-cli'), [], options), { ok: false, state: 'absent' });

  const invalid = await runCli(process.execPath, ['--version'], {
    ...options, env: { ...options.env, HOME: join(home, 'missing') },
  });
  assert.equal(invalid.state, 'unknown');
  assert.match(invalid.reason, /home directory/i);
});

test('the Codex hook probe also reports an unavailable HOME', async (t) => {
  const home = scratchHome(t);
  const result = await listCodexHooks({ env: { HOME: join(home, 'missing'), PATH: home }, timeoutMs: 5_000 });
  assert.equal(result.state, 'unknown');
  assert.match(result.reason, /home directory/i);
});
