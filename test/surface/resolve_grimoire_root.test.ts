import assert from 'node:assert/strict';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';
import { runCli } from '../support/cli.ts';
import { describeState, resolveGrimoireRoot } from '../support/core.ts';
import { withEnv } from '../support/env.ts';

const unset = {
	GHOSTPAW_GRIMOIRE_DB: undefined,
	GHOSTPAW_GRIMOIRE_ROOT: undefined,
	GHOSTPAW_GRIMOIRE_GIT_DIR: undefined,
};
const from = (env: Record<string, string>, root?: string) =>
	withEnv({ ...unset, ...env }, () => resolveGrimoireRoot(root === undefined ? {} : { root }));

test('DB environment isolates the root with explicit root precedence', () => {
	const env = { GHOSTPAW_GRIMOIRE_DB: '/tmp/isolated/state.db' };
	assert.equal(from(env), '/tmp/isolated/grimoire');
	assert.equal(from({ ...env, GHOSTPAW_GRIMOIRE_ROOT: '/tmp/env-root' }), '/tmp/env-root');
	assert.equal(
		from({ ...env, GHOSTPAW_GRIMOIRE_ROOT: '/tmp/env-root' }, '/tmp/flag-root'),
		'/tmp/flag-root',
	);
	assert.equal(from({ GHOSTPAW_GRIMOIRE_DB: 'local/state.db' }), resolve('local/grimoire'));
});

test('unset, empty and in-memory DB environment preserve the original default', () => {
	for (const env of [{}, { GHOSTPAW_GRIMOIRE_DB: '' }, { GHOSTPAW_GRIMOIRE_DB: ':memory:' }])
		assert.equal(from(env), join(homedir(), '.ghostpaw', 'grimoire'));
});

test('CLI state help uses the same DB-derived root and explicit Git precedence', async () => {
	const env = { ...unset, GHOSTPAW_GRIMOIRE_DB: '/tmp/isolation/state.db' };
	const derived = /Root \/tmp\/isolation\/grimoire\nGit \/tmp\/isolation\/grimoire\/\.grimoire-git/;
	assert.match(
		withEnv(env, () => describeState()),
		derived,
	);
	assert.match((await runCli(['--help'], { env })).out, derived);
	const explicit = { ...env, GHOSTPAW_GRIMOIRE_GIT_DIR: '/tmp/explicit-history' };
	const given = /Root \/tmp\/isolation\/grimoire\nGit \/tmp\/explicit-history/;
	assert.match(
		withEnv(explicit, () => describeState({ dbPath: '/tmp/flag.db' })),
		given,
	);
	assert.match((await runCli(['--help', '--db', '/tmp/flag.db'], { env: explicit })).out, given);
});
