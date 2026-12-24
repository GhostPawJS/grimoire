import assert from 'node:assert/strict';
import { chmodSync, mkdirSync, renameSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { afterEach, beforeEach, describe, it } from 'node:test';
import { catalogue, health, init, network, read, registry, tools, write } from '@ghostpaw/grimoire';
import { createGrimoireMcpServer } from '@ghostpaw/grimoire/mcp';
import { createTestRoot } from './support/test-root.ts';

// What callers do that the types do not foresee: long lists, wrong types, instances of classes.

const many = 20_000;
const ids = Array.from({ length: many }, (_, index) => index + 1);
const skill = (name: string, more = '', body = 'Body') =>
	`---\nname: ${name}\ndescription: d\n${more}---\n${body}\n`;
const wrong = (value: unknown) => value as never;

describe('callers', () => {
	let root: string;
	let cleanup: () => void;
	let db: DatabaseSync;
	const tool = (name: string, input: unknown) =>
		tools.getGrimoireToolByName(name)?.handler({ root, db }, wrong(input)) as {
			ok: boolean;
			summary: string;
		};

	beforeEach(() => {
		({ root, cleanup } = createTestRoot());
		db = new DatabaseSync(':memory:');
		init(root, db);
		write.inscribe(root, db, { name: 'one', chapter: 'general', content: skill('one') });
	});
	afterEach(() => {
		db.close();
		cleanup();
	});

	it('may hand over long files', () => {
		const lines = '  line\n'.repeat(many);
		for (const block of ['|', '>']) {
			const parsed = read.parseSkillMd(skill('x', `license: ${block}\n${lines}`));
			assert.equal(parsed.ok && parsed.frontmatter.license?.length, many * 5);
		}
		const pairs = ids.map((id) => `  k${id}: v\n`).join('');
		const parsed = read.parseSkillMd(skill('x', `metadata:\n${pairs}`));
		assert.equal(parsed.ok && Object.keys(parsed.frontmatter.metadata ?? {}).length, many);
		const unknown = ids.map((id) => `k${id}: v\n`).join('');
		assert.equal(read.validateSkillMd(skill('x', unknown)).warnings.length, many);
		const body = 'word\n'.repeat(many);
		const input = { name: 'long', chapter: 'general', content: skill('long', '', body) };
		assert.equal(write.inscribe(root, db, input).spell.bodyLines, many + 2);
	});

	it('may hand over long lists', async () => {
		const paths = ids.map(() => 'general/one');
		assert.equal(write.seal({ root }, db, paths).sealedPaths.length, 0);
		for (const source of ['a', 'b', 'c'])
			write.dropNote(db, { source, content: `${source} ${'word '.repeat(many)}` });
		assert.equal(write.catalogue(root, db).orphanClusters.length, 1);
		const notes = ids.map((id) => ({ source: 's', content: `n${id}` }));
		assert.equal(write.dropNotes(db, notes).ids.length, many);
		const replace = ids.map((id) => ({ old: `q${id}`, with: 'z' }));
		const refused = [
			['hone_spell', { paths: ids }],
			['hone_spell', { paths, noteIds: ids.map((id) => id + many * 2) }],
			['update_spell', { path: 'general/one', replace }],
			['update_spell', { path: 'general/one', replace: ids }],
			['manage_draft', { action: 'submit', title: 't', rationale: 'r', noteIds: ['x', ...ids] }],
		] as const;
		for (const [name, input] of refused) assert.equal(tool(name, input).ok, false, name);
		assert.equal(tool('hone_spell', { paths }).ok, true);
		const server = createGrimoireMcpServer({ root, dbPath: join(root, 'state.db') });
		const line = JSON.stringify({
			jsonrpc: '2.0',
			id: 1,
			method: 'tools/call',
			params: { name: 'hone_spell', arguments: { paths: ids } },
		});
		assert.equal(JSON.parse((await server.handleLine(line)) ?? 'null').id, 1);
	});

	it('may restore a spell of many files', () => {
		const folder = join(root, 'general/one/assets');
		mkdirSync(folder);
		for (let id = 0; id < 8000; id++) writeFileSync(join(folder, `f${id}`), '');
		const { commitHash } = write.seal({ root }, db, ['general/one']);
		write.updateSpell(root, 'general/one', skill('one', '', 'New'));
		write.seal({ root }, db, ['general/one']);
		assert.equal(write.rollback({ root }, 'general/one', commitHash).success, true);
		assert.match(read.getContent(root, 'general/one'), /Body/);
	});

	it('may ask for the updates of many spells', async () => {
		// Nothing leads to a place that could be asked.
		const insert = db.prepare(
			"INSERT INTO spell_provenance (spell_path, source_type, imported_at) VALUES (?, 'local', 'x')",
		);
		db.exec('BEGIN');
		for (const id of ids) insert.run(`general/s-${id}`);
		db.exec('COMMIT');
		assert.equal((await network.checkUpdates(root, db)).length, many);
	});

	it('gets a validation error for a path, name or file that is no text', () => {
		const refused = { name: 'GrimoireValidationError' };
		for (const value of [['general/one'], null, undefined, 5, { toString: () => 'general/one' }]) {
			const path = wrong(value);
			assert.throws(() => read.getSpell(root, path), refused);
			assert.throws(() => read.getContent(root, path), refused);
			assert.throws(() => read.rank({ root }, path), refused);
			assert.throws(() => read.validate(root, path), refused);
			assert.throws(() => write.moveSpell(root, path, 'general/two', db), refused);
			assert.throws(() => write.shelve(root, path, db), refused);
			assert.throws(() => write.deleteSpell(root, path, db), refused);
			assert.throws(() => write.seal({ root }, db, [path]), refused);
			const input = { name: 'two', chapter: 'general', content: skill('two') };
			assert.throws(() => write.inscribe(root, db, { ...input, name: path }), refused);
			assert.throws(() => write.inscribe(root, db, { ...input, content: path }), refused);
			assert.equal(read.parseSkillMd(path).ok, false);
		}
		const input = { name: 'two', chapter: wrong(['general']), content: skill('two') };
		assert.throws(() => write.inscribe(root, db, input), refused);
		assert.deepEqual(
			read.listSpells(root).map(({ path }) => path),
			['general/one'],
		);
	});

	it('does not seal everything by passing one path instead of a list', () => {
		mkdirSync(join(root, 'general/two'));
		writeFileSync(join(root, 'general/two/SKILL.md'), skill('two'));
		assert.throws(() => write.seal({ root }, db, wrong('general/one')), {
			name: 'GrimoireValidationError',
		});
		assert.equal(read.rank({ root }, 'general/two'), 0);
	});

	it('overwrites a spell only for a force that is true', () => {
		const input = { name: 'one', chapter: 'general', content: skill('one', '', 'New') };
		assert.throws(() => write.inscribe(root, db, { ...input, force: wrong(1) }), {
			name: 'GrimoireConflictError',
		});
	});

	it('cannot submit a draft without its notes', () => {
		const input = { title: 't', rationale: 'r', chapter: 'general' };
		assert.throws(() => write.submitDraft(db, wrong(input)));
		assert.equal(read.pendingDrafts(db).length, 0);
	});

	it('may name a chapter as text, and pass instances whose fields are getters', () => {
		const paths = (chapters: unknown) =>
			read.listSpells(root, { chapters: wrong(chapters) }).map(({ path }) => path);
		assert.deepEqual(paths('general'), ['general/one']);
		assert.deepEqual(paths('ops'), []);
		class Note {
			get source() {
				return 'getter';
			}
			get content() {
				return 'text';
			}
		}
		write.dropNote(db, new Note());
		assert.equal(read.pendingNotes(db)[0]?.source, 'getter');
	});

	it('cannot change the default library by passing null as the Git directory', async () => {
		const options = wrong({ gitDir: null }) as object;
		const one = 'general/one';
		const input = { name: 'two', chapter: 'general', content: skill('two') };
		const upstream = join(root, '.upstream');
		mkdirSync(upstream, { recursive: true });
		writeFileSync(join(upstream, 'SKILL.md'), skill('three'));
		const calls: Array<() => unknown> = [
			() => write.deleteSpell(root, one, db, options),
			() => write.shelve(root, one, db, options),
			() => write.unshelve(root, one, db, options),
			() => write.moveSpell(root, one, 'general/two', db, options),
			() => write.updateSpell(root, one, skill('one', '', 'Other'), options),
			() => write.repair(root, one, options),
			() => write.repairAll(root, options),
			() => write.inscribe(root, db, { ...input, ...options }),
			() => write.adoptSpell(root, db, upstream, options),
			() => write.adoptSpells(root, db, [upstream], options),
			() => write.seal(wrong({ root, gitDir: null }), db, [one]),
			() => write.rollback(wrong({ root, gitDir: null }), one, 'HEAD'),
			() => init(root, db, options),
		];
		for (const call of calls) assert.throws(call, TypeError, String(call));
		await assert.rejects(network.applyUpdate(root, db, one, options), TypeError);
		assert.deepEqual(
			read.listSpells(root).map((spell) => [spell.path, spell.body, spell.rank]),
			[[one, 'Body\n', 1]],
		);
	});

	it('get the default history where any empty value has always meant it', async () => {
		for (const gitDir of [null, false, 0, ''].map(wrong)) {
			const { rankDistribution } = write.catalogue(root, db, { gitDir });
			assert.deepEqual(rankDistribution, { 'general/one': 1 });
			assert.deepEqual(await network.checkUpdates(root, db, { gitDir }), []);
			const inspect = tools.getGrimoireToolByName('inspect_grimoire_item');
			const answer = inspect?.handler(
				{ root, db, gitDir },
				wrong({ kind: 'spell', path: 'general/one' }),
			);
			assert.match((answer as { summary: string }).summary, /rank 1/);
		}
	});

	it('do not get more than they asked for by passing null or no list', async () => {
		write.dropNote(db, { source: 's', content: 'c' });
		const nothing = wrong(null);
		assert.throws(() => read.listNotes(db, nothing), TypeError);
		assert.throws(() => write.dropNotes(db, nothing), TypeError);
		assert.throws(() => write.adoptSpells(root, db, nothing), TypeError);
		assert.throws(() => read.serializeSkillMd(nothing, ''), TypeError);
		const undated = catalogue.computeStaleness(0, wrong(undefined), 0, 1, 1);
		assert.equal(undated.isDormant, false);
		assert.equal(
			read.serializeSkillMd({ name: 'a', description: 'b' }, nothing),
			read.serializeSkillMd({ name: 'a', description: 'b' }, ''),
		);
		await assert.rejects(network.searchSkills('q', { sources: wrong(1) }), TypeError);
		await assert.rejects(network.refreshIndex(db, { searchTerms: wrong(1) }), TypeError);
		const upstream = join(root, '.upstream');
		mkdirSync(upstream, { recursive: true });
		writeFileSync(join(upstream, 'SKILL.md'), skill('three'));
		await assert.rejects(network.scout(root, db, upstream, { chapter: nothing }), {
			code: 'GRIMOIRE_VALIDATION',
		});
		assert.equal(read.listSpells(root).length, 1);
		const adopted = write.adoptSpell(root, db, upstream, { provenance: wrong(false) });
		assert.equal(adopted.provenance, undefined);
		assert.equal(adopted.spell.frontmatter.metadata, undefined);
	});

	it('get an error for a value without a JSON form, and all results for a huge limit', async (t) => {
		for (const noteIds of [() => 1, Symbol('x')])
			assert.throws(
				() =>
					write.submitDraft(db, {
						title: 't',
						rationale: 'r',
						chapter: 'ops',
						noteIds: wrong(noteIds),
					}),
				{ code: 'GRIMOIRE_VALIDATION' },
			);
		assert.throws(() => catalogue.computeSealVelocity(wrong({ length: 1, 0: 1 }), 2), TypeError);
		const found = ['a', 'b', 'c'].map((name) => ({
			...{ slug: name, name, description: 'd', adoptionCount: 1 },
			...{ sourceRepo: `owner/${name}`, sourcePath: `${name}/SKILL.md` },
			fetchUrl: `https://example.invalid/${name}`,
		}));
		t.mock.method(globalThis, 'fetch', async () => Response.json(found));
		for (const limit of [Number.MAX_SAFE_INTEGER, 2 ** 53 + 2, Number.POSITIVE_INFINITY]) {
			const results = await network.searchSkills('q', { limit, sources: ['agentskillhub'] });
			assert.equal(results.length, 3, String(limit));
		}
	});

	it('get a result, not an exception, if the history is a link', () => {
		const elsewhere = join(root, '../elsewhere');
		renameSync(join(root, '.grimoire-git'), elsewhere);
		symlinkSync(elsewhere, join(root, '.grimoire-git'), 'junction');
		try {
			for (const [name, input] of [
				['hone_spell', {}],
				['inscribe_spell', { name: 'two', content: skill('two') }],
				['update_spell', { path: 'general/one', content: skill('one') }],
				['manage_spell', { action: 'shelve', path: 'general/one' }],
			] as const)
				assert.equal(tool(name, input).ok, false, name);
			assert.equal(tool('run_catalogue', {}).ok, true);
			assert.equal(read.listSpells(root)[0]?.rank, 0);
			assert.deepEqual(read.history({ root }), []);
			assert.equal(read.rank({ root }, 'general/one'), 0);
		} finally {
			rmSync(elsewhere, { recursive: true });
		}
	});

	it('can read the index after an answer with an impossible number', async () => {
		const { fetch } = globalThis;
		const item = { source: 'github', slug: 'a/b', name: 'found', adoptionCount: 1e16 };
		globalThis.fetch = async () => Response.json([item]);
		try {
			await network.refreshIndex(db, { searchTerms: ['x'] });
		} finally {
			globalThis.fetch = fetch;
		}
		const [found] = registry.searchIndex(db, 'found');
		assert.equal(found?.name, 'found');
		assert.equal(found?.adoptionCount ?? null, null);
	});

	it('change nothing with a time or count that could not be read back', () => {
		registry.initRegistryTables(db);
		write.dropNote(db, { source: 's', content: 'known' });
		const now = 1.7e18; // in nanoseconds
		const folder = join(root, 'general', 'one');
		const item = { source: 'github' as const, slug: 'a', name: 'a', adoptionCount: now };
		const snapshot = write.catalogue(root, db);
		const tables = [
			'spell_notes',
			'spell_events',
			'spell_drafts',
			'scout_index',
			'grimoire_health',
		];
		const stored = () => [
			...tables.map((name) => db.prepare(`SELECT * FROM ${name}`).all()),
			read.history({ root }),
			read.listSpells(root).map(({ path }) => path),
		];
		const before = stored();
		for (const late of [
			() => write.dropNote(db, { source: 's', content: 'c', now }),
			() =>
				write.dropNotes(db, [
					{ source: 's', content: 'c' },
					{ source: 's', content: 'c', now },
				]),
			() => write.logEvent(db, { spell: 'general/one', event: 'read', now }),
			() => write.submitDraft(db, { title: 't', rationale: 'r', chapter: 'c', noteIds: [1], now }),
			() => write.inscribe(root, db, { name: 'two', content: skill('two'), now }),
			() => write.adoptSpell(root, db, folder, { chapter: 'ops', now }),
			() => registry.upsertIndexEntry(db, item),
			() => health.saveCatalogue(db, { ...snapshot, totalSpells: now }),
		]) {
			assert.throws(
				late,
				/^Error: Value is too large to be represented as a JavaScript number: 17/,
			);
			assert.deepEqual(stored(), before);
		}
		const { errors } = write.adoptSpells(root, db, [folder], { chapter: 'ops', now });
		assert.match(errors[0]?.error ?? '', /too large/);
		assert.deepEqual(stored(), before);
		assert.equal(write.enforceNoteCap(db, now).expired, 0);
	});

	it('get the errors of the system as they are', (test) => {
		if (process.platform === 'win32' || process.getuid?.() === 0) return test.skip();
		const store = join(root, '.grimoire-git');
		db.function('close_store', () => {
			chmodSync(store, 0o555);
			return 1;
		});
		db.exec(
			'CREATE TEMP TRIGGER closing BEFORE DELETE ON spell_events BEGIN SELECT close_store(); END',
		);
		try {
			assert.throws(
				() => write.deleteSpell(root, 'general/one', db),
				(error: NodeJS.ErrnoException) =>
					error instanceof Error &&
					error.name === 'Error' &&
					error.code === 'EACCES' &&
					/^EACCES.*grimoire\.lock/.test(error.message),
			);
		} finally {
			chmodSync(store, 0o755);
		}
	});

	it('cannot store anything alone after SQLite has ended a transaction', () => {
		db.exec(`CREATE TEMP TRIGGER full BEFORE INSERT ON spell_notes WHEN NEW.content = 'second'
			BEGIN SELECT RAISE(ROLLBACK, 'disk is full'); END`);
		const note = (content: string) => ({ source: 's', content });
		assert.throws(
			() => write.dropNotes(db, ['first', 'second', 'third'].map(note)),
			/disk is full/,
		);
		assert.equal(read.listNotes(db).length, 0);
		assert.equal(db.isTransaction, false);
	});

	it('keep both spells if the one that should replace another cannot be read', (test) => {
		if (process.platform === 'win32' || process.getuid?.() === 0) return test.skip();
		write.inscribe(root, db, { name: 'two', chapter: 'general', content: skill('two') });
		const file = join(root, 'general/one/SKILL.md');
		chmodSync(file, 0);
		assert.throws(
			() => write.moveSpell(root, 'general/one', 'general/two', db, { force: true }),
			/EACCES/,
		);
		chmodSync(file, 0o644);
		assert.deepEqual(
			read
				.listSpells(root)
				.map((spell) => spell.path)
				.sort(),
			['general/one', 'general/two'],
		);
	});
});
