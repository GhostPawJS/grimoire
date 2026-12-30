import assert from 'node:assert/strict';
import {
	chmodSync,
	existsSync,
	mkdirSync,
	mkdtempSync,
	readdirSync,
	readFileSync,
	rmSync,
	statSync,
	writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join, relative } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { Readable, Writable } from 'node:stream';
import { type TestContext, test } from 'node:test';
import { pathToFileURL } from 'node:url';
import { createGrimoireMcpServer, openGrimoireContext, openGrimoireDb } from '../mcp.ts';
import { runToolCli } from '../surfaces/cli.ts';
import { grimoireCliOptions } from './grimoire_cli_options.ts';
import { grimoireOwnedMcpServer } from './grimoire_owned_mcp_server.ts';

function fixture(t: TestContext) {
	const dir = mkdtempSync(join(tmpdir(), 'grimoire-reader-'));
	const root = join(dir, 'root');
	const dbPath = relative(process.cwd(), join(dir, 'a #?%.db'));
	t.after(() => {
		chmodSync(dir, 0o700);
		rmSync(dir, { recursive: true, force: true });
	});
	return { root, dir, dbPath };
}
async function invoke({ dbPath, root }: { dbPath: string; root: string }, ...args: string[]) {
	const chunks = { out: '', err: '' };
	const capture = (key: keyof typeof chunks) =>
		new Writable({
			write(chunk, _encoding, done) {
				chunks[key] += chunk;
				done();
			},
		});
	const code = await runToolCli(['--db', dbPath, '--root', root, ...args], {
		...grimoireCliOptions,
		stdin: Readable.from([]),
		stdout: capture('out'),
		stderr: capture('err'),
	});
	return { ...chunks, code };
}
function state({ dbPath, dir }: ReturnType<typeof fixture>) {
	const db = new DatabaseSync(`${pathToFileURL(dbPath).href}?immutable=1`, { readOnly: true });
	try {
		return {
			bytes: readFileSync(dbPath),
			mtime: statSync(dbPath, { bigint: true }).mtimeNs,
			schema: db.prepare('SELECT * FROM sqlite_master ORDER BY name').all(),
			files: readdirSync(dir, { recursive: true }).sort(),
		};
	} finally {
		db.close();
	}
}
async function client(server: ReturnType<typeof createGrimoireMcpServer>) {
	await server.handleMessage({ jsonrpc: '2.0', id: 1, method: 'initialize' });
	return async (name = 'review_grimoire', args: object = { view: 'notes' }) =>
		JSON.parse(
			(await server.handleLine(
				JSON.stringify({
					jsonrpc: '2.0',
					id: 2,
					method: 'tools/call',
					params: { name, arguments: args },
				}),
			)) as string,
		).result;
}
function writeDemo(root: string) {
	const spell = join(root, 'general', 'demo');
	mkdirSync(spell, { recursive: true });
	writeFileSync(
		join(spell, 'SKILL.md'),
		'---\nname: demo\ndescription: Check releases\n---\nCheck releases.',
	);
}

function reads(path: string) {
	const db = new DatabaseSync(path, { readOnly: true });
	try {
		return db.prepare("SELECT count(*) AS n FROM spell_events WHERE event='read'").get()?.n;
	} finally {
		db.close();
	}
}

test('direct CLI and owned MCP inspect each log one read on a writable database', async (t) => {
	const f = fixture(t);
	writeDemo(f.root);
	assert.equal((await invoke(f, 'migrate')).code, 0);
	assert.equal(reads(f.dbPath), 0);
	const result = await invoke(f, 'inspect', 'general/demo');
	assert.equal(result.code, 0, result.err);
	assert.equal(reads(f.dbPath), 1);
	const call = await client(createGrimoireMcpServer(f));
	assert.equal((await call('inspect_grimoire_item', { path: 'general/demo' })).isError, false);
	assert.equal(reads(f.dbPath), 2);
});

test('explicit read-only inspect, generic calls and other reads leave writable state unchanged', async (t) => {
	const f = fixture(t);
	writeDemo(f.root);
	assert.equal((await invoke(f, 'migrate')).code, 0);
	const before = state(f);
	for (const args of [
		['inspect', 'general/demo', '--read-only'],
		['search', 'demo'],
		['review', 'notes'],
		['check'],
		['call', 'inspect_grimoire_item', '{"path":"general/demo"}'],
		['call', 'search_grimoire', '{"query":"demo"}'],
		['call', 'review_grimoire', '{"view":"notes"}'],
	]) {
		const result = await invoke(f, ...args);
		assert.equal(result.code, 0, result.err);
		assert.deepEqual(state(f), before);
	}
	const call = await client(createGrimoireMcpServer({ ...f, readOnly: true }));
	assert.equal((await call('inspect_grimoire_item', { path: 'general/demo' })).isError, false);
	assert.deepEqual(state(f), before);
	assert.equal(reads(f.dbPath), 0);
});

