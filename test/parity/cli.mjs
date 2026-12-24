// Runs the same sessions against two CLIs and reports every difference in output, exit code, files,
// history and database. A native candidate reads the shared clock through a library that
// `dune build @clock` makes and FROZEN_CLOCK=_build/default/test/frozen_clock.so names.
// Usage: node test/parity/cli.mjs <candidate> <reference.js> [seed] [commands | fixed]
import { spawnSync } from 'node:child_process';
import {
	chmodSync,
	cpSync,
	existsSync,
	mkdirSync,
	mkdtempSync,
	realpathSync,
	rmSync,
	symlinkSync,
	writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { chapters, contentOf, names, words } from './content.mjs';
import { deadProxy } from './offline.mjs';
import { randomness } from './random.mjs';
import { countable, differences, state } from './state.mjs';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const [seed = '1', commands = '30'] = process.argv.slice(4);
const root = realpathSync(mkdtempSync(join(tmpdir(), 'grimoire-parity-')));
const chance = randomness(seed);
const { random, pick, maybe, some, below } = chance;
const content = contentOf(chance);

// Both processes see the same clock, which advances by a few hours per command.
let clock = 1_780_000_000_000;
const frozen = new URL('./frozen_clock.mjs', import.meta.url).pathname;
const offline = new URL('./offline.mjs', import.meta.url).pathname;
const command = (file) =>
	file.endsWith('.js')
		? [process.execPath, ['--import', frozen, '--import', offline, file]]
		: [file, []];
function run(file, name, args, input, env) {
	const cwd = join(root, name);
	const [bin, prefix] = command(file);
	const date = `${Math.floor(clock / 1000)} +0000`;
	const result = spawnSync(bin, [...prefix, ...args], {
		cwd,
		input: input ?? '',
		encoding: 'utf8',
		env: {
			PATH: process.env.PATH,
			HOME: cwd,
			TZ: 'Europe/Berlin',
			GRIMOIRE_TEST_NOW: String(clock),
			GIT_AUTHOR_DATE: date,
			GIT_COMMITTER_DATE: date,
			HTTPS_PROXY: deadProxy,
			DYLD_INSERT_LIBRARIES: file.endsWith('.js') ? '' : (process.env.FROZEN_CLOCK ?? ''),
			LD_PRELOAD: file.endsWith('.js') ? '' : (process.env.FROZEN_CLOCK ?? ''),
			...env,
		},
	});
	return { stdout: result.stdout, stderr: result.stderr, status: result.status ?? result.signal };
}
// Only paths and the build variant may differ.
const scrub = (text, name) =>
	countable(text)
		.replaceAll(join(root, name), '<cwd>')
		.replace(/\((npm|binary, [a-z0-9-]+|library)\)/g, '(<variant>)')
		.replace(/"variant":"\w+"/g, '<variant>');

const path = () =>
	random() < 0.9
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
				'.grimoire-git/objects',
			]);
