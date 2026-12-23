import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { it } from 'node:test';
import { type CliResult, clockIsFixed } from '../support/cli.ts';
import { play, session } from './recorded_sessions.ts';

const recorded: CliResult[] = JSON.parse(
	readFileSync(new URL('./recorded_cli.json', import.meta.url), 'utf8'),
);

it('command lines answer as recorded from 0.7.4', { skip: clockIsFixed }, async () => {
	const results = await play();
	assert.equal(results.length, recorded.length);
	for (const [index, [args]] of session.entries())
		assert.deepEqual(results[index], recorded[index], args.join(' '));
});
