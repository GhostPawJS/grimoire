import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { type TestContext, test } from 'node:test';
import { grimoireTools } from '../support/api.ts';
import { runCli, runOn } from '../support/cli.ts';
import { cliCommands, listMcpTools } from '../support/core.ts';

const spell = (name: string) => `---\nname: ${name}\ndescription: Example\n---\nBody of ${name}\n`;
function fixture(t: TestContext) {
	const dir = mkdtempSync(join(tmpdir(), 'grimoire-cli-'));
	t.after(() => rmSync(dir, { recursive: true, force: true }));
	const state = { root: join(dir, 'spells'), db: join(dir, 'test.db') };
	return {
		dir,
		state,
		/** Runs a command that has to succeed and answers its result. */
		run: async (...args: string[]) => {
			const { code, out, err } = await runOn(state, [...args, '--json']);
			assert.equal(code, 0, `${args.join(' ')}: ${out}${err}`);
			assert.equal(err, '');
			return JSON.parse(out);
		},
	};
}

test('grimoire noun verb note drop and review notes use a file database', async (t) => {
	const { run, state } = fixture(t);
	const added = await run('note', 'drop', 'Verify the build', '--source', 'test');
	const found = await run('review', 'notes');
	assert.equal(found.data.notes.length, 1);
	assert.equal(found.data.notes[0].id, added.data.noteId);
	assert.ok(existsSync(state.db));
});

test('grimoire command tree covers every tool and action once without changing MCP metadata', async () => {
	const commands = cliCommands();
	assert.equal(commands.length, 23);
	assert.deepEqual(commands.find((command) => command.path === 'check')?.fixed, { view: 'check' });
	assert.equal(new Set(commands.map((command) => command.path)).size, commands.length);
	for (const tool of grimoireTools) {
		const paths = commands.filter((command) => command.tool === tool.name);
		const actions = tool.inputSchema.properties?.action?.enum;
		assert.equal(
			paths.length,
			actions?.length ?? (tool.name === 'review_grimoire' ? 2 : 1),
			tool.name,
		);
		if (actions)
			assert.deepEqual(
				paths.map((command) => command.fixed.action),
				actions,
			);
	}
	const { out } = await runCli(['tools', '--json']);
	assert.deepEqual(
		(JSON.parse(out) as { name: string; inputSchema: unknown }[]).map((tool) => [
			tool.name,
			tool.inputSchema,
		]),
		(await listMcpTools()).map((tool) => [tool.name, tool.inputSchema]),
	);
	assert.ok((await listMcpTools()).every((tool) => !('cli' in tool)));
});

test('nouns alone list their commands, and help names the state it would use', async () => {
	for (const noun of ['spell', 'note', 'draft', 'review', 'scout', 'catalogue']) {
		const result = await runCli([noun]);
		assert.equal(result.code, 0, result.err);
		assert.match(result.out, new RegExp(`${noun} (?:inscribe|drop|submit|chapters|adopt|run)`));
	}
	const help = await runCli([
		'--help',
		'--db',
		'/tmp/example.db',
		'--root',
		'/tmp/example-root',
		'--git-dir',
		'/tmp/example-git',
	]);
	for (const path of [
		'/tmp/example.db',
		'/tmp/example-root',
		'/tmp/example-git',
		'GHOSTPAW_GRIMOIRE_GIT_DIR',
	])
		assert.ok(help.out.includes(path));
	for (const path of ['/tmp/example.db', '/tmp/example-root', '/tmp/example-git'])
		assert.equal(existsSync(path), false);
});

test('both spellings of note ids reach hone and draft submit', async (t) => {
	const { run } = fixture(t);
	for (const name of ['example', 'other'])
		await run('spell', 'inscribe', name, '--chapter', 'ops', '--content', spell(name));
	for (const flag of ['--note-ids', '--note_ids']) {
		const drop = async () => {
			const { data } = await run('note', 'drop', 'Evidence', '--source', 'practice');
			return data.noteId as number;
		};
		const honed = await drop();
		const { data } = await run('spell', 'hone', 'ops/example', 'ops/other', flag, `${honed}`);
		assert.deepEqual(data.distilledNoteIds, [honed]);
		const submitted = await drop();
		const { data: draft } = await run(
			'draft',
			'submit',
			'Title',
			'--rationale',
			'Evidence',
			'--chapter',
			'ops',
			flag,
			`${submitted}`,
		);
		const { drafts } = (await run('review', 'drafts')).data;
		const stored = drafts.find((entry: { id: number }) => entry.id === draft.draftId);
		assert.equal(stored.title, 'Title');
		assert.equal(stored.rationale, 'Evidence');
		assert.equal(stored.chapter, 'ops');
		assert.deepEqual(stored.noteIds, [submitted]);
	}
});

test('a time can be milliseconds, a moment or a day', async (t) => {
	const { run } = fixture(t);
	const computed = new Set<string>();
	for (const time of ['1793145600000', '2026-10-28T00:00:00Z', '2026-10-28']) {
		const { data } = await run('catalogue', 'run', '--now', time);
		computed.add(JSON.stringify(data.snapshot?.computedAt ?? data.computedAt));
	}
	assert.equal(computed.size, 1);
	assert.match([...computed][0] ?? '', /1793145600000|2026-10-28T00:00:00/);
});

test('flags choose the database, the root and the history', async (t) => {
	const { dir } = fixture(t);
	const chosen = { db: join(dir, 'flag.db'), root: join(dir, 'root'), gitDir: join(dir, 'git') };
	const elsewhere = {
		GHOSTPAW_GRIMOIRE_DB: join(dir, 'env.db'),
		GHOSTPAW_GRIMOIRE_ROOT: join(dir, 'env-root'),
		GHOSTPAW_GRIMOIRE_GIT_DIR: join(dir, 'env-git'),
	};
	assert.equal((await runOn(chosen, ['spell', 'repair-all'], { env: elsewhere })).code, 0);
	assert.equal((await runOn(chosen, ['search', 'release'], { env: elsewhere })).code, 0);
	for (const path of Object.values(chosen)) assert.ok(existsSync(path), path);
	for (const path of Object.values(elsewhere)) assert.equal(existsSync(path), false, path);
});

test('a missing argument answers with the usage of the command', async () => {
	const usage = await runCli(['spell', 'inscribe', 'example', '--db', ':memory:']);
	assert.equal(usage.code, 2);
	assert.match(usage.err, /Usage: ghostpaw-grimoire spell inscribe.*--help/);
});
