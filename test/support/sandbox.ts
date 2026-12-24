/**
 * Keeps the tests and all programs they start away from the spells, the history and the notes of
 * whoever runs them: the home folder is an empty one, and nothing is set in the environment.
 */
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const home = mkdtempSync(join(tmpdir(), 'grimoire-home-'));
process.on('exit', () => rmSync(home, { recursive: true, force: true }));
for (const name of Object.keys(process.env))
	if (name.toUpperCase().startsWith('GHOSTPAW_')) delete process.env[name];
process.env.HOME = home;
process.env.USERPROFILE = home;
