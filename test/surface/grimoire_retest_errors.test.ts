import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { runOn } from '../support/cli.ts';
import { createTestGitRoot } from '../support/test-git.ts';
import { createTestRoot } from '../support/test-root.ts';

for (const command of [
	['spell', 'delete', '../outside'],
	['inspect', '/etc/passwd'],
	['spell', 'hone', '../outside'],
	['spell', 'move', '../outside', 'general/target'],
])
	test(`${command.join(' ')} returns validation exit 2`, async () => {
		const { root, cleanup } = createTestRoot();
		try {
			const { code, out } = await runOn({ root }, [...command, '--json']);
			assert.equal(code, 2);
			assert.equal(JSON.parse(out).error.code, 'validation_failed');
		} finally {
			cleanup();
		}
	});

test('move --target conflicts once on stderr and --force replaces the target', async () => {
	const { root, gitDir, seal, cleanup } = createTestGitRoot({
		chapters: [{ name: 'general', spells: [{ name: 'source' }, { name: 'target' }] }],
	});
	try {
		seal();
		const original = readFileSync(join(root, 'general/source/SKILL.md'), 'utf8');
		for (const force of [false, true]) {
			const { code, out, err } = await runOn({ root, gitDir }, [
				'spell',
				'move',
				'general/source',
				'--target',
				'general/target',
				...(force ? ['--force'] : []),
				'--json',
			]);
			assert.equal(code, force ? 0 : 4);
			if (!force) {
				const result = JSON.parse(out);
				assert.equal(result.error.code, 'conflict');
				assert.equal(err.split(result.error.message).length - 1, 1);
				assert.equal(err.split('force: true').length - 1, 1);
				assert.match(err, /Inspect the existing spell/);
			} else {
				assert.equal(existsSync(join(root, 'general/source')), false);
				assert.equal(
					readFileSync(join(root, 'general/target/SKILL.md'), 'utf8'),
					original.replace('name: source', 'name: target'),
				);
			}
		}
	} finally {
		cleanup();
	}
});