const output = () => pick([[], [], ['--json'], ['--compact'], ['-q'], ['--json', '--compact']]);
const steps = [
	() => {
		const name = pick(names);
		return [
			'spell',
			'inscribe',
			name,
			'--content',
			random() < 0.7 ? content.plain(name) : content.spell(name),
			...maybe(0.7, '--chapter', pick(chapters)),
			...maybe(0.15, '--force'),
			...maybe(0.15, '--strict'),
			...maybe(0.2, '--verbose'),
		];
	},
	() => {
		const at = path();
		return [
			'spell',
			'update',
			at,
			'--content',
			random() < 0.7 ? content.plain(at.split('/')[1] ?? 'x') : content.spell(at.split('/')[1]),
			...maybe(0.15, '--strict'),
			...maybe(0.2, '--verbose'),
		];
	},
	() => [
		'spell',
		'update',
		path(),
		...maybe(0.6, '--replace', pick(words), '--with', content.phrase(2)),
		...maybe(0.3, '--replace', 'description', '--with', 'description'),
		...maybe(
			0.5,
			'--append-section',
			pick(['Notes', 'Workflow', '', 'a\nb']),
			'--body',
			content.body(3),
		),
	],
	() => [
		'spell',
		'hone',
		...some(2, path),
		...maybe(0.3, '--all'),
		...maybe(0.3, '--message', pick(['Improve', 'x\ny', '', 'COMMIT:1', '-m', 'Ünï'])),
		...maybe(0.3, '--note-ids', String(1 + below(9))),
		...maybe(0.1, '--note_ids', '2', '--note-ids', '3'),
	],
	() => ['spell', 'hone', '--all'],
	() => [
		'spell',
		pick(['shelve', 'unshelve', 'delete', 'repair']),
		path(),
		...maybe(0.3, '--force'),
	],
	() => ['spell', 'move', path(), path(), ...maybe(0.3, '--force')],
	() => ['spell', 'repair-all'],
	() => [
		'spell',
		'rollback',
		path(),
		pick(['HEAD', 'HEAD~1', 'HEAD~2', 'deadbeef', '-x', '', 'HEAD~3', 'main']),
	],
	() => ['inspect', path(), ...maybe(0.2, '--strict')],
	() => ['inspect', path(), ...maybe(0.2, '--strict')],
	() => ['search', content.phrase(2), ...maybe(0.2, '--chapters', pick(chapters))],
	() => ['search', pick(['deplyo', 'chekcsum', '***', 'reviews', 'x', 'constructor'])],
	() => [
		'review',
		pick([
			'check',
			'chapters',
			'health',
			'resonance',
			'notes',
			'drafts',
			'validation',
			'provenance',
			'index',
		]),
		...maybe(0.2, '--limit', pick(['0', '1', '2', '-1'])),
		...maybe(0.2, '--now', pick(['2027-01-01', '1790000000000', 'bad', '-5'])),
		...maybe(0.1, '--strict'),
		...maybe(0.2, '--format', 'prompt'),
	],
	() => [
		'note',
		'drop',
		content.phrase(),
		'--source',
		pick(['practice', 'failure', ' ']),
		...maybe(0.6, '--domain', pick([...chapters, 'none'])),
	],
	() => ['note', 'drop', content.phrase(), '--source', pick(['practice', 'failure'])],
	() => [
		'draft',
		'submit',
		content.phrase(3),
		'--rationale',
		content.phrase(3),
		...some(2, () => ['--note-ids', String(1 + below(12))]).flat(),
		'--chapter',
		pick(['ops', 'new', 'Bad One', '']),
	],
	() => ['draft', pick(['approve', 'dismiss']), String(1 + below(5))],
	() => [
		'catalogue',
		'run',
		...maybe(0.4, '--now', pick(['2026-06-01', '2027-03-01', '1780100000000', '2020-01-01'])),
	],
	() => [
		'scout',
		'adopt',
		pick(['./skills', './skills/one', './missing', './skills/bad', './empty']),
		...maybe(0.5, '--chapter', pick(chapters)),
		...maybe(0.2, '--strict'),
	],
	() => ['scout', 'check-updates'],
	() => ['scout', 'apply-update', path()],
	() => ['check', ...maybe(0.2, '--now', '2027-01-01')],
];

/** Changes both trees behind the back of the CLI. */
const meddle = () => {
	const at = join(`${pick(chapters)}/${pick(names)}`);
	const text = content.spell();
	const file = pick([
		'SKILL.md',
		'SKILL.md',
		'references/a.md',
		'scripts/run.sh',
		'assets/ä ö.txt',
		'notes.txt',
		'references/deep/x.md',
	]);
	const change = pick([
		'write',
		'write',
		'write',
		'remove',
		'remove file',
		'link',
		'mode',
		'folder',
		'plain',
	]);
	const plain = content.plain(at.split('/')[1]);
	for (const name of ['a', 'b']) {
		const base = join(root, name, '.ghostpaw/grimoire');
		const target = join(base, at, file);
		if (!existsSync(base)) continue;
		if (change === 'remove') rmSync(join(base, at), { recursive: true, force: true });
		else if (change === 'remove file') rmSync(target, { recursive: true, force: true });
		else {
			if (!existsSync(join(base, at)) && change === 'mode') continue;
			mkdirSync(join(target, '..'), { recursive: true });
			if (change === 'mode') {
				if (existsSync(target)) chmodSync(target, 0o755);
				continue;
			}
			// Never through a link that an earlier change left there.
			rmSync(target, { recursive: true, force: true });
			if (change === 'link') symlinkSync(join(root, 'outside.txt'), target);
			else if (change === 'folder') mkdirSync(join(base, at, 'empty'), { recursive: true });
			else writeFileSync(target, change === 'plain' && file === 'SKILL.md' ? plain : text);
		}
	}
	return `${change} ${at}/${file}`;
};

