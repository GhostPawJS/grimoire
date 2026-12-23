import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

const root = join(import.meta.dirname, '..');
const sources = (folder: string, endings: string[]) =>
	readdirSync(join(root, folder), { recursive: true, encoding: 'utf8' })
		.filter((file) => endings.some((ending) => file.endsWith(ending)))
		.map((file) => join(folder, file));

test('source child processes use argument arrays without a shell', () => {
	const javascript = [...sources('js', ['.js', '.ml']), ...sources('types', ['.ts'])];
	assert.ok(javascript.length > 20);
	for (const file of javascript)
		assert.doesNotMatch(
			readFileSync(join(root, file), 'utf8'),
			/\bexec(?:Sync)?\s*\(\s*['"`]|shell\s*:\s*true|import\s*\{[^}]*\bexec\b[^}]*\}\s*from\s*['"]node:child_process['"]/,
			file,
		);
});

test('the native program starts others by their path and arguments alone', () => {
	const native = [
		...sources('core', ['.ml']),
		...sources('native', ['.ml', '.c']).filter((file) => !file.startsWith(join('native', 'gen'))),
		...sources('bin', ['.ml']),
	];
	assert.ok(native.length > 40);
	for (const file of native)
		assert.doesNotMatch(
			readFileSync(join(root, file), 'utf8'),
			/\b(?:Sys\.command|Unix\.open_process(?:_in|_out|_full)?|Unix\.system)\b|\b(?:system|popen)\s*\(|\/bin\/(?:ba|z)?sh/,
			file,
		);
});
