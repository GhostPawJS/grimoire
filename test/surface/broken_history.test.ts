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
import { pathToFileURL } from 'node:url';
import { type CliOptions, command, runOn } from '../support/cli.ts';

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

test('a hook of another repository works with the index of the library alone', async () => {
	const inOther = ['other.txt', 'skills/tea/SKILL.md', undefined];
	for (const [at, tracked] of inOther.entries())
		for (const isAbsolute of [false, true]) {
			const f = fixture();
			try {
				await f.inscribe('one');
				await f.inscribe('two');
				for (const name of ['one', 'two'])
					writeFileSync(f.file(name), skill(name, 'Not sealed yet'));
				const other = join(f.dir, 'a=b');
				mkdirSync(other);
				const git = (...args: string[]) =>
					execFileSync('git', args, { cwd: other, encoding: 'utf8' });
				git('init', '-q');
				if (tracked !== undefined) {
					mkdirSync(join(other, tracked, '..'), { recursive: true });
					writeFileSync(join(other, tracked), 'x');
				}
				git('add', '-A');
				const index = join(other, '.git', 'index');
				const before = existsSync(index) && readFileSync(index);
				// Git gives its hooks the index like this, often relative to where they start.
				const env = { GIT_INDEX_FILE: isAbsolute ? index : join('.git', 'index') };
				const run = (...args: string[]) => f.runIn({ cwd: other, env }, 'spell', ...args);
				const label = `${at} ${isAbsolute}`;
				for (const args of [
					['hone', 'general/one'],
					['update', 'general/one', '--content', skill('one', 'Other')],
					['shelve', 'general/one'],
					['unshelve', 'general/one'],
					['move', 'general/one', 'general/three'],
					['inscribe', 'four', '--content', skill('four', 'New')],
					['delete', 'general/three'],
				]) {
					const result = await run(...args);
					assert.equal(result.code, 0, `${label} ${args[0]}: ${result.out}${result.err}`);
				}
				assert.equal(readFileSync(f.file('two'), 'utf8'), skill('two', 'Not sealed yet'));
				const fresh = { root: join(f.dir, 'fresh'), db: join(f.dir, 'fresh.db') };
				const args = ['spell', 'inscribe', 'new', '--content', skill('new', 'New')];
				const made = await runOn(fresh, args, { cwd: other, env });
				assert.equal(made.code, 0, `${label}: ${made.out}${made.err}`);
				const files = (store: string) =>
					git('--git-dir', store, 'ls-tree', '-r', '--name-only', 'HEAD').trim().split('\n');
				assert.deepEqual(files(f.store), ['general/four/SKILL.md', 'general/two/SKILL.md'], label);
				assert.deepEqual(files(join(fresh.root, '.grimoire-git')), ['general/new/SKILL.md'], label);
				const sealed = git('--git-dir', f.store, 'log', '-p', '--format=%s', '--', 'general/one');
				assert.match(sealed, /\+Not sealed yet/, label);
				assert.deepEqual(existsSync(index) && readFileSync(index), before, label);
				git('commit', '-q', '--allow-empty', '-m', 'It still works');
			} finally {
				f.close();
			}
		}
});

/** Another repository with one commit, and a hook that runs the command line on the library. */
function hooked(f: ReturnType<typeof fixture>, hook: string, commands: string[][]) {
	const other = join(f.dir, 'other');
	const git = (...args: string[]) => {
		const env = { ...process.env, GIT_INDEX_FILE: undefined };
		return execFileSync('git', ['-C', other, ...args], { encoding: 'utf8', env });
	};
	mkdirSync(join(other, 'skills', 'tea'), { recursive: true });
	git('init', '-q');
	writeFileSync(join(other, 'skills', 'tea', 'SKILL.md'), 'x');
	git('add', '-A');
	git('commit', '-qm', 'First');
	const target = hook === 'pre-receive' ? join(f.dir, 'bare') : join(other, '.git');
	if (hook === 'pre-receive') git('init', '-q', '--bare', target);
	const quote = (word: string) => `'${word.replaceAll("'", "'\\''")}'`;
	const state = ['--root', f.state.root, '--db', f.state.db];
	const lines = commands.map((args) =>
		[command.program, ...command.prefix, 'spell', ...args, ...state].map(quote).join(' '),
	);
	const seen = join(f.dir, 'seen');
	const script = `#!/bin/sh\nset -e\nenv > ${quote(seen)}\n${lines.join('\n')}\n`;
	mkdirSync(join(target, 'hooks'), { recursive: true });
	writeFileSync(join(target, 'hooks', hook), script, { mode: 0o755 });
	return { other, git, target, seen: () => readFileSync(seen, 'utf8') };
}

