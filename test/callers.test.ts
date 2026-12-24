import assert from 'node:assert/strict';
import { chmodSync, mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { afterEach, beforeEach, describe, it } from 'node:test';
import { catalogue, init, network, read, tools, write } from '@ghostpaw/grimoire';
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
