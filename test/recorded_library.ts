/**
 * What the library answers about folders and databases that others have written to, recorded from
 * release 0.7.4 (`recorded_library.json`). Record again, from the build that `GRIMOIRE_LIBRARY`
 * names, with `node --experimental-strip-types test/recorded_library.ts`.
 */
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { withEnv } from './support/env.ts';
import { tmpdir } from './support/tmpdir.ts';

const library = process.env.GRIMOIRE_LIBRARY;
const grimoire: typeof import('../dist/index.js') = await import(
	library ? pathToFileURL(library).href : new URL('../dist/index.js', import.meta.url).href
);
const { read, write, tools, skills, soul, init } = grimoire;
const day = 86_400_000;
const now = 1_800_000_000_000;
// biome-ignore lint/suspicious/noExplicitAny: some of these calls are wrong on purpose
type Loose = any;

interface World {
	root: string;
	db: DatabaseSync;
	put: (path: string, text: string) => void;
}

const skill = (name: string, body = '# Steps\n\n1. Run it\n', more = '') =>
	`---\nname: ${name}\ndescription: How to ${name}\n${more}---\n${body}`;

function attempt(run: () => unknown) {
	try {
		return run() ?? null;
	} catch (error) {
		const { name, message, code } = error as Error & { code?: unknown };
		return { name, message, code };
	}
}

/** Everything that can be read. */
function everything({ root, db }: World, ...queries: string[]) {
	const git = { root };
	const spells = attempt(() => read.listSpells(root));
	const paths = Array.isArray(spells) ? spells.map(({ path }) => path as string) : [];
	return {
		spells,
		chapters: attempt(() => read.listChapters(root)),
		index: attempt(() => read.formatIndex(read.buildIndex(root))),
		ranks: attempt(() => read.allRanks(git)),
		history: attempt(() => read.history(git)),
		pending: attempt(() => read.pendingChanges(git)),
		validation: attempt(() => read.validateAll(root)),
		details: paths.map((path) => [
			path,
			attempt(() => read.getSpell(root, path, db)),
			attempt(() => read.history(git, path)),
			attempt(() => read.resonance(db, path, { now })),
			attempt(() => read.getProvenance(db, path)),
		]),
		notes: attempt(() => [read.listNotes(db), read.noteCounts(db), read.pendingDrafts(db)]),
		catalogue: attempt(() => [read.readCatalogue(db), read.catalogueReadiness(db)]),
		found: queries.map((query) => attempt(() => read.searchIndex(db, query))),
	};
}

function filled(world: World) {
	const { root, db } = world;
	for (const [name, chapter] of [
		['deploy', 'ops'],
		['rollback', 'ops'],
		['lint', 'code'],
	] as const)
		write.inscribe(root, db, { name, chapter, content: skill(name), now: now - 40 * day });
	write.dropNote(db, { source: 'practice', content: 'deploy needs a tag', now: now - 9 * day });
	write.dropNote(db, { source: 'failure', content: 'lint twice', domain: 'code', now: now - day });
	return world;
}

const changed = (world: World, change: (world: World) => unknown, ...queries: string[]) => {
	filled(world);
	const result = attempt(() => change(world));
	return [result, everything(world, ...queries)];
};
const sql = (text: string) => (world: World) => changed(world, ({ db }) => db.exec(text), 'deploy');
const document = (text: string) => [
	attempt(() => read.parseSkillMd(text)),
	attempt(() => read.validateSkillMd(text)),
	attempt(() => read.validateSkillMd(text, { strict: true } as Loose)),
	attempt(() => read.countBodyLines(text)),
];