const isWhole = (store: string) =>
	assert.equal(
		execFileSync('git', ['--git-dir', store, 'fsck', '--full', '--strict'], {
			encoding: 'utf8',
			stdio: ['ignore', 'pipe', 'pipe'],
		}),
		'',
	);

const inHook = [
	['hone', 'general/one'],
	['move', 'general/one', 'general/two', '--force'],
	['inscribe', 'three', '--content', skill('three', 'New')],
];

/** What the library must hold after the commands above, on its own and in its own repository. */
function wasSealed(f: ReturnType<typeof fixture>) {
	isWhole(f.store);
	const git = (...args: string[]) =>
		execFileSync('git', ['--git-dir', f.store, '--work-tree', f.state.root, ...args], {
			encoding: 'utf8',
		}).trim();
	const files = ['general/three/SKILL.md', 'general/two/SKILL.md'];
	assert.deepEqual(git('ls-tree', '-r', '--name-only', 'HEAD').split('\n'), files);
	assert.deepEqual(git('ls-files').split('\n'), files);
	assert.match(git('show', 'HEAD:general/two/SKILL.md'), /Not sealed yet/);
	assert.equal(git('status', '--porcelain', '--', '.', ':!.grimoire-git'), '');
}

test('a temporary index stays with the repository it was made for', async (t) => {
	if (process.platform === 'win32') return t.skip();
	const f = fixture();
	try {
		await f.inscribe('one');
		await f.inscribe('two');
		writeFileSync(f.file('one'), skill('one', 'Not sealed yet'));
		const { other, git, seen } = hooked(f, 'pre-commit', inHook);
		const index = join(f.dir, 'temporary');
		cpSync(join(other, '.git', 'index'), index);
		writeFileSync(join(other, 'more'), 'y');
		const own = readFileSync(join(other, '.git', 'index'));
		const env = { ...process.env, GIT_INDEX_FILE: index };
		const run = (...args: string[]) =>
			execFileSync('git', args, { cwd: other, env, encoding: 'utf8', stdio: 'pipe' });
		run('add', 'more');
		run('commit', '-qm', 'Second');
		assert.ok(seen().includes(`GIT_INDEX_FILE=${index}\n`));
		const files = ['more', 'skills/tea/SKILL.md'];
		assert.deepEqual(run('ls-files').trim().split('\n'), files);
		assert.deepEqual(git('ls-tree', '-r', '--name-only', 'HEAD').trim().split('\n'), files);
		assert.deepEqual(readFileSync(join(other, '.git', 'index')), own);
		isWhole(join(other, '.git'));
		wasSealed(f);
	} finally {
		f.close();
	}
});

test('a push to another repository does not take the objects of the library', async (t) => {
	if (process.platform === 'win32') return t.skip();
	for (const isRefused of [false, true]) {
		const f = fixture();
		try {
			await f.inscribe('one');
			await f.inscribe('two');
			writeFileSync(f.file('one'), skill('one', 'Not sealed yet'));
			const { git, target, seen } = hooked(f, 'pre-receive', inHook);
			if (isRefused) appendFileSync(join(target, 'hooks', 'pre-receive'), 'exit 1\n');
			const push = () => git('push', '-q', target, 'HEAD:refs/heads/x');
			if (isRefused) assert.throws(push, /pre-receive hook declined/);
			else push();
			assert.match(seen(), /^GIT_QUARANTINE_PATH=/m);
			assert.match(seen(), /^GIT_OBJECT_DIRECTORY=/m);
			wasSealed(f);
			isWhole(target);
			const objects = execFileSync(
				'git',
				['--git-dir', target, 'cat-file', '--batch-all-objects', '--batch-check=%(objecttype)'],
				{ encoding: 'utf8' },
			);
			const expected = isRefused ? [] : ['blob', 'commit', 'tree', 'tree', 'tree'];
			assert.deepEqual(objects.trim().split('\n').filter(Boolean).sort(), expected);
		} finally {
			f.close();
		}
	}
});

test('a source is cloned without the index of another repository', async (t) => {
	if (process.platform === 'win32') return t.skip();
	const f = fixture();
	try {
		await f.inscribe('one');
		const { other, git } = hooked(f, 'unused', []);
		const text = skill('tea', 'From a clone');
		writeFileSync(join(other, 'skills', 'tea', 'SKILL.md'), text);
		git('commit', '-qam', 'Second');
		const index = join(f.dir, 'temporary');
		cpSync(join(f.store, 'index'), index);
		const before = readFileSync(index);
		const env = { GIT_INDEX_FILE: index, GIT_DIR: join(f.dir, 'none') };
		const source = pathToFileURL(other).href;
		const result = await runOn(f.state, ['scout', 'adopt', source], { env });
		assert.equal(result.code, 0, result.out + result.err);
		assert.equal(readFileSync(f.file('tea'), 'utf8'), text);
		assert.deepEqual(readFileSync(index), before);
		isWhole(f.store);
		isWhole(join(other, '.git'));
	} finally {
		f.close();
	}
});