test('default inspect takes a snapshot if either the file or directory is read-only', async (t) => {
	const f = fixture(t);
	writeDemo(f.root);
	assert.equal((await invoke(f, 'migrate')).code, 0);
	const before = state(f);
	for (const [file, dir] of [
		[0o400, 0o700],
		[0o600, 0o500],
	] as const) {
		chmodSync(f.dbPath, file);
		chmodSync(f.dir, dir);
		const result = await invoke(f, 'inspect', 'general/demo');
		assert.equal(result.code, 0, result.err);
		assert.deepEqual(state(f), before);
	}
});

test('default inspect creates a missing database and logs the read', async (t) => {
	const f = fixture(t);
	writeDemo(f.root);
	const result = await invoke(f, 'inspect', 'general/demo');
	assert.equal(result.code, 0, result.err);
	assert.equal(reads(f.dbPath), 1);
});

const add = ['note', 'drop', 'evidence', '--source', 'practice', '--json'];
test('all views, search, inspect, call and MCP leave a checkpointed database and Git alone', async (t) => {
	const f = fixture(t);
	const fresh = await invoke(f, 'migrate', '--json');
	assert.equal(fresh.code, 0, fresh.err);
	assert.equal(JSON.parse(fresh.out).before, 0);
	assert.equal(existsSync(f.root), false);
	writeDemo(f.root);
	mkdirSync(join(f.dir, '.grimoire-git'));
	const before = state(f);
	assert.ok(!before.files.some((file) => /-wal$|-shm$/.test(String(file))));
	chmodSync(f.dbPath, 0o400);
	chmodSync(f.dir, 0o500);
	for (const args of [
		['--read-only', 'search', 'demo'],
		['inspect', 'general/demo'],
		['check'],
		['call', 'search_grimoire', '{"query":"demo"}'],
		['review_grimoire', '--view', 'notes'],
		...[
			'check',
			'notes',
			'chapters',
			'index',
			'health',
			'resonance',
			'drafts',
			'validation',
			'provenance',
		].map((view) => ['review', view]),
	]) {
		const result = await invoke(f, ...args, '--json');
		assert.equal(result.code, 0, result.err);
		assert.equal(JSON.parse(result.out).ok, true);
		assert.deepEqual(state(f), before);
	}
	const call = await client(createGrimoireMcpServer(f));
	assert.equal((await call('inspect_grimoire_item', { path: 'general/demo' })).isError, false);
	assert.deepEqual(state(f), before);
});
test('missing reads and refused writes never create directories', async (t) => {
	const f = fixture(t);
	f.dbPath = join(f.dir, 'nested', 'state.db');
	for (const args of [
		['inspect', 'general/demo', '--read-only'],
		['call', 'inspect_grimoire_item', '{"path":"general/demo"}'],
		['call', 'search_grimoire', '{"query":"demo"}'],
		['check'],
		['search', 'demo'],
		['review', 'notes'],
		['call', 'review_grimoire', '{"view":"notes"}'],
	]) {
		assert.deepEqual(await invoke(f, ...args), {
			out: '',
			err: `Database not found: ${f.dbPath} (it is created by the first write)\n`,
			code: 3,
		});
	}
	for (const args of [
		add,
		['migrate'],
		['scout', 'search', 'demo'],
		['call', 'drop_note', '{}'],
		['drop_note', '--source', 'test', '--content', 'abc'],
	]) {
		const result = await invoke(f, ...args, '--read-only');
		assert.equal(result.code, 2);
		assert.match(result.err, /--read-only/);
	}
	const call = await client(createGrimoireMcpServer({ ...f, readOnly: true }));
	assert.equal((await call()).isError, true);
	assert.match(
		JSON.stringify(await call('drop_note', { source: 'test', content: 'abc' })),
		/--read-only/,
	);
	assert.equal((await invoke(f, 'migrate', '--help')).code, 0);
	assert.equal((await invoke(f, 'migrate', 'extra')).code, 2);
	assert.deepEqual(readdirSync(f.dir), []);
});
for (const command of [['migrate', '--json'], add])
	test(`legacy notes stay readable until ${command[0]} upgrades once`, async (t) => {
		const f = fixture(t);
		assert.equal((await invoke(f, ...add)).err, '');
		const db = new DatabaseSync(f.dbPath);
		db.exec('ALTER TABLE spell_notes DROP COLUMN reason');
		const before = Number(db.prepare('PRAGMA schema_version').get()?.schema_version);
		db.close();
		const saved = state(f);
		for (const mode of [0o600, 0o400]) {
			chmodSync(f.dbPath, mode);
			const read = await invoke(f, 'review', 'notes', '--json');
			assert.equal(read.code, 0, read.err);
			assert.equal(JSON.parse(read.out).data.notes[0].content, 'evidence');
			assert.deepEqual(state(f), saved);
		}
		chmodSync(f.dbPath, 0o600);
		const upgrade = await invoke(f, ...command);
		const after = before + 1;
		assert.equal(upgrade.code, 0, upgrade.err);
		assert.equal(upgrade.err, `Grimoire database schema upgraded (${before} -> ${after}).\n`);
		if (command[0] === 'migrate')
			assert.deepEqual(JSON.parse(upgrade.out), { ok: true, before, after });
		const again = await invoke(f, 'migrate', '--json');
		assert.deepEqual(JSON.parse(again.out), { ok: true, before: after, after });
		assert.equal(again.err, '');
		assert.equal((await invoke(f, ...add)).err, '');
	});
