/**
 * One session of all command lines in `../parity/cli_fixed.mjs`. Its complete output was recorded
 * from release 0.7.4 (`recorded_cli.json`). Record again, from the program that `GRIMOIRE_CLI`
 * names, with `node --experimental-strip-types test/surface/recorded_sessions.ts`.
 */
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import lines from '../parity/cli_fixed.mjs';
import { type CliResult, runCli } from '../support/cli.ts';
import { tmpdir } from '../support/tmpdir.ts';

export const session = lines;

const files = {
	'SKILL.md': '---\nname: from-file\ndescription: From a file\n---\nBody\n',
	'skills/one/SKILL.md': '---\nname: one\ndescription: First skill\n---\n# One\n',
	'skills/one/scripts/run.sh': 'echo one\n',
	'skills/two/SKILL.md': '---\nname: two\ndescription: Second\nlicense: MIT\n---\n# Two\n',
	'skills/bad/SKILL.md': '# No frontmatter\n',
};

/** Runs the session in a folder of its own, at a fixed time that advances by hours. */
export async function play(): Promise<CliResult[]> {
	const home = mkdtempSync(join(tmpdir(), 'grimoire-session-'));
	try {
		for (const [path, text] of Object.entries(files)) {
			mkdirSync(dirname(join(home, path)), { recursive: true });
			writeFileSync(join(home, path), text);
		}
		const version = (await runCli(['--version', '--short'])).out.trim();
		// What differs between machines, builds and releases.
		const scrub = (text: string) =>
			text
				.replaceAll(home, '<home>')
				.replaceAll(version, '<version>')
				.replace(/\((npm|binary, [a-z0-9-]+)\)/g, '(<variant>)')
				.replace(/"variant": ?"\w+"/g, '<variant>')
				.replace(/"target": ?("[\w-]+"|null)/g, '<target>');
		const results: CliResult[] = [];
		let now = 1_780_000_000_000;
		for (const [args, input = '', env = {}] of session) {
			now += 10_000_000;
			const date = `${now / 1000} +0000`;
			const { code, out, err } = await runCli(args, {
				input,
				now,
				cwd: home,
				env: {
					HOME: home,
					TZ: 'Europe/Berlin',
					GIT_CONFIG_GLOBAL: undefined,
					GIT_AUTHOR_DATE: date,
					GIT_COMMITTER_DATE: date,
					GHOSTPAW_QUIET: undefined,
					GHOSTPAW_GRIMOIRE_DB: undefined,
					GHOSTPAW_GRIMOIRE_ROOT: undefined,
					GHOSTPAW_GRIMOIRE_GIT_DIR: undefined,
					...env,
				},
			});
			results.push({ code, out: scrub(out), err: scrub(err) });
		}
		return results;
	} finally {
		rmSync(home, { recursive: true });
	}
}

if (process.argv[1] === fileURLToPath(import.meta.url))
	writeFileSync(
		fileURLToPath(new URL('./recorded_cli.json', import.meta.url)),
		`${JSON.stringify(await play())}\n`,
	);
