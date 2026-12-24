// Has the same random conversations with two MCP servers and compares every reply and what is left
// behind. A native candidate needs FROZEN_CLOCK, see cli.mjs.
// Usage: node test/parity/mcp.mjs <candidate> <reference.js> [seed] [messages]
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { deadProxy } from './offline.mjs';
import { randomness } from './random.mjs';
import { countable, differences, state } from './state.mjs';
import { toolInputs } from './tool_inputs.mjs';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const [seed = '1', messages = '150'] = process.argv.slice(4);
const chance = randomness(seed);
const { random, pick } = chance;
const frozen = new URL('./frozen_clock.mjs', import.meta.url).pathname;
const offline = new URL('./offline.mjs', import.meta.url).pathname;
const clock = 1_780_000_000_000;
const root = realpathSync(mkdtempSync(join(tmpdir(), 'grimoire-mcp-')));

const inputs = toolInputs(chance, {
	source: () => pick(['./skills', './skills/one', './missing', './empty', './skills/bad']),
	now: () => pick([undefined, undefined, clock + 9e9, clock - 9e9, 0]),
});
const meta = (version) => ({
	'io.modelcontextprotocol/protocolVersion': version,
	'io.modelcontextprotocol/clientCapabilities': {},
});
let next = 0;
const id = () => pick([++next, ++next, ++next, String(++next), 1.5]);
const request = (method, params) =>
	JSON.stringify({ jsonrpc: '2.0', id: id(), method, ...(params === undefined ? {} : { params }) });
const versions = ['2026-07-28', '2025-11-25', '2024-11-05', '1999-01-01', 5];
const call = () => {
	const name = pick(Object.keys(inputs));
	const more = random() < 0.1 ? { _meta: meta(pick(versions)) } : {};
	return request('tools/call', { name, arguments: inputs[name](), ...more });
};
const odd = [
	() =>
		request('initialize', {
			protocolVersion: pick(versions),
			capabilities: {},
			clientInfo: { name: 'x', version: '1' },
		}),
	() =>
		request('tools/list', pick([undefined, {}, { cursor: 'x' }, { _meta: meta(pick(versions)) }])),
	() => request('ping', pick([undefined, {}, [], 5, { _meta: meta(pick(versions)) }])),
	() => request('server/discover', pick([undefined, { _meta: meta(pick(versions)) }])),
	() => request(pick(['resources/list', 'prompts/list', '', 'constructor', 'tools/nope'])),
	() =>
		request(
			'tools/call',
			pick([
				undefined,
				{},
				{ name: 'nope' },
				{ name: 'constructor' },
				{ name: 'search_grimoire' },
				{ name: 'search_grimoire', arguments: pick([null, [], 'x', 5]) },
				{ name: 5 },
			]),
		),
	() =>
		pick([
			'nope',
			'',
			' ',
			'[]',
			'1',
			'{}',
			'null',
			'{"jsonrpc":"2.0"',
			'{"jsonrpc":"1.0","id":1,"method":"ping"}',
			'[{"jsonrpc":"2.0","id":1,"method":"ping"}]',
			'\ufeff{"jsonrpc":"2.0","id":1,"method":"ping"}',
		]),
	() =>
		pick([
			'{"jsonrpc":"2.0","method":"notifications/initialized"}',
			'{"jsonrpc":"2.0","method":"x"}',
			'{"jsonrpc":"2.0","id":{},"method":"ping"}',
			'{"jsonrpc":"2.0","id":null,"method":"ping"}',
			'{"jsonrpc":"2.0","id":1,"method":5}',
			'{"jsonrpc":"2.0","id":7,"result":{}}',
		]),
];
const lines = [request('initialize', { protocolVersion: '2025-06-18' })];
while (lines.length < Number(messages)) lines.push(random() < 0.85 ? call() : pick(odd)());
const input = `${lines.join('\n')}${pick(['', '\n', '\r\n'])}`;
const flags = pick([
	[],
	[],
	['--db', 'x/my.db'],
	['--db', ':memory:'],
	['--root', 'r'],
	['--git-dir', 'g'],
	['-q'],
]);

