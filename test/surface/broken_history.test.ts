import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import {
	appendFileSync,
	chmodSync,
	cpSync,
	mkdirSync,
	mkdtempSync,
	readFileSync,
	realpathSync,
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