let total = 0;
let failures = 0;
const statuses = {};
const log = [];
function report(title, left, right) {
	failures++;
	if (failures > 25) return;
	const l = String(left).split('\n');
	const r = String(right).split('\n');
	const at = Math.max(
		0,
		l.findIndex((line, index) => line !== r[index]),
	);
	console.log(
		`✗ ${title}\n  new: ${JSON.stringify((l[at] ?? '<missing>').slice(0, 600))}\n  old: ${JSON.stringify((r[at] ?? '<missing>').slice(0, 600))}`,
	);
}
function compare(args, input, env) {
	const a = run(candidate, 'a', args, input, env);
	const b = run(reference, 'b', args, input, env);
	statuses[b.status] = (statuses[b.status] ?? 0) + 1;
	total++;
	clock += Math.floor(random() * 4e7);
	log.push(JSON.stringify(args));
	const title = `${JSON.stringify(args)}${input ? ` < ${JSON.stringify(input)}` : ''}`;
	for (const key of ['stdout', 'stderr', 'status']) {
		const [left, right] = [a[key], b[key]].map((value, index) =>
			typeof value === 'string' ? scrub(value, index ? 'b' : 'a') : value,
		);
		if (left === right) continue;
		report(`${title} [${key}]`, left, right);
		return;
	}
}
let known = '';
function compareStates(title) {
	const [a, b] = ['a', 'b'].map((name) =>
		state(join(root, name, '.ghostpaw/grimoire'), join(root, name, '.ghostpaw/grimoire.db')),
	);
	const found = differences(
		Object.fromEntries(
			Object.entries(a).map(([part, lines]) => [part, lines.map((line) => scrub(line, 'a'))]),
		),
		Object.fromEntries(
			Object.entries(b).map(([part, lines]) => [part, lines.map((line) => scrub(line, 'b'))]),
		),
	).join('\n');
	if (found !== known && found) {
		failures++;
		console.log(`✗ state after ${title}: ${found}`);
	}
	known = found;
}

writeFileSync(join(root, 'outside.txt'), 'outside');
const fixture = join(root, 'fixture');
mkdirSync(fixture);
const file = (at, text) => {
	mkdirSync(join(fixture, at, '..'), { recursive: true });
	writeFileSync(join(fixture, at), text);
};
file('SKILL.md', '---\nname: from-file\ndescription: From a file\n---\nBody\n');
file('skills/one/SKILL.md', '---\nname: one\ndescription: First skill\n---\n# One\n');
file('skills/one/scripts/run.sh', 'echo one\n');
file(
	'skills/two/SKILL.md',
	'---\nname: two\ndescription: Second skill\nlicense: MIT\n---\n# Two\n',
);
file('skills/bad/SKILL.md', '# No frontmatter\n');
file('skills/odd/SKILL.md', '---\nname: Odd Name\ndescription: Odd\nextra: 1\n---\n# Odd\n');
file('skills/nested/deep/three/SKILL.md', '---\nname: three\ndescription: Deep\n---\n# Three\n');
file('empty/readme.txt', 'nothing');
for (const name of ['a', 'b']) cpSync(fixture, join(root, name), { recursive: true });

const fixed = (await import('./cli_fixed.mjs')).default;
if (commands === 'fixed') {
	for (const [args, input, env] of fixed) {
		compare(args, input, env);
		compareStates(JSON.stringify(args));
	}
} else {
	for (let n = 0; n < Number(commands); n++) {
		if (random() < 0.25 && n > 3) log.push(meddle());
		compare([...pick(n < 4 ? steps.slice(0, 1) : steps)(), ...output()]);
		if (n % 5 === 4 || process.env.EACH) compareStates(`${log.slice(-6).join('\n    ')}`);
	}
	compareStates('the end');
}
if (process.env.KEEP) console.log(root);
else rmSync(root, { recursive: true });
console.log(
	`seed ${seed}: ${total} commands, ${failures} differences, exit codes ${JSON.stringify(statuses)}`,
);
process.exitCode = failures ? 1 : 0;
