import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isNative, runCli } from '../support/cli.ts';
import { grimoireVersion } from '../support/core.ts';

const platform = process.platform === 'win32' ? 'windows' : process.platform;
const target = `${platform}-${process.arch}`;

test('human version identifies binary and npm execution', async () => {
	const variant = isNative ? `binary, ${target}` : 'npm';
	for (const args of [['--version'], ['-V'], ['-v'], ['version']]) {
		const result = await runCli(args);
		assert.equal(result.code, 0);
		assert.equal(result.out, `ghostpaw-grimoire ${grimoireVersion} (${variant})\n`);
	}
});

test('version --short prints bare semver and --json prints name, version, variant and target', async () => {
	assert.equal((await runCli(['--version', '--short'])).out, `${grimoireVersion}\n`);
	assert.deepEqual(JSON.parse((await runCli(['version', '--json'])).out), {
		name: 'ghostpaw-grimoire',
		version: grimoireVersion,
		variant: isNative ? 'binary' : 'npm',
		target,
	});
});
