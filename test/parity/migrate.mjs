// Opens identical databases that miss parts of the schema with both CLIs, and compares output and
// resulting content: files of older releases, of other programs, and damaged ones.
// A native candidate needs FROZEN_CLOCK, see cli.mjs.
// Usage: node test/parity/migrate.mjs <candidate> <reference.js>
import { spawnSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { differences, state } from './state.mjs';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const root = realpathSync(mkdtempSync(join(tmpdir(), 'grimoire-migrate-')));
const frozen = new URL('./frozen_clock.mjs', import.meta.url).pathname;
const now = 1_790_000_000_000;

function run(file, home, args) {
	const isScript = file.endsWith('.js');
	const [bin, prefix] = isScript ? [process.execPath, ['--import', frozen, file]] : [file, []];
	const date = `${now / 1000} +0000`;
	const { stdout, stderr, status } = spawnSync(bin, [...prefix, ...args], {
		encoding: 'utf8',
		input: '',
		env: {
			PATH: process.env.PATH,
			HOME: home,
			TZ: 'UTC',
			GRIMOIRE_TEST_NOW: String(now),
			GIT_AUTHOR_DATE: date,
			GIT_COMMITTER_DATE: date,
			DYLD_INSERT_LIBRARIES: isScript ? '' : (process.env.FROZEN_CLOCK ?? ''),
			LD_PRELOAD: isScript ? '' : (process.env.FROZEN_CLOCK ?? ''),
		},
	});
	return `${args.join(' ')} -> ${status}\n${stdout}${stderr}`.replaceAll(home, '<home>');
}

const content = '---\nname: alpha\ndescription: Verify a release\n---\nBody\n';
const seed = join(root, 'seed');
mkdirSync(seed);
for (const args of [
	['spell', 'inscribe', 'alpha', '--content', content],
	['note', 'drop', 'Check the changelog', '--source', 'practice', '--domain', 'general'],
	['note', 'drop', 'Check the tag', '--source', 'practice'],
	['draft', 'submit', 'Tags', '--rationale', 'Seen twice', '--note-ids', '2'],
	['catalogue', 'run'],
])
	run(reference, seed, args);

const file = '.ghostpaw/grimoire.db';
const db = new DatabaseSync(join(seed, file));
const objects = db
	.prepare("SELECT type, name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'")
	.all();
db.exec('PRAGMA wal_checkpoint(TRUNCATE)');
db.close();

const shapes = {
	whole: () => {},
	empty: (db) => {
		for (const { type, name } of objects)
			if (type === 'table') db.exec(`DROP TABLE IF EXISTS ${name}`);
	},
	foreign: (db) => db.exec('CREATE TABLE recipes (id INTEGER); INSERT INTO recipes VALUES (1)'),
	'rollback journal': (db) => db.exec('PRAGMA journal_mode=DELETE'),
	'table of another shape': (db) =>
		db.exec('DROP TABLE spell_events; CREATE TABLE spell_events (id INTEGER, spell TEXT)'),
	'view in the way': (db) =>
		db.exec('DROP TABLE spell_drafts; CREATE VIEW spell_drafts AS SELECT 1 AS id'),
};
for (const { type, name } of objects)
	shapes[`without ${type} ${name}`] = (db) => db.exec(`DROP ${type} ${name}`);
const commands = [
	['search', 'release'],
	['review', 'notes'],
	['review', 'drafts'],
	['review', 'check'],
	['note', 'drop', 'New', '--source', 'practice'],
	['inspect', 'general/alpha'],
	['catalogue', 'run'],
	['review', 'health'],
];

let failures = 0;
let total = 0;
/** Lets both CLIs answer the same commands on copies of one home. */
function compare(shape, change) {
	const [a, b] = [candidate, reference].map((file, side) => {
		const home = join(root, String(side));
		rmSync(home, { recursive: true, force: true });
		cpSync(seed, home, { recursive: true });
		change(home);
		const log = commands.map((args) => run(file, home, args));
		return { home, log };
	});
	total++;
	const problems = a.log
		.flatMap((entry, index) =>
			entry === b.log[index] ? [] : [`output\n  new: ${entry}\n  old: ${b.log[index]}`],
		)
		.concat(
			differences(
				...[a, b].map(({ home }) => {
					const kept = state(join(home, '.ghostpaw/grimoire'), join(home, file));
					return Object.fromEntries(
						Object.entries(kept).map(([part, lines]) => [
							part,
							lines.map((line) => line.replaceAll(home, '<home>')),
						]),
					);
				}),
			),
		);
	if (problems.length === 0) return;
	failures++;
	console.log(`✗ ${shape}\n${problems.slice(0, 2).join('\n').slice(0, 2500)}`);
}
for (const [shape, alter] of Object.entries(shapes))
	compare(shape, (home) => {
		const db = new DatabaseSync(join(home, file));
		alter(db);
		db.close();
	});
compare('no database file', (home) => writeFileSync(join(home, file), 'x'.repeat(5000)));
compare('an empty file', (home) => writeFileSync(join(home, file), ''));
rmSync(root, { recursive: true });
console.log(`${total} databases, ${failures} differ`);
process.exitCode = failures ? 1 : 0;
