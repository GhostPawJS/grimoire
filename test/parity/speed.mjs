// Times every hot path of the native library, the npm build and a reference build side by side, call
// by call in turns, so that all see the same machine. CPU time leaves out what other programs take,
// but also what Git takes, so where Git runs the wall time decides.
//   opam exec -- dune build ./test/speed.exe
//   node test/parity/speed.mjs <candidate dist> <reference dist> [spells] [rows] [rounds] [name filter]
import { spawn, spawnSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { performance } from 'node:perf_hooks';
import { createInterface } from 'node:readline';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { searchRequest } from '../../scripts/guard/config.mjs';

const [candidate, reference, spells = '200', rows = '10000', rounds = '15', filter = ''] =
	process.argv.slice(2);
const folder = realpathSync(mkdtempSync(join(tmpdir(), 'grimoire-speed-')));
const load = (directory, file) => import(pathToFileURL(resolve(directory, file)));
const day = 86_400_000;
const text = (name, body) => `---\nname: ${name}\ndescription: Measures ${name}\n---\n${body}\n`;

/** A root whose spells were sealed about three times each, and a database full of evidence. */
async function seed(base) {
	const api = await load(reference, 'index.js');
	const root = join(base, 'spells');
	const db = new DatabaseSync(join(base, 'grimoire.db'));
	api.init(root, db);
	const paths = Array.from(
		{ length: Number(spells) },
		(_, index) =>
			`${['one', 'two', 'three', 'four'][index % 4 && (index >> 3) % 4]}/spell-${index}`,
	);
	const words = 'verify release build tests changelog deploy review rollback notes api'.split(' ');
	const body = (seal, index) =>
		Array.from(
			{ length: 60 },
			(_, line) =>
				`${line % 12 ? '' : '## '}${words[(line * 7 + index + seal) % 10]} ${words[(line + index) % 10]} ${line}`,
		).join('\n');
	const parts = [];
	const start = Math.floor(Date.now() / 1000) - 200 * 86_400;
	let mark = 0;
	const head = spawnSync(
		'git',
		['--git-dir', join(root, '.grimoire-git'), 'symbolic-ref', 'HEAD'],
		{
			encoding: 'utf8',
		},
	).stdout.trim();
	for (let sealed = 0; sealed < 3; sealed++)
		for (const [index, path] of paths.entries()) {
			const data = text(path.split('/')[1], body(sealed, index));
			const message = sealed ? `hone ${path}` : `inscribe ${path}`;
			parts.push(
				`commit ${head}\ncommitter Grimoire <grimoire@example.org> ${start + mark++ * 60} +0000\ndata ${message.length}\n${message}\n`,
				mark === 1 ? `from ${head}^0\n` : '',
				`M 100644 inline ${path}/SKILL.md\ndata ${data.length}\n${data}\n`,
			);
			if (sealed === 2) {
				mkdirSync(join(root, path), { recursive: true });
				writeFileSync(join(root, path, 'SKILL.md'), data);
			}
		}
	const git = (args, input) => {
		const result = spawnSync(
			'git',
			['-C', root, '--work-tree', root, '--git-dir', join(root, '.grimoire-git'), ...args],
			{ input, encoding: 'utf8' },
		);
		if (result.status) throw new Error(result.stderr);
	};
	git(['fast-import', '--quiet'], parts.join(''));
	git(['read-tree', 'HEAD']);
	git(['update-index', '-q', '--refresh']);
	const now = Date.now();
	db.exec('BEGIN');
	const note = db.prepare(
		'INSERT INTO spell_notes (source, content, domain, status, created_at) VALUES (?, ?, ?, ?, ?)',
	);
	const event = db.prepare('INSERT INTO spell_events (spell, event, ts) VALUES (?, ?, ?)');
	const known = db.prepare(
		'INSERT INTO scout_index (source, slug, name, description, last_seen) VALUES (?, ?, ?, ?, ?)',
	);
	for (let index = 0; index < Number(rows); index++) {
		const said = `${words[index % 10]} ${words[(index * 3) % 7]} project ${index}`;
		// A few hundred wait; the rest of the notes has been taken in.
		const status = index % Math.ceil(Number(rows) / 300) ? 'distilled' : 'pending';
		note.run(
			['practice', 'failure'][index % 2],
			said,
			index % 3 ? 'one' : null,
			status,
			now - index * 1000,
		);
		event.run(
			paths[(index * 7) % paths.length],
			index % 9 ? 'read' : 'seal',
			now - (index % 120) * day,
		);
		known.run('github', `owner/${index}`, said, `${said} skill`, '2026-01-01T00:00:00.000Z');
	}
	db.exec('COMMIT');
	db.close();
}

async function node(directory, base) {
	const [api, mcp] = [await load(directory, 'index.js'), await load(directory, 'mcp.js')];
	const db = new DatabaseSync(join(base, 'grimoire.db'));
	db.exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=OFF');
	const root = join(base, 'spells');
	const context = { root, db };
	const git = { root };
	const { read, write } = api;
	const server = mcp.createGrimoireMcpServer({ db, root });
	const tool = (name, input) => async () =>
		JSON.stringify(await api.tools.getGrimoireToolByName(name).handler(context, input));
	const spell = (name, content) => writeFileSync(join(root, name, 'SKILL.md'), content);
	const long = Buffer.from(text('x', 'x'.repeat(5000))).toString();
	const operations = {
		getSpell: () => read.getSpell(root, 'one/spell-1', db),
		listSpells: () => read.listSpells(root),
		buildIndex: () => read.buildIndex(root),
		allRanks: () => read.allRanks(git),
		'history of a spell': () => read.history(git, 'one/spell-1'),
		history: () => read.history(git),
		pendingChanges: () => read.pendingChanges(git),
		validateAll: () => read.validateAll(root),
		parseSkillMd: () => read.parseSkillMd(long),
		search_grimoire: tool('search_grimoire', { query: 'verify release' }),
		'search, no match': tool('search_grimoire', { query: 'zebra quantum' }),
		inspect_grimoire_item: tool('inspect_grimoire_item', { path: 'one/spell-1' }),
		'review index': tool('review_grimoire', { view: 'index' }),
		'review notes': tool('review_grimoire', { view: 'notes' }),
		'MCP tools/call': () =>
			server.handleLine(
				JSON.stringify({
					...searchRequest,
					params: { ...searchRequest.params, arguments: { query: 'release' } },
				}),
			),
		dropNote: (i) => write.dropNote(db, { source: 'speed', content: `Verify project ${i}` }),
		pendingNotes: () => read.pendingNotes(db),
		noteCounts: () => read.noteCounts(db),
		distill: () => {
			const { id } = write.dropNote(db, { source: 'speed', content: 'Taken in at once' });
			write.distill(db, id, 'one/spell-1');
		},
		logEvent: () => write.logEvent(db, { spell: 'one/spell-2', event: 'read' }),
		eventsSince: () => read.eventsSince(db, Date.now() - 3 * day),
		resonance: () => read.resonance(db, 'one/spell-1'),
		allResonance: () => read.allResonance(db),
		catalogueReadiness: () => read.catalogueReadiness(db),
		searchIndex: () => read.searchIndex(db, 'release'),
		initGrimoireTables: () => api.initGrimoireTables(db),
		updateSpell: (i) => write.updateSpell(root, 'one/spell-3', text('spell-3', `Version ${i}`)),
		seal: (i) => {
			spell('one/spell-4', text('spell-4', `Version ${i}`));
			write.seal(git, db, ['one/spell-4']);
		},
		inscribe: (i) =>
			write.inscribe(root, db, {
				name: `new-${i}`,
				chapter: 'fresh',
				content: text(`new-${i}`, 'Body'),
			}),
		moveSpell: (i) => write.moveSpell(root, `fresh/new-${i}`, `fresh/moved-${i}`, db),
		shelve: (i) => write.shelve(root, `fresh/moved-${i}`, db),
		unshelve: (i) => write.unshelve(root, `fresh/moved-${i}`, db),
		rollback: (i) => {
			const { hash } = read.history(git, 'one/spell-5').at(-1 - (i % 2));
			if (!write.rollback(git, 'one/spell-5', hash).success)
				throw new Error('nothing was restored');
		},
		deleteSpell: (i) => write.deleteSpell(root, `fresh/moved-${i}`, db),
		catalogue: () => write.catalogue(root, db),
	};
	const cpu = () => {
		const { user, system } = process.cpuUsage();
		return (user + system) / 1000;
	};
	return {
		names: Object.keys(operations),
		async time(name, first, count) {
			const [before, start] = [cpu(), performance.now()];
			for (let i = first; i < first + count; i++) await operations[name](i);
			return [cpu() - before, performance.now() - start];
		},
		close: () => db.close(),
	};
}

function native(base) {
	const program = new URL('../../_build/default/test/speed.exe', import.meta.url).pathname;
	const args = [join(base, 'spells'), join(base, 'grimoire.db')];
	const child = spawn(program, args, { stdio: ['pipe', 'pipe', 'inherit'] });
	const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
	return {
		async time(name, first, count) {
			child.stdin.write(`${name}\t${first}\t${count}\n`);
			const { value, done } = await lines.next();
			if (done) throw new Error(`native ${name} failed`);
			return value.split(' ').map(Number);
		},
		close: () => child.stdin.end(),
	};
}

const median = (samples) => samples.sort((a, b) => a - b)[samples.length >> 1];
const round = (value) => Number(value.toPrecision(3));
const runsGit = (name) =>
	/^(pendingChanges|updateSpell|seal|inscribe|moveSpell|shelve|unshelve|rollback|deleteSpell)$/.test(
		name,
	);
try {
	const names = ['native', 'npm', 'reference'];
	mkdirSync(join(folder, names[2]));
	await seed(join(folder, names[2]));
	for (const name of names.slice(0, 2))
		cpSync(join(folder, names[2]), join(folder, name), { recursive: true });
	const sides = [
		native(join(folder, names[0])),
		await node(candidate, join(folder, names[1])),
		await node(reference, join(folder, names[2])),
	];
	const table = {};
	// Validating everything takes 0.7.4 a Git process per spell.
	const measured = sides[1].names.filter(
		(name) => name.includes(filter) && (name !== 'validateAll' || spells <= 500),
	);
	for (const name of measured) {
		const samples = sides.map(() => ({ cpu: [], wall: [] }));
		const start = performance.now();
		// Quick calls are timed by the hundred, as the clock of a process is coarse.
		let count = 1;
		let next = 0;
		if (!runsGit(name)) {
			for (const side of sides) await side.time(name, 0, 1);
			const [, wall] = await sides[2].time(name, 1, 1);
			count = Math.max(1, Math.min(100, Math.floor(20 / wall)));
			next = 2;
		}
		// The first calls prepare statements and warm up. An operation that takes seconds in one of
		// the builds is measured less often, and says so. Writes build on each other's spells.
		for (let i = 0; i < Number(rounds) + 3; i++, next += count) {
			const isMeasured = !runsGit(name) && samples.every(({ cpu }) => cpu.length > 0);
			if (isMeasured && performance.now() - start > 8000) break;
			for (let turn = 0; turn < sides.length; turn++) {
				const side = (i + turn) % sides.length;
				const [cpu, wall] = await sides[side].time(name, next, count);
				if (i < 3 && performance.now() - start < 2000) continue;
				samples[side].cpu.push(cpu / count);
				samples[side].wall.push(wall / count);
			}
		}
		const by = runsGit(name) ? 'wall' : 'cpu';
		const [a, b, c] = samples.map((sample) => median(sample[by]));
		const saved = (time) => `${(100 * (1 - time / c)).toFixed(1)}%`;
		table[name] = {
			by,
			'reference ms': round(c),
			'npm ms': round(b),
			'native ms': round(a),
			'npm saves': saved(b),
			'native saves': saved(a),
			'wall ref/npm/native': samples
				.map(({ wall }) => round(median(wall)))
				.reverse()
				.join(' / '),
			samples: samples[0].cpu.length,
		};
	}
	console.table(table);
	for (const side of sides) side.close();
} finally {
	if (process.env.KEEP) console.log(folder);
	else rmSync(folder, { recursive: true, force: true });
}
