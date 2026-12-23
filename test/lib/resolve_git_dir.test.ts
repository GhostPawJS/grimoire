import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, realpathSync, renameSync, rmSync, symlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';
import { resolveGitDir } from '../support/core.ts';

test('default history is inside the root and explicit directories win; legacy symlinks are not migrated', () => {
	const dir = mkdtempSync(join(tmpdir(), 'grimoire-resolve-'));
	try {
		const root = join(dir, 'root');
		assert.equal(resolveGitDir(root), join(root, '.grimoire-git'));
		assert.equal(resolveGitDir(root, 'custom-history'), resolve('custom-history'));
		symlinkSync(root, join(dir, '.grimoire-git'), 'dir');
		assert.equal(resolveGitDir(root), join(root, '.grimoire-git'));
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test('a migrated history still finds what its relative links lead to', () => {
	const dir = realpathSync(mkdtempSync(join(tmpdir(), 'grimoire-resolve-')));
	try {
		const root = join(dir, 'spells');
		const legacy = join(dir, '.grimoire-git');
		mkdirSync(root);
		execFileSync('git', ['init', '--quiet', '--bare', legacy]);
		execFileSync('git', ['--git-dir', legacy, 'config', 'core.worktree', root]);
		renameSync(join(legacy, 'objects'), join(dir, 'store'));
		symlinkSync('../store', join(legacy, 'objects'));
		symlinkSync('config', join(legacy, 'same'));
		const migrated = resolveGitDir(root);
		assert.equal(migrated, join(root, '.grimoire-git'));
		assert.equal(realpathSync(join(migrated, 'objects')), join(dir, 'store'));
		assert.equal(realpathSync(join(migrated, 'same')), join(migrated, 'config'));
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
