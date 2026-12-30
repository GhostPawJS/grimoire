import { defaultGrimoireDb } from './surface/default_grimoire_db.ts';

const args = process.argv.slice(2);
let readOnly = false;
let dbPath: string | undefined;
for (let i = 0; i < args.length; i++) {
	if (args[i] === '--read-only') {
		readOnly = true;
		continue;
	}
	if (args[i] === '-q' || args[i] === '--quiet') continue;
	if (args[i] !== '--db' || !args[i + 1])
		throw new Error('Usage: mcp-server [--db <path>] [-q] [--read-only]');
	dbPath = args[++i];
}

import { serveGrimoireMcp } from './surface/serve_grimoire_mcp.ts';

try {
	defaultGrimoireDb(dbPath);
} catch (error) {
	process.stderr.write(`${(error as Error).message}\n`);
	process.exitCode = 2;
}
if (!process.exitCode)
	await serveGrimoireMcp({ readOnly, ...(dbPath === undefined ? {} : { dbPath }) });
