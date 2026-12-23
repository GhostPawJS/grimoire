import assert from 'node:assert/strict';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { resolveGrimoireDbPath } from '../support/core.ts';
import { withEnv } from '../support/env.ts';

const from = (path: string | undefined, dbPath?: string) =>
	withEnv({ GHOSTPAW_GRIMOIRE_DB: path }, () =>
		resolveGrimoireDbPath(dbPath === undefined ? {} : { dbPath }),
	);

test('database path precedence is flag, environment, home default', () => {
	assert.equal(from('env', ':memory:'), ':memory:');
	assert.equal(from('env'), 'env');
	assert.equal(from(undefined), join(homedir(), '.ghostpaw', 'grimoire.db'));
});

test('empty environment path uses the default', () => {
	assert.equal(from(''), from(undefined));
});