test('missing required tables give a migration hint only for affected reads', async (t) => {
	const f = fixture(t);
	const db = new DatabaseSync(f.dbPath);
	db.exec('CREATE TABLE legacy(id INTEGER)');
	db.close();
	const before = state(f);
	for (const args of [
		['review', 'notes'],
		['call', 'review_grimoire', '{"view":"notes"}'],
	]) {
		const result = await invoke(f, ...args);
		assert.equal(result.code, 1);
		assert.match(result.err, /run ghostpaw-grimoire migrate/);
	}
	assert.equal((await invoke(f, 'search', 'demo')).code, 0);
	assert.deepEqual(state(f), before);
});
test('active WAL commits reach new snapshots while existing snapshots reject writes and stay stable', async (t) => {
	const f = fixture(t);
	const writer = await openGrimoireDb(f.dbPath);
	t.after(() => writer.close());
	const call = await client(createGrimoireMcpServer({ ...f, readOnly: true }));
	assert.equal((await call()).structuredContent.data.total, 0);
	writer.exec("INSERT INTO spell_notes(source,content,created_at) VALUES('test','live',1)");
	assert.ok(existsSync(`${f.dbPath}-wal`));
	const db = await openGrimoireDb(f.dbPath, true);
	t.after(() => db.close());
	assert.throws(() => db.exec('DELETE FROM spell_notes'), /readonly/i);
	assert.match((await invoke(f, 'review', 'notes')).out, /live/);
	assert.equal((await call()).structuredContent.data.total, 1);
	writer.exec('DELETE FROM spell_notes; PRAGMA wal_checkpoint(TRUNCATE)');
	assert.equal(db.prepare('SELECT content FROM spell_notes').get()?.content, 'live');
	const context = await openGrimoireContext({ ...f, readOnly: true });
	t.after(() => context.db.close());
	assert.throws(() => context.db.exec('CREATE TABLE unsafe(i)'), /readonly/i);
	assert.equal(existsSync(f.root), false);
});
for (const memory of [false, true])
	test(`owned MCP preserves ${memory ? 'memory' : 'file'} writes across calls`, async (t) => {
		const f = fixture(t);
		if (memory) f.dbPath = ':memory:';
		const { server, close } = grimoireOwnedMcpServer(f);
		t.after(close);
		const call = await client(server);
		assert.equal((await call('drop_note', { source: 'test', content: 'abc' })).isError, false);
		assert.equal((await call()).structuredContent.data.total, 1);
		if (!memory) assert.equal(existsSync(`${f.dbPath}-wal`), false);
	});

test('read-only memory API starts empty and the CLI can review an empty session', async (t) => {
	const f = fixture(t);
	const db = await openGrimoireDb(':memory:', true);
	t.after(() => db.close());
	assert.equal(db.prepare('SELECT * FROM sqlite_master').get(), undefined);
	assert.throws(() => db.exec('CREATE TABLE unsafe(i)'), /readonly/i);
	const result = await invoke(
		{ ...f, dbPath: ':memory:' },
		'--read-only',
		'review',
		'notes',
		'--json',
	);
	assert.equal(result.code, 0, result.err);
	assert.equal(JSON.parse(result.out).data.total, 0);
	assert.deepEqual(readdirSync(f.dir), []);
});

test('surface tools match the public registry and classify every action consistently', async () => {
	const { grimoireTools } = await import('../tools/tool_registry.ts');
	assert.deepEqual(
		grimoireCliOptions.tools.map((t) => t.name),
		grimoireTools.map((t) => t.name),
	);
	for (const tool of grimoireCliOptions.tools) {
		assert.equal(tool.readOnly, tool.sideEffects === 'none');
		assert.equal(
			tool.readOnly,
			['search_grimoire', 'review_grimoire', 'inspect_grimoire_item'].includes(tool.name),
		);
	}
});