export const cases: Record<string, (world: World) => unknown> = {
	'nothing at all': (world) => everything(world, '', 'x'),
	'a few spells': (world) => changed(world, () => null, 'deploy'),
	'sealed again': (world) =>
		changed(world, ({ root, db }) => {
			write.updateSpell(root, 'ops/deploy', skill('deploy', 'Better\n'));
			return write.seal({ root }, db, ['ops/deploy'], 'COMMIT-like: message\n\nwith a body');
		}),
	'moved, shelved and brought back': (world) =>
		changed(world, ({ root, db }) => [
			write.moveSpell(root, 'ops/deploy', 'web/ship', db),
			write.shelve(root, 'ops/rollback', db),
			write.shelve(root, 'code/lint', db),
			write.unshelve(root, 'code/lint', db),
			attempt(() => write.moveSpell(root, 'web/ship', 'code/lint', db)),
		]),
	'rolled back': (world) =>
		changed(world, ({ root, db }) => {
			write.updateSpell(root, 'ops/deploy', skill('deploy', 'Worse\n'));
			write.seal({ root }, db, ['ops/deploy']);
			const first = read.history({ root }, 'ops/deploy').at(-1);
			return write.rollback({ root }, 'ops/deploy', String(first?.hash));
		}),
	'files that others left': (world) =>
		changed(world, ({ put }) => {
			put('ops/deploy/scripts/run.sh', 'echo\n');
			put('ops/ünï/SKILL.md', skill('ünï'));
			put('ops/Upper/SKILL.md', skill('upper'));
			put('ops/plain/SKILL.md', '# No front matter');
			put('ops/empty/SKILL.md', '');
			put('stray.md', 'x');
			put('ops/deep/er/SKILL.md', skill('er'));
			put('.hidden/x/SKILL.md', skill('x'));
		}),
	'spells that vanished': (world) =>
		changed(world, ({ root, db }) => {
			rmSync(join(root, 'ops'), { recursive: true });
			return write.seal({ root }, db);
		}),
	repaired: (world) =>
		changed(world, ({ root, put }) => {
			put('ops/deploy/SKILL.md', '---\nname: other\n---\nx');
			put('ops/bare/SKILL.md', '# Just text\n\nA line.');
			put('ops/crlf/SKILL.md', skill('crlf').replaceAll('\n', '\r\n'));
			chmodSync(join(root, 'ops/bare/SKILL.md'), 0o755);
			return write.repairAll(root);
		}),
	'notes of unknown spells': sql(
		"UPDATE spell_notes SET status='distilled', distilled_by='gone/x'",
	),
	'events far ahead and long ago': sql(
		"UPDATE spell_events SET ts=13500000000000 WHERE id=1; UPDATE spell_events SET ts='nonsense' WHERE id=2; UPDATE spell_events SET ts=-5 WHERE id=3",
	),
	'no tables': sql('DROP TABLE spell_events; DROP TABLE spell_notes'),
	catalogued: (world) =>
		changed(world, ({ root, db }) => write.catalogue(root, db, { now, staleDays: 3 })),
	'documents, as they come': () =>
		[
			'',
			'---',
			'---\n---\n',
			'---\nname: a\n---',
			skill('a'),
			`\ufeff${skill('a')}`,
			skill('a').replaceAll('\n', '\r\n'),
			skill('a', 'x', 'license: MIT\nallowed-tools: Bash Read\n'),
			skill('a', 'x', 'metadata:\n  author: me\n  2: two\n  1: one\n'),
			skill('a', 'x', 'disable-model-invocation: yes\nunknown: 1\n'),
			skill('a', 'x', 'compatibility: "quo\\"ted \\u00e9"\n'),
			skill('a', 'x', "compatibility: 'it''s'\n"),
			skill('a', 'x', 'compatibility: |\n  two\n  lines\n'),
			skill('a', 'x', 'compatibility: >-\n  fold\n  ed\n\n  up\n'),
			skill('a', 'x', '# a comment\nlicense: x # not one\n'),
			skill('a', 'x', 'license: [a, b]\n'),
			skill('a', 'x', 'license: {a: b}\n'),
			skill('a', 'x', 'name: b\n'),
			`---\nname: ${'x'.repeat(70)}\ndescription: ${'y'.repeat(1100)}\n---\n`,
			skill('a', 'line\n'.repeat(600)),
			skill('a', 'a\u2028b\u0085c\n'),
		].map(document),
	'helpers of the tools': () =>
		[
			tools.stringSchema('a'),
			tools.numberSchema('b'),
			tools.integerSchema('c'),
			tools.booleanSchema('d'),
			tools.enumSchema('e', ['x', 'y']),
			tools.literalSchema('x', 'f'),
			tools.arraySchema(tools.stringSchema('g'), 'h'),
			tools.objectSchema({ a: tools.stringSchema('i') }, ['a'], 'j'),
			tools.oneOfSchema([tools.stringSchema('k'), tools.integerSchema('l')], 'm'),
			tools.summarizeCount(1, 'spell'),
			tools.summarizeCount(2, 'spell'),
			tools.toSpellPathRef('ops/deploy'),
			tools.toolSuccess('a', { b: 1 }),
			tools.toolNoOp('a', { b: 1 }),
			...[
				new grimoire.GrimoireConflictError('a'),
				new grimoire.GrimoireInvariantError('b'),
				new grimoire.GrimoireNotFoundError('c'),
				new grimoire.GrimoireStateError('d'),
				new grimoire.GrimoireValidationError('e'),
				new Error('f'),
				'g',
				null,
			].map((error) => attempt(() => tools.translateToolError(error))),
		].map((value) => value as unknown),
	'everything that is said': () => [
		tools.grimoireTools.map(({ handler: _, ...tool }) => tool),
		skills.grimoireSkills,
		soul.renderGrimoireSoulPromptFoundation(),
		grimoire.DEFAULTS,
		[0, 1, 2, 3, 5, 6, 9, 10, 99].map((rank) => [read.tier(rank), read.tierInfo(rank)]),
	],
	'tools in a row': (world) => {
		const { root, db } = filled(world);
		const call = (name: string, input: unknown) =>
			attempt(() =>
				tools.getGrimoireToolByName(name)?.handler({ root, db } as Loose, input as Loose),
			);
		return [
			call('search_grimoire', { query: 'deploy' }),
			call('inspect_grimoire_item', { path: 'ops/deploy' }),
			call('update_spell', { path: 'ops/deploy', replace: [{ old: 'Run it', with: 'Run' }] }),
			call('hone_spell', { paths: ['ops/deploy'], note_ids: [1, 99] }),
			call('manage_spell', { action: 'move', path: 'ops/deploy', target: 'web/ship' }),
			call('manage_draft', {
				action: 'submit',
				title: 'T',
				rationale: 'R',
				chapter: 'x',
				noteIds: [2],
			}),
			call('manage_draft', { action: 'approve', draftId: 1 }),
			call('run_catalogue', {}),
			...[
				'chapters',
				'health',
				'resonance',
				'notes',
				'drafts',
				'validation',
				'provenance',
				'index',
				'check',
				'x',
			].map((view) => call('review_grimoire', { view })),
			call('manage_spell', { action: 'delete', path: 'web/ship' }),
			call('inspect_grimoire_item', { path: 'web/ship' }),
		];
	},
};

