import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { type TestContext, test } from 'node:test';
import { command, on, runCli, runOn } from '../support/cli.ts';

const content = '---\nname: sample\ndescription: Example\n---\nBody\n';
function fixture(t: TestContext) {
	const dir = mkdtempSync(join(tmpdir(), 'grimoire-command-'));
	t.after(() => rmSync(dir, { recursive: true, force: true }));
	const state = { root: join(dir, 'root'), db: join(dir, 'test.db') };
	return { dir, state, invoke: (args: string[], input = '') => runOn(state, args, { input }) };
}
const note = { content: 'Verify the build', source: 'practice' };

test('check never waits for implicit stdin and still accepts explicit stdin JSON', async (t) => {
	const { invoke, state } = fixture(t);
	assert.equal((await invoke(['note', 'drop', note.content, '--source', note.source])).code, 0);
	// Standard input stays open, so a program that reads it would never end.
	const child = spawn(command.program, [...command.prefix, ...on(state, ['check'])], {
		stdio: ['pipe', 'pipe', 'inherit'],
		timeout: 20_000,
	});
	let out = '';
	child.stdout.on('data', (chunk) => {
		out += String(chunk);
	});
	const code = await new Promise((resolve) => child.on('close', resolve));
	child.stdin.destroy();
	assert.equal(code, 0);
	assert.equal(JSON.parse(out).data.snapshot, null);
	const explicit = await invoke(['check', '-'], '{"days":7}');
	assert.equal(explicit.code, 0, explicit.err);
	assert.equal(JSON.parse(explicit.out).data.snapshot, null);
	assert.equal((await invoke(['check', '-'], '{')).code, 2);
});

test('informational commands do not open a database', async (t) => {
	const { invoke, state } = fixture(t);
	for (const args of [
		[],
		['--help'],
		['-h'],
		['help'],
		['--version'],
		['-v'],
		['-V'],
		['version'],
		['tools'],
		['tools', '--json'],
		['describe', 'search-grimoire'],
		['describe', 'search_grimoire'],
		['skill'],
	]) {
		const result = await invoke(args);
		assert.equal(result.code, 0, args.join(' '));
		assert.ok(result.out);
	}
	assert.equal(existsSync(state.db), false);
	assert.equal(existsSync(state.root), false);
});

test('CLI coerces schema flags, aliases, arrays, booleans and global options', async (t) => {
	const { invoke } = fixture(t);
	for (const text of ['One', 'Two', 'Three'])
		assert.equal((await invoke(['drop-note', '--content', text, '--source', 'test'])).code, 0);
	const inscribed = await invoke([
		'inscribe-spell',
		'--name=sample',
		'--content',
		content,
		'--verbose',
	]);
	assert.equal(inscribed.code, 0, inscribed.err);
	assert.equal(JSON.parse(inscribed.out).data.spell.body.trim(), 'Body');
	for (const flag of ['--note-ids', '--note_ids', '--noteIds']) {
		const id = ['--note-ids', '--note_ids', '--noteIds'].indexOf(flag) + 1;
		const honed = await invoke([
			'hone-spell',
			'--paths',
			'general/sample',
			flag,
			`${id}`,
			flag,
			`${id}`,
			'--compact',
		]);
		assert.equal(honed.code, 0, honed.err);
		assert.equal(honed.out.trim().split('\n').length, 1);
		assert.ok(JSON.parse(honed.out).data.distilledNoteIds.includes(id));
	}
	const listed = await invoke(['hone_spell', '--paths', '["general/sample"]']);
	assert.equal(listed.code, 0, listed.err);
	const limited = await invoke(['review_grimoire', '--view=notes', '--limit', '1']);
	assert.equal(limited.code, 0, limited.err);
});

test('CLI JSON args and stdin, errors and usage exit codes', async (t) => {
	const { invoke, state } = fixture(t);
	for (const value of ['[]', '{}', '{"content":1,"source":"x"}', '{']) {
		const result = await invoke(['call', 'drop_note', value]);
		assert.equal(result.code, 2, value);
		assert.ok(result.err);
		assert.equal(result.out, '');
	}
	assert.equal(existsSync(state.db), false);
	const input = JSON.stringify(note);
	for (const args of [
		['call', 'drop_note', input],
		['call', 'drop-note', '-'],
		['call', 'drop_note'],
	])
		assert.equal((await invoke(args, input)).code, 0);
	const missing = '{"path":"general/absent"}';
	assert.equal((await invoke(['call', 'inspect_grimoire_item', missing])).code, 3);
	for (const args of [
		['unknown'],
		['drop_note', '--bad', '1'],
		['drop_note', '--content'],
		['call', 'drop_note', '{}', '{}'],
	])
		assert.equal((await invoke(args)).code, 2, args.join(' '));
	assert.equal((await runCli(['--db'])).code, 2);
	assert.equal((await runCli(['mcp', '--db'])).code, 2);
});

