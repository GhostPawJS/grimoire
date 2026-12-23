import { equal } from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { it } from 'node:test';

it('the library loads and works where there is no process, as in browsers', () => {
	const script = `
		import { DatabaseSync } from 'node:sqlite';
		const { stdout } = process;
		delete globalThis.process;
		delete globalThis.Buffer;
		const { initGrimoireTables, read, write } = await import('@ghostpaw/grimoire');
		await import('@ghostpaw/grimoire/mcp');
		const db = new DatabaseSync(':memory:');
		initGrimoireTables(db);
		write.dropNote(db, { source: 'practice', content: 'Seen' });
		write.logEvent(db, { spell: 'ops/deploy', event: 'read' });
		const [note] = read.pendingNotes(db);
		stdout.write([note.content, read.eventsSince(db, 0).length, read.isGitAvailable()].join(' '));
	`;
	const { stdout, stderr } = spawnSync(
		process.execPath,
		['--no-warnings', '--input-type=module', '--eval', script],
		{ encoding: 'utf8' },
	);
	equal(stdout, 'Seen 1 false', stderr);
});
