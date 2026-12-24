import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import {
	appendFileSync,
	chmodSync,
	cpSync,
	existsSync,
	mkdirSync,
	mkdtempSync,
	readFileSync,
	realpathSync,
	renameSync,
	rmSync,
	writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { type CliOptions, runOn } from '../support/cli.ts';

const skill = (name: string, body: string) =>
	`---\nname: ${name}\ndescription: About ${name}\n---\n${body}\n`;
const noModes = process.platform === 'win32' || process.getuid?.() === 0;

function fixture() {
	const dir = realpathSync(mkdtempSync(join(tmpdir(), 'grimoire-broken-')));
	const state = { root: join(dir, 'root'), db: join(dir, 'state.db') };
	const run = (...args: string[]) => runOn(state, args);
	const runIn = (options: CliOptions, ...args: string[]) => runOn(state, args, options);
	const file = (name: string) => join(state.root, 'general', name, 'SKILL.md');
	const inscribe = async (name: string) => {
		const result = await run('spell', 'inscribe', name, '--content', skill(name, 'Sealed'));
		assert.equal(result.code, 0, result.err);
	};
	const close = () => rmSync(dir, { recursive: true, force: true });
	return {
		dir,
		state,
		run,
		runIn,
		file,
		inscribe,
		store: join(state.root, '.grimoire-git'),
		close,
	};
}

test('no write touches a spell while Git cannot use the history', async () => {
	const f = fixture();
	try {
		await f.inscribe('one');
		await f.inscribe('two');
		for (const name of ['one', 'two']) writeFileSync(f.file(name), skill(name, 'Not sealed yet'));
		const breaks: [string, () => void, () => void][] = [
			[
				'empty HEAD',
				() => writeFileSync(join(f.store, 'HEAD'), ''),
				() => writeFileSync(join(f.store, 'HEAD'), 'ref: refs/heads/main\n'),
			],
			['broken config', () => appendFileSync(join(f.store, 'config'), '\n[core'), () => {}],
		];
		if (!noModes)
			breaks.unshift([
				'closed objects',
				() => chmodSync(join(f.store, 'objects'), 0),
				() => chmodSync(join(f.store, 'objects'), 0o755),
			]);
		for (const [what, spoil, mend] of breaks) {
			spoil();
			try {
				for (const args of [
					['delete', 'general/one'],
					['move', 'general/one', 'general/two', '--force'],
					['move', 'general/one', 'general/three'],
					['shelve', 'general/one'],
					['inscribe', 'two', '--force', '--content', skill('two', 'New')],
					['update', 'general/two', '--content', skill('two', 'New')],
					['repair-all'],
				]) {
					const label = `${what}: ${args.join(' ')}`;
					assert.notEqual((await f.run('spell', ...args)).code, 0, label);
					for (const name of ['one', 'two'])
						assert.equal(readFileSync(f.file(name), 'utf8'), skill(name, 'Not sealed yet'), label);
				}
			} finally {
				mend();
			}
		}
	} finally {
		f.close();
	}
});

test('a history whose new place cannot be read is not used as if it had none', async (t) => {
	if (noModes) return t.skip();
	const f = fixture();
	try {
		await f.inscribe('one');
		const old = join(f.dir, 'old');
		cpSync(f.store, old, { recursive: true });
		const marker = join(old, 'MIGRATED_TO');
		writeFileSync(marker, `${f.store}\n`);
		chmodSync(marker, 0);
		const args = ['spell', 'inscribe', 'two', '--content', skill('two', 'Text')];
		const refused = await runOn({ ...f.state, gitDir: old }, args);
		assert.notEqual(refused.code, 0);
		assert.match(refused.err + refused.out, /EACCES/);
		chmodSync(marker, 0o644);
		assert.equal((await runOn({ ...f.state, gitDir: old }, args)).code, 0);
		assert.match(readFileSync(join(f.store, 'logs/HEAD'), 'utf8'), /inscribe general\/two/);
	} finally {
		f.close();
	}
});

test('no write touches a spell inside a hook of another repository', async () => {
	const f = fixture();
	try {
		await f.inscribe('one');
		await f.inscribe('two');
		for (const name of ['one', 'two']) writeFileSync(f.file(name), skill(name, 'Not sealed yet'));
		const other = join(f.dir, 'a=b');
		mkdirSync(other);
		const git = (...args: string[]) => execFileSync('git', args, { cwd: other });
		git('init', '-q');
		writeFileSync(join(other, 'other.txt'), 'x');
		git('add', '.');
		// Git gives its hooks the index like this, relative to where they start.
		const hook = { cwd: other, env: { GIT_INDEX_FILE: join('.git', 'index') } };
		for (const args of [
			['delete', 'general/one'],
			['move', 'general/one', 'general/two', '--force'],
			['shelve', 'general/one'],
			['update', 'general/one', '--content', skill('one', 'Other')],
			['hone', 'general/one'],
		]) {
			const result = await f.runIn(hook, 'spell', ...args);
			assert.equal(result.code, 1, args.join(' '));
			assert.match(result.out + result.err, /Git tracks an unrelated path: other\.txt/);
			for (const name of ['one', 'two'])
				assert.equal(readFileSync(f.file(name), 'utf8'), skill(name, 'Not sealed yet'));
		}
	} finally {
		f.close();
	}
});

test('a move or shelve that stopped before its commit can be sealed', async () => {
	for (const to of ['other', '.shelved/general']) {
		const f = fixture();
		try {
			await f.inscribe('one');
			await f.inscribe('two');
			// What a killed command leaves behind.
			mkdirSync(join(f.state.root, to), { recursive: true });
			renameSync(join(f.state.root, 'general', 'one'), join(f.state.root, to, 'one'));
			const git = (...args: string[]) =>
				execFileSync('git', ['--git-dir', f.store, '--work-tree', f.state.root, ...args], {
					cwd: f.state.root,
					encoding: 'utf8',
				});
			git('add', '-A', '--', 'general/one/', `${to}/one/`);
			writeFileSync(f.file('two'), skill('two', 'Changed'));
			const sealed = await f.run('spell', 'hone', '--all', '--json');
			assert.equal(sealed.code, 0, sealed.out + sealed.err);
			const last = git('show', '--no-renames', '--name-status', '--format=', 'HEAD').trim();
			const expected = ['D\tgeneral/one/SKILL.md', 'M\tgeneral/two/SKILL.md'];
			if (to === 'other') expected.push('A\tother/one/SKILL.md');
			assert.deepEqual(last.split('\n').sort(), expected.sort());
			assert.equal((await f.run('spell', 'hone', '--all')).code, 0);
		} finally {
			f.close();
		}
	}
});

const replacing = [
	['rollback', 'general/one', 'HASH'],
	['move', 'general/one', 'other/one'],
	['shelve', 'general/one'],
	['delete', 'general/one'],
];

/** Runs a write inside the folder of its spell, and tells what is left of text that is not sealed. */
async function writeInside(args: string[], env: (f: ReturnType<typeof fixture>) => object) {
	const f = fixture();
	try {
		await f.inscribe('one');
		await f.inscribe('two');
		const seals = ['--git-dir', f.store, 'log', '--format=%H', '--grep=inscribe general/one'];
		const sealed = execFileSync('git', seals, { encoding: 'utf8' }).trim();
		writeFileSync(f.file('one'), skill('one', 'Not sealed yet'));
		const cwd = join(f.state.root, 'general', 'one');
		const options = { cwd, env: env(f) as Record<string, string> };
		const result = await f.runIn(
			options,
			'spell',
			...args.map((arg) => (arg === 'HASH' ? sealed : arg)),
		);
		const places = ['general', 'other', '.shelved/general'].filter((place) => {
			const file = join(f.state.root, place, 'one', 'SKILL.md');
			return existsSync(file) && readFileSync(file, 'utf8').includes('Not sealed yet');
		});
		return { code: result.code, text: result.out + result.err, places };
	} finally {
		f.close();
	}
}

const copied = (f: ReturnType<typeof fixture>, to: string) => {
	cpSync(join(f.store, 'index'), to);
	return to;
};
const surroundings: [string, (f: ReturnType<typeof fixture>) => object][] = [
	['nothing', () => ({})],
	['an absolute index', (f) => ({ GIT_INDEX_FILE: copied(f, join(f.dir, 'index')) })],
	['no index', () => ({ GIT_INDEX_FILE: join('.git', 'index') })],
	[
		'an index beside the spell',
		(f) => {
			copied(f, join(f.dir, 'index'));
			return { GIT_INDEX_FILE: join('..', '..', '..', 'index') };
		},
	],
	[
		'an index in the spell',
		(f) => {
			copied(f, join(f.state.root, 'general', 'one', 'index'));
			return { GIT_INDEX_FILE: 'index' };
		},
	],
];

test('a rollback inside the folder of its spell never loses text', async () => {
	for (const [name, env] of surroundings) {
		const { code, places } = await writeInside(['rollback', 'general/one', 'HASH'], env);
		assert.notEqual(code, 0, name);
		assert.deepEqual(places, ['general'], name);
	}
});

test('no write replaces the folder it was started in', async () => {
	for (const [name, env] of surroundings)
		for (const args of replacing) {
			const { code, text, places } = await writeInside(args, env);
			assert.equal(code, 1, `${args[0]} with ${name}: ${text}`);
			assert.match(text, /The current directory is inside general\/one/);
			assert.deepEqual(places, ['general'], `${args[0]} with ${name}`);
		}
});

test('no unshelve replaces the folder it was started in', async () => {
	for (const [name, env] of surroundings.slice(0, 4)) {
		const f = fixture();
		try {
			await f.inscribe('one');
			await f.inscribe('two');
			assert.equal((await f.run('spell', 'shelve', 'general/one')).code, 0);
			const folder = join(f.state.root, '.shelved', 'general', 'one');
			const file = join(folder, 'SKILL.md');
			writeFileSync(file, skill('one', 'Not sealed yet'));
			// One folder deeper than the others, so the index beside the root is one step further up.
			const variables = env(f) as Record<string, string>;
			if (name === 'an index beside the spell')
				variables.GIT_INDEX_FILE = join('..', variables.GIT_INDEX_FILE as string);
			const options = { cwd: folder, env: variables };
			const result = await f.runIn(options, 'spell', 'unshelve', 'general/one');
			assert.equal(result.code, 1, `${name}: ${result.out}${result.err}`);
			assert.match(
				result.out + result.err,
				/The current directory is inside \.shelved\/general\/one/,
			);
			assert.equal(readFileSync(file, 'utf8'), skill('one', 'Not sealed yet'), name);
			assert.equal(existsSync(f.file('one')), false, name);
		} finally {
			f.close();
		}
	}
});

test('the root itself is no spell', async () => {
	const f = fixture();
	try {
		await f.inscribe('one');
		const result = await f.run('spell', 'shelve', '/');
		assert.equal(result.code, 2, result.out + result.err);
		assert.match(result.out + result.err, /path \/\S+ must stay inside the root/);
		assert.equal(readFileSync(f.file('one'), 'utf8'), skill('one', 'Sealed'));
	} finally {
		f.close();
	}
});

test('commits carry the identity Git itself would find', async () => {
	const f = fixture();
	try {
		const home = join(f.dir, 'home');
		mkdirSync(home);
		writeFileSync(
			join(home, '.gitconfig'),
			'[user]\n\tname = Known\n\temail = known@example.com\n',
		);
		writeFileSync(join(f.dir, 'empty'), '');
		// Git may guess who somebody is, or fail to; now it always fails.
		writeFileSync(join(f.dir, 'system'), '[user]\n\tuseConfigOnly = true\n');
		const base = {
			GIT_CONFIG_GLOBAL: undefined,
			GIT_CONFIG_NOSYSTEM: undefined,
			XDG_CONFIG_HOME: undefined,
			GIT_CONFIG_SYSTEM: join(f.dir, 'system'),
		};
		const cases: [string, Record<string, string | undefined>, string][] = [
			['a home', { HOME: home }, 'Known'],
			['no home', { HOME: undefined }, 'grimoire'],
			['an empty home', { HOME: '' }, 'grimoire'],
			['another file for git config', { HOME: home, GIT_CONFIG: join(f.dir, 'empty') }, 'grimoire'],
			['a relative home', { HOME: '.' }, 'Known'],
		];
		for (const [at, [name, env, author]] of cases.entries()) {
			const options = { cwd: home, env: { ...base, ...env } };
			const run = (...args: string[]) => f.runIn(options, 'spell', ...args);
			const path = `s${at}`;
			const made = await run('inscribe', path, '--content', skill(path, 'Text'));
			assert.equal(made.code, 0, `${name}: ${made.out}${made.err}`);
			const moved = await run('move', `general/${path}`, `other/${path}`);
			assert.equal(moved.code, 0, `${name}: ${moved.out}${moved.err}`);
			const log = ['--git-dir', f.store, 'log', '-2', '--format=%an'];
			const authors = execFileSync('git', log, { encoding: 'utf8' }).trim().split('\n');
			assert.deepEqual(authors, [author, author], name);
		}
	} finally {
		f.close();
	}
});
