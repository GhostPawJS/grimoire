import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { runCli } from '../support/cli.ts';
import { cliCommands } from '../support/core.ts';
import { createTestRoot } from '../support/test-root.ts';

test('every command and review view accepts short and long help without opening state', async () => {
	const { root, cleanup } = createTestRoot();
	try {
		const commands = cliCommands().map((command) => command.path);
		commands.push('review index');
		for (const command of commands)
			for (const flag of ['-h', '--help']) {
				const result = await runCli([...command.split(' '), flag, '--db', join(root, 'state.db')]);
				assert.equal(result.code, 0, command);
				assert.match(result.out, /Usage:/, command);
			}
		assert.equal(existsSync(join(root, 'state.db')), false, 'help must not open state');
	} finally {
		cleanup();
	}
});
