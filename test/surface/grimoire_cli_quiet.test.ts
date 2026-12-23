import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { runCli } from '../support/cli.ts';
import { createTestRoot } from '../support/test-root.ts';

test('quiet aliases preserve informational stdout and keep stderr empty with the default database path', async () => {
	const { root: home, cleanup } = createTestRoot();
	const env = { HOME: home, USERPROFILE: home, GHOSTPAW_GRIMOIRE_DB: undefined };
	const invoke = (args: string[]) => runCli(args, { env });
	try {
		const normal = await invoke(['--help']);
		assert.equal(normal.code, 0);
		assert.ok(normal.out.includes(`State: DB ${join(home, '.ghostpaw', 'grimoire.db')}`));
		assert.equal(normal.err, '');
		for (const command of ['--help', '--version', 'tools']) {
			const expected = await invoke([command]);
			assert.ok(expected.out.length > 0);
			assert.equal(expected.err, '');
			assert.equal(expected.code, 0);
			for (const flag of ['-q', '--quiet']) {
				assert.deepEqual(await invoke([flag, command]), expected);
				assert.deepEqual(await invoke([command, flag]), expected);
			}
		}
		assert.equal(existsSync(join(home, '.ghostpaw')), false, 'nothing opens the default database');
	} finally {
		cleanup();
	}
});
