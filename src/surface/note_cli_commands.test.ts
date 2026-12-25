import assert from 'node:assert/strict';
import { join } from 'node:path';
import { Readable, Writable } from 'node:stream';
import { type TestContext, test } from 'node:test';
import { createTestRoot } from '../lib/test-root.ts';
import { runToolCli } from '../surfaces/cli.ts';
import { grimoireCliOptions } from './grimoire_cli_options.ts';

function cli(t: TestContext) {
	const { root, cleanup } = createTestRoot();
	t.after(cleanup);
	return async (args: string[], expected = 0) => {
		let out = '',
			err = '';
		const code = await runToolCli(
			[
				'-q',
				'--root',
				root,
				'--db',
				join(root, 'notes.db'),
				'--json',
				...args,
				'--compact',
				'--git-dir',
				join(root, 'history'),
			],
			{
				...grimoireCliOptions,
				stdin: Readable.from([]),
				stdout: new Writable({
					write(chunk, _encoding, done) {
						out += String(chunk);
						done();
					},
				}),
				stderr: new Writable({
					write(chunk, _encoding, done) {
						err += String(chunk);
						done();
					},
				}),
			},
		);
		assert.equal(code, expected, args.join(' ') + err);
		if (!expected) assert.equal(err, '');
		if (args.includes('--help') || args[0] === 'completion') return out;
		assert.equal(out.trim().split('\n').length, 1);
		const result = JSON.parse(out);
		assert.equal(result.ok, !expected);
		return result;
	};
}
const drop = ['note', 'drop', 'Test', '--source', 'test'];

test('pending note CLI commands handle global flags, help, completion and failures', async (t) => {
	const run = cli(t);
	const help = await run(['note', '--help']);
	const completion = await run(['completion', 'bash']);
	for (const verb of ['route', 'expire', 'distill']) {
		assert.match(help, new RegExp(`note ${verb}`));
		assert.match(completion, new RegExp(`note ${verb}`));
		assert.match(await run(['note', verb, '--help']), new RegExp(`note ${verb} <id>`));
		await run(['note', verb, '1'], 2);
	}
	for (const args of [
		['route', '1', '--domain', 'ops'],
		['distill', '1', '--spell', '../ops', '--reason', 'ok'],
		['expire', '1', '--reason', '  '],
		['route', '0', '--domain=ops/check'],
	])
		await run(['note', ...args], 2);
	for (let i = 0; i < 4; i++) await run(drop);
	await run(['note', 'route', '1', '--domain=ops/check']);
	assert.equal((await run(['review', 'notes'])).data.notes.at(-1).domain, 'ops/check');
	await run(['note', 'expire', '1', '--reason', 'obsolete']);
	await run(['note', 'distill', '2', '--spell', 'ops/check']);
	await run(['note', 'distill', '3', '--reason', 'merged']);
	await run(['note', 'distill', '4', '--reason', 'merged', '--spell=ops/check']);
	for (const args of [
		['route', '1', '--domain', 'ops/check'],
		['distill', '1', '--reason', 'merged'],
		['expire', '999', '--reason', 'old'],
	]) {
		assert.equal((await run(['note', ...args], 3)).error.code, 'not_found');
	}
	assert.equal((await run(['review', 'notes'])).data.total, 0);
});

test('review notes returns all by default and reports page boundaries', async (t) => {
	const run = cli(t);
	for (let i = 0; i < 6; i++) await run(drop);
	const review = (...args: string[]) => run(['review', 'notes', ...args]);
	const all = await review();
	assert.equal(all.summary, '6 pending notes across 1 source.');
	assert.equal(all.data.notes.length, 6);
	const page = await review('--limit', '2', '--offset=1');
	assert.match(page.summary, /Showing 2 of 6 pending notes \(offset 1; next --offset 3\)/);
	assert.deepEqual(page.data, {
		...all.data,
		notes: all.data.notes.slice(1, 3),
		total: 6,
		pendingCount: 6,
		returned: 2,
		offset: 1,
		nextCursor: 3,
		truncated: true,
	});
	const last = await review('--offset', '5');
	assert.equal(last.data.returned, 1);
	assert.equal(last.data.nextCursor, null);
	assert.equal(last.data.truncated, false);
	assert.match(last.summary, /offset 5/);
	assert.equal((await review('--limit', '0')).data.nextCursor, 0);
	assert.equal((await review('--offset', '9')).data.returned, 0);
	for (const flag of ['--limit', '--offset']) {
		await run(['review', 'notes', flag, '-1'], 2);
		await run(['review', 'notes', flag, '1.5'], 2);
	}
});
