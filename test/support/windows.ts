import child from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

// Windows as far as the library sees it: paths with backslashes, a PATH with semicolons. Drive C is
// a folder made here, and any path that is not on this drive is an error, so nothing leaves it.

const { win32 } = path;

export function emulateWindows() {
	const drive = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'grimoire-windows-')));
	const outward = (given: string) => {
		const clean = win32.normalize(given);
		if (!/^C:\\/i.test(clean)) throw new Error(`${given} is not on drive C`);
		return drive + clean.slice(2).replaceAll('\\', '/');
	};
	const inward = (real: string) => {
		if (real !== drive && !real.startsWith(`${drive}/`)) throw new Error(`${real} is outside`);
		return `C:${real.slice(drive.length).replaceAll('/', '\\') || '\\'}`;
	};
	type Call = (...rest: unknown[]) => unknown;
	const calls = fs as unknown as Record<string, Call>;
	const one = (name: string): Call => {
		return (at, ...rest) => (calls[name] as Call)(outward(String(at)), ...rest);
	};
	const two = (name: string): Call => {
		return (from, to, ...rest) =>
			(calls[name] as Call)(outward(String(from)), outward(String(to)), ...rest);
	};
	const files: Record<string, unknown> = {
		realpathSync: Object.assign((at: string) => inward(fs.realpathSync(outward(at))), {
			native: (at: string) => inward(fs.realpathSync.native(outward(at))),
		}),
		mkdtempSync: (at: string) => inward(fs.mkdtempSync(outward(at))),
		readlinkSync: (at: string) => inward(fs.readlinkSync(outward(at))),
	};
	for (const name of ['lstatSync', 'statSync', 'readdirSync', 'readFileSync', 'writeFileSync'])
		files[name] = one(name);
	for (const name of ['appendFileSync', 'mkdirSync', 'rmSync', 'chmodSync', 'existsSync'])
		files[name] = one(name);
	for (const name of ['renameSync', 'copyFileSync', 'symlinkSync', 'linkSync'])
		files[name] = two(name);
	const spawnSync = (name: string, given: string[], options: child.SpawnSyncOptions) => {
		const env = { ...options.env, PATH: realPath, GIT_CONFIG_GLOBAL: '/dev/null' };
		const isPath = (text: string) => /^C:\\/.test(text);
		return child.spawnSync(
			name,
			given.map((argument) => (isPath(argument) ? outward(argument) : argument)),
			{ ...options, env },
		);
	};
	const replaced: Record<string, unknown> = {
		'node:path': win32,
		'node:fs': files,
		'node:child_process': { spawnSync },
		'node:os': { homedir: () => 'C:\\Users\\me', tmpdir: () => 'C:\\Temp' },
	};
	const realPath = process.env.PATH;
	const { getBuiltinModule, cwd } = process;
	process.getBuiltinModule = ((name: string) =>
		replaced[name] ?? getBuiltinModule(name)) as typeof process.getBuiltinModule;
	process.cwd = () => 'C:\\work';
	process.env.PATH = 'C:\\Windows\\system32;C:\\Program Files\\Git\\cmd';
	for (const folder of ['C:\\work', 'C:\\Temp', 'C:\\Users\\me'])
		fs.mkdirSync(outward(folder), { recursive: true });
	return {
		/** Where a path of the drive really is. */
		real: outward,
		restore() {
			process.getBuiltinModule = getBuiltinModule;
			process.cwd = cwd;
			process.env.PATH = realPath;
			fs.rmSync(drive, { recursive: true, force: true });
		},
	};
}
