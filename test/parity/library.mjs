// Calls every library function of two builds with the same random arguments and compares results,
// thrown errors, network requests, files, history and database.
//   node test/parity/library.mjs <candidate dist> <reference dist> [seed] [calls]
import { execFileSync } from 'node:child_process';
import {
	chmodSync,
	existsSync,
	mkdirSync,
	mkdtempSync,
	realpathSync,
	rmSync,
	symlinkSync,
	writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';
import { chapters, contentOf, names, words } from './content.mjs';
import { randomness } from './random.mjs';
import { countable, differences, state } from './state.mjs';
import { toolInputs } from './tool_inputs.mjs';
import { world } from './web.mjs';

const [candidate, reference, seed = '1', calls = '300'] = process.argv.slice(2);
const chance = randomness(seed);
const { random, below, pick, some } = chance;
const content = contentOf(chance);
const base = realpathSync(mkdtempSync(join(tmpdir(), 'grimoire-library-')));
const web = world();
globalThis.fetch = web.fetch;

const day = 86_400_000;
let clock = 1_780_000_000_000;
Date.now = () => clock;
const D = Date;
globalThis.Date = class extends D {
	constructor(...given) {
		super(...(given.length ? given : [clock]));
	}
};
globalThis.Date.now = () => clock;
const dated = () => {
	process.env.GIT_AUTHOR_DATE =
		process.env.GIT_COMMITTER_DATE = `${Math.floor(clock / 1000)} +0000`;
};
dated();

const sides = await Promise.all(
	[candidate, reference].map(async (directory, index) => {
		const api = await import(pathToFileURL(resolve(directory, 'index.js')));
		const home = join(base, index ? 'b' : 'a');
		const root = join(home, 'root');
		mkdirSync(root, { recursive: true });
		const file = join(home, 'grimoire.db');
		const db = new DatabaseSync(file);
		api.init(root, db);
		return { api, home, root, file, db };
	}),
);

const upstream = join(base, 'upstream');
const place = (path, text) => {
	mkdirSync(dirname(join(base, path)), { recursive: true });
	writeFileSync(join(base, path), text);
};
place('local/one/SKILL.md', content.plain('one'));
place('local/one/scripts/run.sh', 'echo');
place('local/two/SKILL.md', content.plain('two'));
place('local/bad/SKILL.md', '# none');
place('local/odd/SKILL.md', '---\nname: Odd Name\ndescription: x\nextra: 1\n---\nx');
place('local/deep/er/three/SKILL.md', content.plain('three'));
place('hollow/readme.md', 'x');
place('upstream/skills/cloned/SKILL.md', content.plain('cloned'));
const git = (...args) =>
	execFileSync('git', ['-C', upstream, '-c', 'user.name=u', '-c', 'user.email=u@x', ...args]);
git('init', '-q', '-b', 'main');
git('add', '.');
git('commit', '-q', '-m', 'one');

const one = (share) => random() < share;
const optional = (record) =>
	one(0.25)
		? undefined
		: Object.fromEntries(
				Object.entries(record).filter(([, value]) => value !== undefined || one(0.2)),
			);
const path = () =>
	one(0.92)
		? `${pick(chapters)}/${pick(names)}`
		: pick([
				'nope',
				'ops/',
				'/alpha',
				'a/b/c',
				'../x/y',
				'ops/Alpha',
				'.shelved/ops',
				'ops/alpha/',
				'',
				'öps/x',
				'.grimoire-git/x',
				'ops\\alpha',
				'.',
				'..',
				'ops/..',
			]);
const shelved = () => pick([path(), path(), '.shelved/ops/alpha', '.shelved/general/gamma']);
const skill = (name) => (one(0.7) ? content.plain(name) : content.spell(name));
const now = () =>
	pick([undefined, undefined, clock, clock + below(200) * day, clock - below(100) * day, 0]);
const id = () => (one(0.05) ? pick([0, -1, 99999]) : 1 + below(15));
const chapter = () => pick([undefined, undefined, ...chapters, one(0.1) ? 'Bad One' : 'web']);
const some_ = (make) => pick([undefined, [], [make()], [make(), make()]]);
const note = () => ({
	source: pick(['practice', 'failure', 'review', ' ', one(0.1) ? '' : 'x']),
	content: one(0.05) ? pick(['', '  ', '\ud800']) : content.phrase(10),
	...optional({
		sourceId: pick([undefined, 's1', '']),
		domain: pick([undefined, ...chapters, 'none', '']),
		now: now(),
	}),
});
const local = () =>
	pick(['one', 'two', 'bad', 'odd', 'missing', 'deep']).replace(/^/, `${base}/local/`);
const source = () =>
	pick([
		`${base}/local`,
		`${base}/local/one`,
		`${base}/hollow`,
		`${base}/missing`,
		'./nowhere',
		'octo/tools',
		'octo/many',
		'octo/none',
		'octo/gone',
		'https://github.com/octo/many/tree/HEAD/skills/first',
		'https://github.com/octo/many/tree/main/skills/second',
		'https://github.com/octo/tools/tree/garbage',
		'https://github.com/octo/many/tree/gone/x',
		'https://github.com/octo/many/tree/main/../..',
		'https://github.com/octo/many/tree/main/nope',
		'https://github.com/octo',
		'skhub:tools',
		'skhub:pinned',
		'skhub:empty',
		'skhub:nope',
		`file://${upstream}`,
		`file://${base}/nothing.git`,
		'octo/tools.git/x',
		'-x/y',
		'',
	]);
const frontmatter = () => ({
	name: pick([...names, 'a: b', '', '007', 'true', '#x', "it's"]),
	description: pick([
		content.phrase(),
		content.phrase(),
		'multi\nline',
		' lead',
		'x: y',
		'"q"',
		'ends ',
		'- x',
		'😀',
		'null',
		'\\',
		'tab\tx',
	]),
	...optional({
		license: pick([undefined, 'MIT', '']),
		compatibility: pick([undefined, 'node >= 24', '1.0']),
		allowedTools: pick([undefined, 'Bash Read', '']),
		disableModelInvocation: pick([undefined, true, false]),
		metadata: pick([
			undefined,
			{},
			{ author: 'x', version: '1.0' },
			{ 'a b': 'c: d', 2: 'y', 1: '' },
		]),
	}),
});
const provenance = () => ({
	spellPath: path(),
	sourceType: pick(['github', 'local', 'agentskillhub', one(0.1) ? 'bad' : 'github']),
	...optional({
		sourceUrl: pick([undefined, `${base}/local/one`, 'https://github.com/octo/tools', 'x']),
		sourceRepo: pick([undefined, 'octo/tools', 'octo/many']),
		sourcePath: pick([undefined, 'skills/first', '']),
		sourceCommit: pick([undefined, 'abc']),
		sourceVersion: pick([undefined, '1']),
	}),
});
const share = () => pick([0, 0.1, 0.3, 0.5, 1, undefined]);
const number = () => pick([0, 1, 5, 60, 90, 2.5, -1, Number.NaN, 1e9]);
const counts = () => new Map(some(4, () => [pick(chapters), below(9)]));
const markdown = () =>
	one(0.9)
		? content.spell()
		: pick(['', '\n', '---\n\n---\n', '---\r\nname: x\r\ndescription: y\r\n---\r\nz\r\n']);
const yaml = () => {
	const text = markdown();
	return pick([
		text.split('---')[1] ?? text,
		text,
		'a:\n  b: c\n  d:\n',
		'a: |2\n    x\n',
		'"a": b',
		'a: >-\n\n  x\n  y\n\n  z',
		'a: "\\n\\t\\u00e9\\x"',
		'__proto__: x',
	]);
};

// A leading `root`, `db` or `git` names what every side fills in with its own.
const io = {
	'spells.inscribe': () => [
		'root',
		pick(['db', 'db', undefined]),
		((name) => ({
			name,
			content: skill(name),
			...optional({ chapter: chapter(), strict: one(0.2), force: one(0.3), now: now() }),
		}))(one(0.95) ? pick(names) : pick(['Bad', '', '../x', 'a--b'])),
	],
	'spells.updateSpell': () => {
		const at = path();
		return ['root', at, skill(at.split('/')[1] ?? 'x'), optional({ strict: one(0.2) })];
	},
	'spells.deleteSpell': () => ['root', path(), pick(['db', undefined])],
	'spells.moveSpell': () => [
		'root',
		path(),
		path(),
		pick(['db', undefined]),
		optional({ force: one(0.4) }),
	],
	'spells.shelve': () => ['root', path(), pick(['db', undefined])],
	'spells.unshelve': () => [
		'root',
		shelved(),
		pick(['db', undefined]),
		optional({ force: one(0.4) }),
	],
	'spells.getSpell': () => ['root', shelved(), pick(['db', undefined])],
	'spells.getContent': () => ['root', path(), pick(['db', undefined])],
	'spells.renderContent': () => [
		'root',
		path(),
		pick(['db', undefined]),
		optional({ contextId: pick([undefined, 'c', 7, '']) }),
	],
	'spells.listSpells': () => [
		'root',
		optional({ chapters: some_(() => pick([...chapters, 'none'])) }),
	],
	'spells.listChapters': () => ['root'],
	'spells.repair': () => ['root', path()],
	'spells.repairAll': () => ['root'],
	'git.seal': () => [
		'git',
		pick(['db', 'db', undefined]),
		some_(path),
		pick([undefined, 'Improve', '', 'a\nb', '-m', 'COMMIT:x']),
	],
	'git.rollback': () => ['git', path(), pick(['HEAD', 'HEAD~1', 'HEAD~2', 'nope', '--all', ''])],
	'git.rank': () => ['git', path()],
	'git.allRanks': () => ['git'],
	'git.diff': () => ['git', path()],
	'git.history': () => ['git', pick([undefined, path()])],
	'git.pendingChanges': () => ['git', pick([undefined, path()])],
	'git.isGitAvailable': () => [],
	'indexing.buildIndex': () => ['root', optional({ chapters: some_(() => pick(chapters)) })],
	'validation.validate': () => ['root', shelved(), optional({ strict: one(0.5) })],
	'validation.validateAll': () => ['root', optional({ strict: one(0.5) })],
	'catalogue.catalogue': () => [
		'root',
		'db',
		optional({
			now: now(),
			staleDays: pick([undefined, 1, 30]),
			dormantDays: pick([undefined, 1]),
			oversizeLines: pick([undefined, 5]),
			routingThreshold: share(),
			clusteringThreshold: share(),
			resonanceHalfLife: pick([undefined, 1, 7]),
		}),
	],
	'scouting.adoptSpell': () => [
		'root',
		pick(['db', 'db', undefined]),
		local(),
		optional({
			chapter: chapter(),
			strict: one(0.2),
			now: now(),
			provenance: pick([undefined, provenance()]),
		}),
	],
	'scouting.adoptSpells': () => [
		'root',
		pick(['db', undefined]),
		some(3, local),
		optional({ chapter: chapter(), strict: one(0.2) }),
	],
	'scouting.scout': () => [
		'root',
		'db',
		source(),
		optional({
			chapter: chapter(),
			strict: one(0.2),
			filter: pick([undefined, ({ name }) => name !== 'first']),
		}),
	],
	'scouting.fetchSkills': () => [source(), optional({ strict: one(0.3) })],
	'scouting.checkUpdates': () => ['root', 'db'],
	'scouting.applyUpdate': () => [
		'root',
		'db',
		pick([path(), 'general/first', 'general/tools', 'general/one']),
		optional({ strict: one(0.2) }),
	],
};
const state_ = {
	'notes.dropNote': () => ['db', note()],
	'notes.dropNotes': () => ['db', some(3, note)],
	'notes.distill': () => ['db', id(), path()],
	'notes.enforceNoteCap': () => ['db', pick([0, 1, 5, 50, -1])],
	'notes.expireNotes': () => ['db', pick([0, day, 90 * day]), now()],
	'notes.listNotes': () => [
		'db',
		optional({
			domain: pick([undefined, 'ops']),
			status: pick([undefined, 'pending', 'expired', 'distilled']),
			limit: pick([undefined, 0, 1, 5, -1]),
			offset: pick([undefined, 0, 2]),
		}),
	],
	'notes.pendingNotes': () => ['db', pick([undefined, 'ops', ''])],
	'notes.noteCounts': () => ['db'],
	'notes.pendingNoteCount': () => ['db'],
	'drafts.submitDraft': () => [
		'db',
		{
			title: pick([content.phrase(), '', ' ']),
			rationale: pick([content.phrase(), '']),
			noteIds: some(3, id),
			chapter: chapter() ?? 'ops',
			...optional({ now: now() }),
		},
	],
	'drafts.approveDraft': () => ['db', id()],
	'drafts.dismissDraft': () => ['db', id()],
	'drafts.pendingDrafts': () => ['db'],
	'events.logEvent': () => [
		'db',
		{
			spell: path(),
			event: pick(['read', 'read', 'seal', 'hone', one(0.1) ? 'bad' : 'read']),
			...optional({ contextId: pick([undefined, 's', 4, 0, '']), now: now() }),
		},
	],
	'events.eventsSince': () => ['db', clock - below(20) * day],
	'events.resonance': () => [
		'db',
		path(),
		optional({ now: now(), resonanceHalfLife: pick([undefined, 1, 30]) }),
	],
	'events.allResonance': () => [
		'db',
		optional({ now: now(), resonanceHalfLife: pick([undefined, 1, 30]) }),
	],
	'provenance.recordProvenance': () => ['db', provenance()],
	'provenance.updateProvenance': () => ['db', provenance()],
	'provenance.deleteProvenance': () => ['db', path()],
	'provenance.getProvenance': () => ['db', path()],
	'provenance.allProvenance': () => ['db'],
	'health.readCatalogue': () => ['db'],
	'health.catalogueReadiness': () => ['db'],
	'health.saveCatalogue': () => [
		'db',
		{
			computedAt: new Date().toISOString(),
			totalSpells: 2,
			chapterDistribution: { b: 1, 2: 1, 1: 3 },
			rankDistribution: {},
			staleSpells: ['a/b'],
			dormantSpells: [],
			oversizedSpells: [],
			pendingNotes: 1,
			notesRouted: 0,
			orphanClusters: [{ noteIds: [1], memberCount: 1, sourceCount: 1, suggestedTerms: ['x'] }],
			draftsQueued: 0,
			chapterBalance: { ops: 0.5 },
			spellHealth: { 'a/b': 1 / 3 },
			sealVelocity: {},
		},
	],
	'catalogue.routeNotes': () => ['db', new Map(some(4, () => [path(), content.phrase()])), share()],
	'catalogue.clusterOrphans': () => ['db', share()],
	'registry.upsertIndexEntry': () => [
		'db',
		{
			source: pick(['github', 'agentskillhub']),
			slug: pick(['a', 'b', 'c/d']),
			name: content.phrase(2),
			...optional({
				description: content.phrase(),
				adoptionCount: pick([undefined, 0, 5]),
				sourceRepo: 'o/r',
				sourcePath: 'p',
				fetchUrl: 'https://x.test',
			}),
		},
	],
	'registry.searchIndex': () => ['db', pick([...words, '', '%', '_', 'FIRST', 'octo'])],
	'registry.refreshIndex': () => [
		'db',
		optional({ searchTerms: pick([undefined, [], ['x'], ['down', 'y']]) }),
	],
	'registry.searchSkills': () => [
		pick([
			'deploy',
			'',
			' ',
			'wrapped',
			'skills x',
			'data',
			'nothing',
			'down',
			'secret',
			'empty ä&b',
		]),
		optional({
			limit: pick([undefined, 0, 2, 100]),
			sources: pick([undefined, ['github'], ['agentskillhub'], []]),
			onWarning: 'warn',
		}),
	],
	'registry.analyzeRepo': () => [pick(['octo/tools', '', 'fail'])],
};
const pure = {
	'spec.countBodyLines': () => [pick([markdown(), content.body()])],
	'spec.parseSkillMd': () => [markdown()],
	'spec.parseFrontmatterYaml': () => [yaml()],
	'spec.normalizeFrontmatter': () => [
		pick([
			frontmatter(),
			{
				name: 1,
				description: null,
				'allowed-tools': ['a', 'b'],
				'disable-model-invocation': 'true',
				metadata: { a: 1, b: true },
			},
			{ name: 'x', metadata: 'y', license: 3 },
			{},
		]),
	],
	'spec.serializeSkillMd': () => [frontmatter(), content.body()],
	'spec.validateSkillMd': () => [markdown(), optional({ strict: one(0.5) })],
	'validation.checkTierRequirements': () => [
		content.body(40),
		pick(['Uncheckpointed', 'Apprentice', 'Journeyman', 'Expert', 'Master']),
	],
	'git.tier': () => [pick([0, 1, 2, 5, 10, 13, 25, 26, 100, -1])],
	'git.tierInfo': () => [below(60)],
	'notes.normalizeNoteContent': () => [
		pick([content.phrase(), '  A  b\n C ', 'ẞß İ', '\u00a0x\ufeff']),
	],
	'catalogue.computeStaleness': () => [
		clock - below(200) * day,
		pick([null, clock - below(200) * day]),
		clock,
		number(),
		number(),
	],
	'catalogue.computeSpellHealth': () => [random(), random() * 3, random() * 9],
	'catalogue.computeSealVelocity': () => [some(6, () => clock - below(120) * day), clock],
	'catalogue.computeChapterBalance': () => [counts(), counts()],
	'indexing.formatIndex': () => [
		some(4, () => ({
			path: path(),
			chapter: pick(chapters),
			name: pick(names),
			tier: 'Apprentice',
			rank: 1,
			description: content.phrase(),
		})),
	],
	'scouting.resolveSource': () => [
		pick([
			source(),
			'https://github.com/a/b.git',
			'https://github.com/a/b/tree/x%2Fy/c%20d',
			'git@x:y.git',
			'https://x.test/y',
			'https://github.com/%zz/b',
			'a/b:c',
			'https://github.com/a/b/blob/main/x',
			'skhub:',
			'https://github.com/a/b/tree/main/',
			'https://github.com//a//b?x#y',
		]),
	],
	'provenance.mapProvenanceRow': () => [
		{
			spell_path: 'a/b',
			source_type: 'local',
			source_url: null,
			source_repo: null,
			source_path: 'x',
			source_commit: null,
			source_version: null,
			imported_at: 'x',
			updated_at: null,
		},
	],
	'drafts.mapDraftRow': () => [
		{
			id: 1,
			title: 't',
			rationale: 'r',
			note_ids: pick(['[1,2]', '[]']),
			chapter: 'c',
			status: 'pending',
			created_at: 5,
		},
	],
	'events.mapEventRow': () => [{ id: 1, spell: 'a', event: 'read', context_id: null, ts: 4 }],
	'notes.mapNoteRow': () => [
		{
			id: 1,
			source: 'a',
			source_id: null,
			content: 'c',
			domain: 'd',
			status: 'pending',
			distilled_by: null,
			created_at: 4n,
		},
	],
	'skills.getGrimoireSkillByName': () => [pick(['hone-spell-from-evidence', 'x'])],
	'soul.renderGrimoireSoulPromptFoundation': () =>
		pick([
			[],
			[
				{
					slug: 's',
					name: 'N',
					description: 'd',
					essence: 'e',
					traits: [{ principle: 'p', provenance: 'q' }],
				},
			],
		]),
	resolveNow: () => [pick([undefined, 5])],
	isGrimoireError: () => [pick([null, new Error('x'), 'x', {}])],
};
const helpers = {
	stringSchema: () => ['d'],
	numberSchema: () => ['d'],
	integerSchema: () => ['d'],
	booleanSchema: () => ['d'],
	arraySchema: () => [{ type: 'string' }, 'd'],
	objectSchema: () => [{ a: { type: 'string' } }, pick([undefined, ['a']]), pick([undefined, 'd'])],
	enumSchema: () => ['d', ['a', 'b']],
	literalSchema: () => ['a', 'd'],
	oneOfSchema: () => [[{ type: 'string' }], 'd'],
	toolWarning: () => ['c', 'm'],
	toolSuccess: () => [
		's',
		{ a: 1 },
		optional({
			next: pick([undefined, [], [{ kind: 'x' }]]),
			warnings: pick([[], [{ code: 'c' }]]),
			entities: pick([undefined, [{ id: 1 }]]),
		}),
	],
	toolNoOp: () => ['s', pick([null, { a: 1 }]), optional({ next: [{ kind: 'x' }] })],
	toolNeedsClarification: () => ['ambiguous_action', 'q?', ['a'], optional({ entities: [] })],
	toolFailure: () => [
		'domain',
		'not_found',
		's',
		'm',
		optional({ next: [], recovery: 'r', details: { a: 1 } }),
	],
	inspectSpellNext: () => ['a/b'],
	honeNext: () => ['a/b'],
	catalogueNext: () => [],
	manageSpellNext: () => ['shelve', 'a/b'],
	reviewViewNext: () => ['health', 'm'],
	retryNext: () => ['m', pick([undefined, { a: 1 }])],
	searchNext: () => ['q'],
	useToolNext: () => ['t', 'm', pick([undefined, { a: 1 }])],
	askUserNext: () => ['q'],
	toDraftRef: () => [{ id: 1, title: 't' }],
	toIndexEntryRef: () => [{ path: 'a/b', name: 'b', rank: 1, tier: 'Apprentice' }],
	toNoteRef: () => [{ id: 1, content: content.phrase(30) }],
	toProvenanceRef: () => [{ spellPath: 'a/b' }],
	toSpellPathRef: () => ['a/b'],
	toSpellRef: () => [{ path: 'a/b', name: 'b', rank: 1, tier: 'Apprentice' }],
	summarizeCount: () => [below(3), 'entry', pick([undefined, 'entries'])],
	summarizeSpellAction: () => ['Sealed', 'a/b'],
	getGrimoireToolByName: () => [pick(['nope', 'constructor'])],
	translateToolError: () => [
		pick(['text', null, undefined, new TypeError('type'), { a: 1 }]),
		optional({ summary: 'sum', next: [] }),
	],
};
const tool = toolInputs(chance, { source, now });
// Known differences that are repairs of 0.7.4; see CHANGELOG.
const repaired = (name, args) =>
	(name === 'tools.handler' && args[0] === 'manage_spell' && args[1].action in Object.prototype) ||
	(name === 'spells.moveSpell' && (args[1] === args[2] || args[1] === '' || args[2] === ''));

// 0.7.4 cannot seal a spell whose removal is already staged, see CHANGELOG. Once the removal is only
// in the folder, which is what it can seal, it must come to the same commit as the new build.
const blocked = /add -A -- (.+?)\\n.*?fatal: pathspec '.+?' did not match any files/;
const unblock = (side, result) => {
	const paths = blocked.exec(plain(result))?.[1].split(' ');
	if (!paths) return false;
	const git = ['--git-dir', join(side.root, '.grimoire-git'), '--work-tree', side.root];
	const run = (...args) =>
		execFileSync('git', [...git, ...args], { cwd: side.root, encoding: 'utf8' });
	const gone = run(
		'diff',
		'--cached',
		'--no-renames',
		'--diff-filter=D',
		'--name-only',
		'--',
		...paths,
	);
	if (!gone) return false;
	run('reset', '-q', '--', ...gone.trim().split('\n'));
	return true;
};

const scrub = (text, side) =>
	countable(text)
		.replaceAll(side.home, '<home>')
		.replace(/grimoire-(scout|tar|clone)-\w+/g, '<staging>')
		// The built-in reader of archives has a shorter word for what `tar` had to say.
		.replace(/Command failed: tar xzf .*?archive format\\n/, 'The archive is damaged');
const plain = (value) =>
	JSON.stringify(value, (_, item) =>
		typeof item === 'bigint'
			? `${item}n`
			: typeof item === 'function'
				? '<function>'
				: item === undefined
					? '<undefined>'
					: item instanceof Map
						? [...item]
						: Number.isNaN(item)
							? 'NaN'
							: item,
	) ?? '<undefined>';
async function run(side, name, given) {
	const warnings = [];
	const fill = { root: side.root, db: side.db, git: { root: side.root } };
	const args = given.map((value) =>
		value === 'root' || value === 'db' || value === 'git'
			? fill[value]
			: value?.onWarning
				? { ...value, onWarning: (warning) => warnings.push(warning) }
				: value,
	);
	web.requests.length = 0;
	try {
		let value;
		if (name === 'tools.handler')
			value = side.api.tools
				.getGrimoireToolByName(args[0])
				.handler({ root: side.root, db: side.db }, args[1]);
		else value = name.split('.').reduce((at, key) => at[key], side.api)(...args);
		const waits = value instanceof Promise;
		value = await value;
		if (typeof value?.cleanup === 'function') {
			const skills = value.skills.map((skill) => ({
				...skill,
				exists: existsSync(skill.localPath),
			}));
			value.cleanup();
			value = { ...value, skills, gone: value.skills.map((skill) => existsSync(skill.localPath)) };
		}
		return { waits, value, warnings, requests: [...web.requests] };
	} catch (error) {
		return {
			error: String(error),
			class: side.api.isGrimoireError(error)
				? error.name
				: error?.constructor === TypeError
					? 'TypeError'
					: 'Error',
			code: error?.code,
			domain: side.api.isGrimoireError(error),
			real: error instanceof Error,
			warnings,
			requests: [...web.requests],
		};
	}
}

const meddle = () => {
	const at = `${pick(chapters)}/${pick(names)}`;
	const file = pick([
		'SKILL.md',
		'SKILL.md',
		'references/a.md',
		'scripts/run.sh',
		'assets/ä ö.txt',
		'notes.txt',
	]);
	const change = pick(['write', 'write', 'remove', 'remove file', 'link', 'mode', 'foreign']);
	const text = skill(at.split('/')[1]);
	for (const { root } of sides) {
		const target = join(root, at, file);
		if (!existsSync(join(root, at))) continue;
		if (change === 'remove') {
			rmSync(join(root, at), { recursive: true });
			continue;
		}
		if (change === 'mode') {
			if (existsSync(target)) chmodSync(target, 0o755);
			continue;
		}
		rmSync(target, { recursive: true, force: true });
		mkdirSync(dirname(target), { recursive: true });
		if (change === 'link') symlinkSync(join(base, 'hollow/readme.md'), target);
		else if (change === 'write') writeFileSync(target, text);
		else if (change === 'foreign') {
			const date = `${Math.floor(clock / 1000)} +0000`;
			const git = (...args) =>
				execFileSync(
					'git',
					[
						'--git-dir',
						join(root, '.grimoire-git'),
						'--work-tree',
						root,
						'-c',
						'user.name=u',
						'-c',
						'user.email=u@x',
						...args,
					],
					{
						cwd: root,
						env: { ...process.env, GIT_AUTHOR_DATE: date, GIT_COMMITTER_DATE: date },
						stdio: 'pipe',
					},
				);
			writeFileSync(join(root, at, 'foreign.txt'), text);
			git('add', '-A', '--', at);
			git('commit', '-q', '--allow-empty', '-m', 'By hand');
		}
	}
	return `${change} ${at}/${file}`;
};

let failed = 0;
let raised = 0;
let repeated = 0;
const seen = new Map();
const log = [];
const compare = (label, [next, before]) => {
	const [a, b] = [scrub(plain(next), sides[0]), scrub(plain(before), sides[1])];
	if (
		a === b &&
		(a.includes('<function>') ||
			a.includes('<home>') ||
			a.includes('<staging>') ||
			plain(before) !== b ||
			isDeepStrictEqual(next, before))
	)
		return;
	if (++failed > 12) return;
	const at = Math.max(0, [...a].findIndex((c, i) => c !== b[i]) - 100);
	console.log(`✗ ${label}\n  new: ${a.slice(at, at + 500)}\n  old: ${b.slice(at, at + 500)}`);
};
const group = (record, weight) =>
	Array.from({ length: weight }, () => Object.entries(record)).flat();
const plans = [
	...group(io, 3),
	...group(state_, 1),
	...group(pure, 1),
	...Object.entries(helpers)
		.filter(() => true)
		.map(([name, make]) => [`tools.${name}`, make]),
	...Array.from({ length: 3 }, () => Object.entries(tool))
		.flat()
		.map(([name, make]) => ['tools.handler', () => [name, make()]]),
	...Array.from({ length: 12 }, () => ['spells.inscribe', io['spells.inscribe']]),
	...Array.from({ length: 10 }, () => ['git.seal', io['git.seal']]),
];
let known = '';
for (let call = 0; call < Number(calls); call++) {
	if (one(0.12) && call > 5) log.push(meddle());
	if (one(0.04)) web.advance();
	const [name, make] = call < 5 ? ['spells.inscribe', io['spells.inscribe']] : pick(plans);
	const args = make();
	if (repaired(name, args)) continue;
	clock += below(day / 3);
	dated();
	const results = [];
	for (const side of sides) results.push(await run(side, name, args));
	if (!blocked.test(plain(results[0])) && unblock(sides[1], results[1])) {
		results[1] = await run(sides[1], name, args);
		repeated++;
	}
	const label = `${name}(${plain(args)})`;
	log.push(label.slice(0, 300));
	if (results[1].error) raised++;
	const count = seen.get(name) ?? [0, 0];
	count[results[1].error ? 1 : 0]++;
	seen.set(name, count);
	compare(label, results);
	if (call % 10 === 9 || call === Number(calls) - 1 || process.env.EACH) {
		const [a, b] = sides.map((side) => {
			const all = state(side.root, side.file);
			return Object.fromEntries(
				Object.entries(all).map(([part, lines]) => [part, lines.map((line) => scrub(line, side))]),
			);
		});
		const found = differences(a, b).join('\n');
		if (found && found !== known) {
			failed++;
			if (failed < 12)
				console.log(
					`✗ state after ${log.slice(process.env.EACH ? -3 : -12).join('\n    ')}: ${found}`,
				);
		}
		known = found;
	}
}
const shape = (value, path = '') =>
	typeof value === 'function'
		? [`${path}(${/^class /.test(String(value)) ? 'class' : value.length})`]
		: value && typeof value === 'object'
			? Object.keys(value)
					.sort()
					.flatMap((key) => shape(value[key], `${path}.${key}`))
			: [`${path}=${JSON.stringify(value)}`];
if (seed === '1') {
	const [a, b] = sides.map(({ api }) => shape({ ...api }));
	for (const line of new Set([...a, ...b]))
		if (!a.includes(line) || !b.includes(line))
			console.log(`${a.includes(line) ? 'new' : 'old'} export ${line.slice(0, 200)}`);
}
if (process.env.COUNTS)
	console.log(
		[...seen]
			.sort()
			.map(([name, [fine, thrown]]) => `${name} ${fine}/${thrown}`)
			.join('\n'),
	);
for (const { db } of sides) db.close();
if (process.env.KEEP) console.log(base);
else rmSync(base, { recursive: true });
const again = repeated ? `, ${repeated} unblocked` : '';
console.log(`seed ${seed}: ${calls} calls (${raised} raised${again}), ${failed} differences`);
process.exitCode = failed ? 1 : 0;
