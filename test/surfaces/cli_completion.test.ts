import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { test } from 'node:test';
import { cliCompletion } from '../support/core.ts';

test('bash completion selects nouns, verbs, and flags and registers both names', () => {
	const script = cliCompletion('bash');
	assert.match(script, /complete -F _grimoire_complete ghostpaw-grimoire grimoire/);
	const complete = (words: string[], index: number) => {
		const result = spawnSync(
			'bash',
			[
				'-c',
				`${script}\nCOMP_WORDS=(${words.map((word) => `'${word}'`).join(' ')}); COMP_CWORD=${index}; _grimoire_complete; printf '%s\\n' "\${COMPREPLY[@]}"`,
			],
			{ encoding: 'utf8' },
		);
		assert.equal(result.status, 0, result.stderr);
		return result.stdout.trim().split('\n');
	};
	assert.ok(complete(['grimoire', ''], 1).includes('spell'));
	assert.ok(complete(['grimoire', 'spell', ''], 2).includes('hone'));
	assert.ok(!complete(['grimoire', 'spell', ''], 2).includes('drop'));
	assert.ok(complete(['grimoire', 'spell', 'hone', '--'], 3).includes('--message'));
	assert.ok(!complete(['grimoire', 'spell', 'hone', '--'], 3).includes('--target'));
	assert.ok(complete(['grimoire', 'note', 'drop', '--s'], 3).includes('--source'));
});
test('zsh and fish completion register the alias and zsh includes command flags', () => {
	assert.match(cliCompletion('zsh'), /spell hone.*--message/);
	assert.match(cliCompletion('zsh'), /compdef _grimoire_complete ghostpaw-grimoire grimoire/);
	assert.match(cliCompletion('fish'), /complete -c grimoire/);
});
