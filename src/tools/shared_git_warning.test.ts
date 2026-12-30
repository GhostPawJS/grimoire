import assert from 'node:assert/strict';
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { init } from '../init.ts';
import { createTestDb } from '../lib/test-db.ts';
import { createTestRoot } from '../lib/test-root.ts';
import { inscribe } from '../spells/inscribe.ts';
import { inspectGrimoireItemTool } from './inspect_grimoire_item_tool.ts';
import { sharedGitWarning } from './shared_git_warning.ts';

test('ignored parent history yields one warning, including resolved root-local contexts', () => {
	const fixture = createTestRoot();
	const root = join(fixture.root, 'nested');
	const gitDir = join(root, '.grimoire-git');
	const legacy = join(fixture.root, '.grimoire-git');
	try {
		mkdirSync(gitDir, { recursive: true });
		assert.deepEqual(sharedGitWarning({ root }), []);
		mkdirSync(legacy);
		assert.equal(sharedGitWarning({ root }).length, 1);
		assert.equal(sharedGitWarning({ root, gitDir }).length, 1);
		assert.deepEqual(sharedGitWarning({ root, gitDir: join(root, 'custom') }), []);
		writeFileSync(join(legacy, 'MIGRATED_TO'), `${gitDir}\n`);
		assert.deepEqual(sharedGitWarning({ root, gitDir }), []);
	} finally {
		fixture.cleanup();
	}
});

test('read-only warning does not lock, copy or migrate legacy parent Git history', async () => {
	const fixture = createTestRoot();
	const db = createTestDb();
	const root = fixture.root;
	const base = dirname(root);
	const legacy = join(base, '.grimoire-git');
	const destination = join(root, '.grimoire-git');
	const snapshot = (dir: string): Record<string, unknown> => {
		const result: Record<string, unknown> = {};
		for (const name of readdirSync(dir).sort()) {
			const path = join(dir, name);
			const stat = statSync(path, { bigint: true });
			result[path] = {
				ctime: stat.ctimeNs,
				mtime: stat.mtimeNs,
				content: stat.isDirectory() ? snapshot(path) : readFileSync(path).toString('base64'),
			};
		}
		return result;
	};
	try {
		init(root, undefined, { gitDir: legacy });
		inscribe(root, undefined, {
			name: 'alpha',
			content: '---\nname: alpha\ndescription: Verify release\n---\nCheck SHA256SUMS.\n',
			gitDir: legacy,
		});
		assert.equal(existsSync(destination), false);
		db.exec('PRAGMA query_only=ON');
		const before = snapshot(base);
		assert.deepEqual(sharedGitWarning({ root, db }), []);
		const inspected = await inspectGrimoireItemTool.handler(
			{ root, db },
			{ path: 'general/alpha' },
		);
		assert.equal(inspected.ok, true);
		assert.deepEqual(snapshot(base), before);
		assert.equal(existsSync(destination), false);
		assert.equal(existsSync(join(legacy, 'MIGRATED_TO')), false);

		// Existing root-local history still reports ignored parent history without writes.
		mkdirSync(destination);
		assert.equal(sharedGitWarning({ root, db }).length, 1);
	} finally {
		db.close();
		fixture.cleanup();
	}
});

test('writable warning retains legacy parent Git migration', () => {
	const fixture = createTestRoot();
	const db = createTestDb();
	const root = fixture.root;
	const legacy = join(dirname(root), '.grimoire-git');
	try {
		init(root, undefined, { gitDir: legacy });
		assert.deepEqual(sharedGitWarning({ root, db }), []);
		assert.equal(existsSync(join(root, '.grimoire-git')), true);
		assert.equal(
			readFileSync(join(legacy, 'MIGRATED_TO'), 'utf8').trim(),
			join(root, '.grimoire-git'),
		);
	} finally {
		db.close();
		fixture.cleanup();
	}
});
