import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { CliRefusal, parseCliArgs, renderCliHelp } from '../support/core.ts';

test('parser supports flags, aliases, arrays, files and positionals', () => {
	const dir = mkdtempSync(join(tmpdir(), 'cli-args-'));
	try {
		writeFileSync(join(dir, 'value'), 'from a file');
		assert.deepEqual(
			parseCliArgs(
				[
					'--min-score=2',
					'--no-enabled',
					'--tag',
					'a',
					'--tag=b',
					'--config',
					`@${join(dir, 'value')}`,
					'--',
					'-literal',
				],
				{
					flags: [
						{ name: 'min-score', type: 'integer' },
						{ name: 'enabled', type: 'boolean' },
						{ name: 'tag', type: 'string', repeated: true },
						{ name: 'config', type: 'string', file: true },
					],
					positionals: [{ name: 'query', type: 'string' }],
				},
			),
			{
				minScore: 2,
				enabled: false,
				tag: ['a', 'b'],
				config: 'from a file',
				query: '-literal',
			},
		);
	} finally {
		rmSync(dir, { recursive: true });
	}
});

test('parser reports typed usage errors and renders schema help', () => {
	const spec = {
		flags: [
			{ name: 'limit', type: 'integer' as const, required: true },
			{ name: 'mode', type: 'string' as const, enum: ['a', 'b'] },
		],
	};
	for (const args of [['--limit'], ['--limit', 'no'], ['--limit=1.5'], ['--mode=c'], ['--limti=1']])
		assert.throws(() => parseCliArgs(args, spec), CliRefusal);
	assert.match(
		renderCliHelp(spec),
		/^Usage: test --limit <limit> \[flags\]\n[\s\S]*--limit {2}integer[\s\S]*--mode {2}string \(a\|b\)/,
	);
	assert.deepEqual(
		parseCliArgs(['1', '2'], {
			positionals: [{ name: 'ids', type: 'integer', repeated: true }],
		}),
		{ ids: [1, 2] },
	);
});

test('flag values may start with dashes unless they look like a flag', () => {
	const spec = {
		flags: [
			{ name: 'content', type: 'string' as const },
			{ name: 'json', type: 'boolean' as const },
		],
	};
	for (const content of ['---\nname: x\n---', '-5', '--'])
		assert.deepEqual(parseCliArgs(['--content', content], spec), { content });
	assert.throws(() => parseCliArgs(['--content', '--json'], spec), /Missing value: --content/);
});

test('a leading @ reads a file only for file-capable arguments, and @@ escapes it', () => {
	const dir = mkdtempSync(join(tmpdir(), 'cli-args-'));
	try {
		const path = join(dir, 'body.md');
		writeFileSync(path, '# body\n');
		const spec = {
			flags: [
				{ name: 'body', type: 'string' as const, file: true },
				{ name: 'title', type: 'string' as const },
			],
			positionals: [{ name: 'text', type: 'string' as const }],
		};
		assert.deepEqual(parseCliArgs(['--body', `@${path}`], spec), { body: '# body\n' });
		assert.deepEqual(parseCliArgs(['--body', '@@fox said hi'], spec), { body: '@fox said hi' });
		assert.deepEqual(parseCliArgs(['--body', 'a@b'], spec), { body: 'a@b' });
		assert.deepEqual(parseCliArgs(['--title', `@${path}`], spec), { title: `@${path}` });
		assert.deepEqual(parseCliArgs(['--title', '@@x'], spec), { title: '@@x' });
		assert.deepEqual(parseCliArgs(['@fox said hi'], spec), { text: '@fox said hi' });
		assert.throws(() => parseCliArgs(['--body', '@'], spec), /Empty file path for body/);
		assert.throws(
			() => parseCliArgs(['--body', `@${join(dir, 'missing')}`], spec),
			(error: unknown) =>
				error instanceof CliRefusal && /use @@ for a literal leading @/.test(error.message),
		);
		assert.match(renderCliHelp(spec), /--body {2}string \(@file, @- stdin, @@ literal @\)/);
	} finally {
		rmSync(dir, { recursive: true });
	}
});