test('a history that needs such a variable is not written to', async () => {
	const moved = [
		['GIT_OBJECT_DIRECTORY', 'objects'],
		['GIT_ALTERNATE_OBJECT_DIRECTORIES', 'objects'],
		['GIT_INDEX_FILE', 'index'],
	] as const;
	for (const [name, part] of moved) {
		const f = fixture();
		try {
			await f.inscribe('one');
			await f.inscribe('two');
			for (const spell of ['one', 'two'])
				writeFileSync(f.file(spell), skill(spell, 'Not sealed yet'));
			const to = join(f.dir, 'elsewhere');
			renameSync(join(f.store, part), to);
			if (part === 'objects') mkdirSync(join(f.store, 'objects', 'pack'), { recursive: true });
			const options = { env: { [name]: to } };
			for (const args of [
				['delete', 'general/one'],
				['move', 'general/one', 'general/two', '--force'],
				['shelve', 'general/one'],
				['update', 'general/one', '--content', skill('one', 'Other')],
				['inscribe', 'two', '--force', '--content', skill('two', 'Other')],
			]) {
				const result = await f.runIn(options, 'spell', ...args);
				const label = `${name}: ${args[0]}`;
				assert.equal(result.code, 1, label);
				assert.match(result.out + result.err, new RegExp(`is incomplete, and what ${name}`), label);
				for (const spell of ['one', 'two'])
					assert.equal(readFileSync(f.file(spell), 'utf8'), skill(spell, 'Not sealed yet'), label);
			}
		} finally {
			f.close();
		}
	}
});

test('without a working git, a new library works without a history', async (t) => {
	if (process.platform === 'win32') return t.skip();
	const f = fixture();
	try {
		const programs = join(f.dir, 'programs');
		mkdirSync(programs);
		writeFileSync(join(programs, 'git'), '#!/bin/sh\nexit 69\n', { mode: 0o755 });
		writeFileSync(join(f.dir, 'config'), '[user\n');
		const cases: Record<string, string>[] = [
			{ PATH: `${programs}:${process.env.PATH}` },
			{ GIT_CONFIG_GLOBAL: join(f.dir, 'config') },
		];
		for (const [at, env] of cases.entries()) {
			const state = { root: join(f.dir, `root${at}`), db: join(f.dir, `${at}.db`) };
			const run = (...args: string[]) => runOn(state, args, { env });
			for (const args of [
				['spell', 'inscribe', 'one', '--content', skill('one', 'Text')],
				['inspect', 'general/one'],
				['note', 'drop', 'Something', '--source', 'practice'],
				['spell', 'move', 'general/one', 'general/two'],
			]) {
				const result = await run(...args);
				assert.equal(result.code, 0, `${at} ${args[1]}: ${result.out}${result.err}`);
			}
			assert.equal(existsSync(join(state.root, '.grimoire-git', 'HEAD')), false);
			assert.match(readFileSync(join(state.root, 'general/two/SKILL.md'), 'utf8'), /Text/);
			// Once it works, the history starts.
			const later = await runOn(state, ['spell', 'hone', 'general/two']);
			assert.equal(later.code, 0, later.out + later.err);
			assert.equal(existsSync(join(state.root, '.grimoire-git', 'HEAD')), true);
		}
	} finally {
		f.close();
	}
});

test('a history that a broken git cannot read is said to be missing', async () => {
	const f = fixture();
	try {
		await f.inscribe('one');
		rmSync(join(f.state.root, '.grimoire-git', 'grimoire-log'), { force: true });
		writeFileSync(join(f.dir, 'config'), '[user\n');
		const inspect = async (env: Record<string, string>) => {
			const result = await runOn(f.state, ['inspect', 'general/one', '--json'], { env });
			assert.equal(result.code, 0, result.out + result.err);
			return (JSON.parse(result.out).warnings ?? []).map(({ code }: { code: string }) => code);
		};
		assert.deepEqual(await inspect({ GIT_CONFIG_GLOBAL: join(f.dir, 'config') }), [
			'degraded_no_git',
		]);
		assert.deepEqual(await inspect({}), []);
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
		mkdirSync(join(f.dir, 'long'));
		const long = '[user]\n\tname = Known \\\nemail = known@example.com\n';
		writeFileSync(join(f.dir, 'long', '.gitconfig'), long);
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
			['a name of two lines', { HOME: join(f.dir, 'long') }, 'grimoire'],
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
