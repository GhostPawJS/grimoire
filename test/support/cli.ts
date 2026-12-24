/**
 * Drives the command line as a user does: a real process with real streams and exit codes.
 * `GRIMOIRE_CLI` selects the program, so one suite covers the npm build and the native binary.
 */
import './sandbox.ts';
import { spawn } from 'node:child_process';
import { resolve as absolute } from 'node:path';
import { fileURLToPath } from 'node:url';

const at = (path: string) => fileURLToPath(new URL(path, import.meta.url));
const program = process.env.GRIMOIRE_CLI
	? absolute(process.env.GRIMOIRE_CLI)
	: at('../../dist/cli.js');
export const isNative = !program.endsWith('.js');
/** How to start the program under test. */
export const command = isNative
	? { program, prefix: [] }
	: { program: process.execPath, prefix: [program] };
/** The separate program for MCP clients, which only the npm package has. */
export const server = { program: process.execPath, prefix: [at('../../dist/mcp-server.js')] };

/** Reason to skip tests that pin the clock: nothing can be loaded into a static executable. */
export const clockIsFixed =
	process.env.GRIMOIRE_CLI_STATIC !== undefined && 'a static executable has only the real clock';

export interface CliOptions {
	input?: string | Uint8Array;
	/** What the program writes to instead of a pipe. */
	stdout?: number;
	cwd?: string;
	env?: Record<string, string | undefined>;
	/** Pins the wall clock; the native binary needs the library built by `dune build @clock`. */
	now?: number;
}
export interface CliResult {
	code: number | null;
	out: string;
	err: string;
}

function frozen(now: number): Record<string, string | undefined> {
	const library = at('../../_build/default/test/frozen_clock.so');
	const clock = isNative
		? { DYLD_INSERT_LIBRARIES: library, LD_PRELOAD: library }
		: { NODE_OPTIONS: `--import=${new URL('../parity/frozen_clock.mjs', import.meta.url).href}` };
	return { ...clock, GRIMOIRE_TEST_NOW: String(now) };
}

export function runCli(args: readonly string[], options: CliOptions = {}): Promise<CliResult> {
	const { input = '', stdout = 'pipe', cwd = process.cwd(), env = {}, now } = options;
	return new Promise((resolve, reject) => {
		const child = spawn(command.program, [...command.prefix, ...args], {
			cwd,
			env: { ...process.env, ...(now === undefined ? {} : frozen(now)), ...env },
			stdio: ['pipe', stdout, 'pipe'],
		});
		const result: CliResult = { code: null, out: '', err: '' };
		child.stdout?.setEncoding('utf8').on('data', (text) => {
			result.out += text;
		});
		child.stderr?.setEncoding('utf8').on('data', (text) => {
			result.err += text;
		});
		child.on('error', reject);
		child.on('close', (code) => resolve({ ...result, code }));
		// A command that needs no input may exit first.
		child.stdin?.on('error', () => {});
		child.stdin?.end(input);
	});
}

/** Where a command keeps its state. */
export interface State {
	root: string;
	db?: string;
	gitDir?: string;
}
/** The arguments that make a command use the state of a test and nothing else. */
export const on = (state: State, args: readonly string[]): string[] => [
	...args,
	'--root',
	state.root,
	'--db',
	state.db ?? ':memory:',
	...(state.gitDir === undefined ? [] : ['--git-dir', state.gitDir]),
];
export const runOn = (state: State, args: readonly string[], options: CliOptions = {}) =>
	runCli(on(state, args), options);

/** Why a test that needs a terminal cannot run here. */
export const noTerminal =
	process.platform === 'win32' && 'the pseudo-terminal of script(1) is needed';

/** What a command writes to a terminal: both of its output streams, one after the other. */
export async function runInTerminal(
	args: readonly string[],
	{ cwd = process.cwd(), env = {}, now }: CliOptions = {},
): Promise<string> {
	// Passed on through env(1), because macOS takes some variables away from programs like script(1).
	const set = Object.entries({ ...(now === undefined ? {} : frozen(now)), ...env });
	const given = set.flatMap(([name, value]) => (value === undefined ? [] : [`${name}=${value}`]));
	const words = ['env', ...given, command.program, ...command.prefix, ...args];
	const quoted = words.map((word) => `'${word.replaceAll("'", `'\\''`)}'`).join(' ');
	const line =
		process.platform === 'linux' ? ['-qefc', quoted, '/dev/null'] : ['-q', '/dev/null', ...words];
	return new Promise((resolve, reject) => {
		const child = spawn('script', line, {
			cwd,
			env: process.env,
			stdio: ['ignore', 'pipe', 'inherit'],
		});
		let text = '';
		child.stdout.setEncoding('utf8').on('data', (chunk) => {
			text += chunk;
		});
		child.on('error', reject);
		child.on('close', () => resolve(text.replace('^D\b\b', '').replaceAll('\r\n', '\n')));
	});
}
