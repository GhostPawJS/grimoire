import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { runOn } from '../support/cli.ts';

test('text stdin works for noun and legacy flags, while a final dash reads JSON after a positional name', async () => {
	const directory = mkdtempSync(join(tmpdir(), 'grimoire-stdin-'));
	const state = { root: join(directory, 'root'), db: join(directory, 'state.db') };
	const content = (name: string) =>
		`---\nname: ${name}\ndescription: Stdin procedure\n---\nBody from stdin\n`;
	try {
		for (const [args, input] of [
			[['spell', 'inscribe', 'first', '--content', '@-'], content('first')],
			[['inscribe_spell', '--name', 'second', '--content', '@-'], content('second')],
			[['spell', 'inscribe', 'third', '-'], JSON.stringify({ content: content('third') })],
		] as [string[], string][]) {
			const result = await runOn(state, [...args, '--json'], { input });
			assert.equal(result.code, 0, `${result.out}\n${result.err}`);
			assert.equal(JSON.parse(result.out).ok, true);
		}
	} finally {
		rmSync(directory, { recursive: true, force: true });
	}
});