/** As it would be sent to someone, without the folder it happened in. */
export function answer(name: string): unknown {
	const home = mkdtempSync(join(tmpdir(), 'grimoire-recorded-'));
	const root = join(home, 'root');
	const db = new DatabaseSync(':memory:');
	const clock = Date.now;
	const date = `${now / 1000} +0000`;
	const settings = {
		HOME: home,
		TZ: 'UTC',
		GIT_AUTHOR_DATE: date,
		GIT_COMMITTER_DATE: date,
		GIT_CONFIG_GLOBAL: undefined,
	};
	Date.now = () => now;
	try {
		return withEnv(settings, () => {
			init(root, db);
			const put = (path: string, text: string) => {
				mkdirSync(dirname(join(root, path)), { recursive: true });
				writeFileSync(join(root, path), text);
			};
			const result = cases[name]?.({ root, db, put }) ?? null;
			return JSON.parse(JSON.stringify(result).replaceAll(home, '<home>'));
		});
	} finally {
		Date.now = clock;
		db.close();
		rmSync(home, { recursive: true });
	}
}

if (process.argv[1] === fileURLToPath(import.meta.url))
	writeFileSync(
		fileURLToPath(new URL('./recorded_library.json', import.meta.url)),
		`${JSON.stringify(Object.fromEntries(Object.keys(cases).map((name) => [name, answer(name)])))}\n`,
	);