test('unexpected failures exit 70 in every form', async (t) => {
	const { dir, state } = fixture(t);
	const db = join(dir, 'broken.db');
	writeFileSync(db, 'this is not a database, and it is long enough to be read as one'.repeat(20));
	for (const args of [
		['note', 'drop', note.content, '--source', note.source],
		['call', 'drop_note', JSON.stringify(note)],
	]) {
		const result = await runOn({ ...state, db }, args);
		assert.equal(result.code, 70);
		assert.match(result.err, /not a database/);
	}
});

test('noun verb commands use schema parsing, help, JSON, quiet and stdin', async (t) => {
	const { invoke } = fixture(t);
	const added = await invoke(['note', 'drop', 'One', '--source', 'test', '--json']);
	assert.equal(added.code, 0);
	assert.equal(JSON.parse(added.out).data.noteId, 1);
	const overridden = await invoke(
		['note', 'drop', '-', '--content', 'Two'],
		JSON.stringify({ content: 'Unused', source: 'pipe' }),
	);
	assert.equal(overridden.code, 0, overridden.err);
	const { notes } = JSON.parse((await invoke(['review', 'notes'])).out).data;
	const stored = notes.find((entry: { id: number }) => entry.id === 2);
	assert.equal(stored.content, 'Two');
	assert.equal(stored.source, 'pipe');
	assert.deepEqual(await invoke(['review', 'notes', '--quiet']), await invoke(['review', 'notes']));
	assert.match((await invoke(['note', 'drop', '--help'])).out, /--source/);
	assert.match((await invoke(['help', 'note'])).out, /note drop/);
	for (const shell of ['bash', 'zsh', 'fish'])
		assert.match((await invoke(['completions', shell])).out, /note/);
	const bad = await invoke(['review', 'notes', '--limit=bad', '--json']);
	assert.equal(bad.code, 2);
	assert.equal(JSON.parse(bad.out).error.code, 'usage_error');
	assert.equal((await invoke(['note', 'drop'], JSON.stringify(note))).code, 0);
	assert.equal((await invoke(['note', 'drop', '--source=x', '-'], '{bad')).code, 2);
});

test('error results preserve JSON and map to exit codes', async (t) => {
	const { invoke } = fixture(t);
	assert.equal((await invoke(['spell', 'inscribe', 'sample', '--content', content])).code, 0);
	for (const [args, exit, code] of [
		[['inspect', 'general/absent'], 3, 'not_found'],
		[['spell', 'inscribe', 'sample', '--content', `${content}More\n`], 4, 'conflict'],
		[['spell', 'delete', '../outside'], 2, 'validation_failed'],
	] as [string[], number, string][]) {
		const result = await invoke([...args, '--json']);
		assert.equal(result.code, exit, args.join(' '));
		const { ok, error } = JSON.parse(result.out);
		assert.equal(ok, false);
		assert.equal(error.code, code);
		assert.ok(result.err.includes(error.message));
	}
});

test('verb help accepts trailing positionals and both help spellings', async (t) => {
	const { invoke, state } = fixture(t);
	for (const flag of ['-h', '--help']) {
		const result = await invoke(['note', 'drop', 'index', flag]);
		assert.equal(result.code, 0);
		assert.match(result.out, /--source/);
	}
	assert.equal(existsSync(state.db), false);
});

test('-q matches --quiet before and after modern, legacy and informational commands', async (t) => {
	const { invoke } = fixture(t);
	assert.equal((await invoke(['note', 'drop', 'One', '--source', 'test'])).code, 0);
	for (const args of [
		['review', 'notes'],
		['review_grimoire', '--view=notes'],
		['call', 'review_grimoire', '{"view":"notes"}'],
		['tools'],
		['describe', 'drop_note'],
		['skill'],
		['--version'],
		['version'],
		['--help'],
		['review', 'notes', '--limit=bad', '--json'],
	]) {
		const plain = await invoke(args);
		for (const before of [true, false]) {
			const withFlag = (flag: string) => (before ? [flag, ...args] : [...args, flag]);
			const long = await invoke(withFlag('--quiet'));
			const short = await invoke(withFlag('-q'));
			assert.deepEqual(long, plain);
			assert.deepEqual(short, long, JSON.stringify(withFlag('-q')));
		}
	}
	assert.match((await invoke(['--help'])).out, /-q, --quiet/);
	for (const shell of ['bash', 'zsh'])
		assert.match((await invoke(['completions', shell])).out, /-q --quiet/);
});