const sides = [candidate, reference].map((file, index) => {
	const cwd = join(root, index ? 'b' : 'a');
	const skill = (path, text) => {
		mkdirSync(join(cwd, path), { recursive: true });
		writeFileSync(join(cwd, path, 'SKILL.md'), text);
	};
	skill('skills/one', '---\nname: one\ndescription: First skill\n---\n# One\n');
	skill('skills/two', '---\nname: two\ndescription: Second skill\nlicense: MIT\n---\n# Two\n');
	skill('skills/bad', '# No frontmatter\n');
	mkdirSync(join(cwd, 'empty'));
	const script = file.endsWith('.js');
	const [bin, prefix] = script
		? [process.execPath, ['--import', frozen, '--import', offline, file]]
		: [file, []];
	const date = `${clock / 1000} +0000`;
	const result = spawnSync(bin, [...prefix, ...flags, 'mcp'], {
		cwd,
		input,
		encoding: 'utf8',
		maxBuffer: 1 << 28,
		env: {
			PATH: process.env.PATH,
			HOME: cwd,
			TZ: 'UTC',
			HTTPS_PROXY: deadProxy,
			GRIMOIRE_TEST_NOW: String(clock),
			GIT_AUTHOR_DATE: date,
			GIT_COMMITTER_DATE: date,
			DYLD_INSERT_LIBRARIES: script ? '' : (process.env.FROZEN_CLOCK ?? ''),
			LD_PRELOAD: script ? '' : (process.env.FROZEN_CLOCK ?? ''),
		},
	});
	const scrub = (text) => countable(text).replaceAll(cwd, '<cwd>');
	const at = (name, fallback) => {
		const given = flags.indexOf(name);
		return join(cwd, given < 0 ? fallback : flags[given + 1]);
	};
	const spells = at('--root', '.ghostpaw/grimoire');
	const kept = state(spells, at('--db', '.ghostpaw/grimoire.db'));
	return {
		lines: scrub(result.stdout).split('\n'),
		stderr: scrub(result.stderr),
		status: result.status ?? result.signal,
		kept: Object.fromEntries(Object.entries(kept).map(([part, rows]) => [part, rows.map(scrub)])),
	};
});
const [a, b] = sides;
let failures = 0;
for (let index = 0; index < Math.max(a.lines.length, b.lines.length); index++) {
	const [x, y] = [a.lines[index] ?? '<missing>', b.lines[index] ?? '<missing>'];
	if (x === y || ++failures > 8) continue;
	let at = 0;
	while (x[at] === y[at]) at++;
	const cut = (text) => text.slice(Math.max(0, at - 120), at + 200);
	console.log(`✗ reply ${index} at ${at}\n  new: ${cut(x)}\n  old: ${cut(y)}`);
}
if (a.stderr !== b.stderr || a.status !== b.status) {
	failures++;
	console.log(`✗ end\n  new: ${a.status} ${a.stderr}\n  old: ${b.status} ${b.stderr}`);
}
const left = differences(a.kept, b.kept);
if (left.length) {
	failures++;
	console.log(`✗ left behind: ${left.join('\n')}`);
}
if (process.env.KEEP) {
	writeFileSync(join(root, 'input.txt'), input);
	console.log(root);
} else rmSync(root, { recursive: true });
const fine = b.lines.filter(
	(line) =>
		line.includes('"isError":false') ||
		(line.includes('"result"') && !line.includes('"isError":true')),
).length;
console.log(
	`seed ${seed} ${flags.join(' ')}: ${b.lines.length} replies (${fine} fine), ${b.kept.files.length} files, ${b.kept.rows.length} rows, ${failures} differences`,
);
process.exitCode = failures ? 1 : 0;
