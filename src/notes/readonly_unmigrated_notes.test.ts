import assert from 'node:assert/strict';
import { chmodSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { Readable, Writable } from 'node:stream';
import { type TestContext, test } from 'node:test';
import type { GrimoireDb } from '../database.ts';
import { openTestDatabase } from '../lib/open-test-database.ts';
import { createTestRoot } from '../lib/test-root.ts';
import { grimoireCliOptions } from '../surface/grimoire_cli_options.ts';
import { runToolCli } from '../surfaces/cli.ts';
import { initNoteTables } from './init_note_tables.ts';
import { listNotes } from './list_notes.ts';

function reasonColumn(path: string): number {
	const db = new DatabaseSync(path, { readOnly: true });
	try {
		const columns = db.prepare('PRAGMA table_info(spell_notes)').all() as { name: string }[];
		return columns.filter((column) => column.name === 'reason').length;
	} finally {
		db.close();
	}
}

test('reads on a read-only unmigrated database succeed without adding spell_notes.reason', async (t: TestContext) => {
	const { root, cleanup } = createTestRoot();
	t.after(cleanup);
	const dbPath = join(root, 'notes.db');
	const run = async (args: string[]) => {
		let out = '';
		let err = '';
		const code = await runToolCli(
			['-q', '--root', root, '--db', dbPath, '--json', ...args, '--git-dir', join(root, 'history')],
			{
				...grimoireCliOptions,
				stdin: Readable.from([]),
				stdout: new Writable({
					write(chunk, _encoding, done) {
						out += String(chunk);
						done();
					},
				}),
				stderr: new Writable({
					write(chunk, _encoding, done) {
						err += String(chunk);
						done();
					},
				}),
			},
		);
		return { code, out, err };
	};

	const dropped = await run(['note', 'drop', 'Older schema note', '--source', 'test']);
	assert.equal(dropped.code, 0, dropped.err);
	for (const suffix of ['-wal', '-shm']) rmSync(dbPath + suffix, { force: true });
	const legacy = new DatabaseSync(dbPath);
	legacy.exec('ALTER TABLE spell_notes DROP COLUMN reason');
	legacy.close();
	assert.equal(reasonColumn(dbPath), 0);

	chmodSync(dbPath, 0o400);
	try {
		for (const args of [
			['review', 'notes'],
			['search', 'schema'],
		]) {
			const result = await run(args);
			assert.equal(result.code, 0, `${args.join(' ')}: ${result.out} ${result.err}`);
			assert.equal(JSON.parse(result.out).ok, true);
		}
		assert.equal(reasonColumn(dbPath), 0);
	} finally {
		chmodSync(dbPath, 0o600);
	}

	for (const suffix of ['-wal', '-shm']) chmodSync(dbPath + suffix, 0o400);
	const blocked = await run(['review', 'notes']);
	assert.notEqual(blocked.code, 0, blocked.out);
	assert.match(blocked.out + blocked.err, /readonly/i);
	assert.equal(reasonColumn(dbPath), 0);

	for (const suffix of ['-wal', '-shm']) rmSync(dbPath + suffix, { force: true });
	const migrated = await run(['review', 'notes']);
	assert.equal(migrated.code, 0, migrated.err);
	assert.equal(reasonColumn(dbPath), 1);
});

function legacyDatabase(path: string): void {
	const db = new DatabaseSync(path);
	db.exec(`CREATE TABLE spell_notes (id INTEGER PRIMARY KEY, source TEXT NOT NULL, source_id TEXT,
		content TEXT NOT NULL, domain TEXT, status TEXT NOT NULL DEFAULT 'pending',
		distilled_by TEXT, created_at INTEGER NOT NULL);
		INSERT INTO spell_notes (source, content, created_at) VALUES ('test', 'Older schema note', 0)`);
	db.close();
}

test('query_only and read-only connections skip the reason migration; writable ones migrate', (t: TestContext) => {
	const { root, cleanup } = createTestRoot();
	t.after(cleanup);

	const queryOnlyPath = join(root, 'query-only.db');
	legacyDatabase(queryOnlyPath);
	const queryOnly = new DatabaseSync(queryOnlyPath);
	queryOnly.exec('PRAGMA query_only=ON');
	initNoteTables(queryOnly as unknown as GrimoireDb);
	assert.equal(listNotes(queryOnly as unknown as GrimoireDb).length, 1);
	queryOnly.close();
	assert.equal(reasonColumn(queryOnlyPath), 0);

	const readOnlyPath = join(root, 'read-only.db');
	legacyDatabase(readOnlyPath);
	const indexed = new DatabaseSync(readOnlyPath);
	indexed.exec('CREATE INDEX idx_notes_status ON spell_notes(status, domain)');
	indexed.close();
	const readOnly = new DatabaseSync(readOnlyPath, { readOnly: true });
	assert.equal(readOnly.prepare('PRAGMA query_only').get()?.query_only, 0);
	initNoteTables(readOnly as unknown as GrimoireDb);
	assert.equal(listNotes(readOnly as unknown as GrimoireDb)[0]?.reason, undefined);
	readOnly.close();
	assert.equal(reasonColumn(readOnlyPath), 0);

	const writable = new DatabaseSync(readOnlyPath);
	initNoteTables(writable as unknown as GrimoireDb);
	writable.close();
	assert.equal(reasonColumn(readOnlyPath), 1);
});

test('read-only connections skip missing tables and indexes on writable files', (t) => {
	const { root, cleanup } = createTestRoot();
	t.after(cleanup);
	const path = join(root, 'notes.db');
	new DatabaseSync(path).close();
	for (const tableExists of [false, true]) {
		if (tableExists) legacyDatabase(path);
		const db = new DatabaseSync(path, { readOnly: true });
		try {
			initNoteTables(db as unknown as GrimoireDb);
			assert.deepEqual(
				db
					.prepare('SELECT name FROM sqlite_master')
					.all()
					.map((row) => row.name),
				tableExists ? ['spell_notes'] : [],
			);
		} finally {
			db.close();
		}
		assert.equal(reasonColumn(path), 0);
	}
});

const oldSchema =
	'CREATE TABLE spell_notes (id INTEGER PRIMARY KEY, source TEXT, source_id TEXT, content TEXT, created_at INTEGER)';

for (const [name, schema] of [
	['empty', ''],
	['pre-status', oldSchema],
] as const) {
	test(`query_only leaves the ${name} database unchanged`, (t) => {
		const db = openTestDatabase();
		t.after(() => db.close());
		if (schema) db.exec(schema);
		db.exec('PRAGMA query_only=ON');
		const objects = db.prepare('SELECT sql FROM sqlite_master');
		const before = objects.all();
		initNoteTables(db);
		assert.deepEqual(objects.all(), before);
	});
}

test('a read-only pre-status database skips index creation and migration', (t) => {
	const { root, cleanup } = createTestRoot();
	t.after(cleanup);
	const path = join(root, 'legacy.db');
	const legacy = new DatabaseSync(path);
	legacy.exec(oldSchema);
	legacy.close();
	chmodSync(path, 0o400);
	const db = new DatabaseSync(path);
	try {
		initNoteTables(db as unknown as GrimoireDb);
		assert.equal(
			db.prepare("SELECT 1 FROM sqlite_master WHERE name = 'idx_notes_status'").get(),
			undefined,
		);
	} finally {
		db.close();
		chmodSync(path, 0o600);
	}
	assert.equal(reasonColumn(path), 0);
});

test('a writable database propagates index creation errors', (t) => {
	const { root, cleanup } = createTestRoot();
	t.after(cleanup);
	const db = new DatabaseSync(join(root, 'invalid.db'));
	t.after(() => db.close());
	db.exec(oldSchema);
	assert.throws(() => initNoteTables(db as unknown as GrimoireDb), /no such column: status/i);
});

test('an in-memory database propagates readonly errors', (t) => {
	const db = openTestDatabase();
	t.after(() => db.close());
	t.mock.method(db, 'exec', () => {
		throw new Error('readonly');
	});
	assert.throws(() => initNoteTables(db), /readonly/);
});
