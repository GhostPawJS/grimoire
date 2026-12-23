import { check } from '#melange/mcp_api.js';
import { serveGrimoireMcp } from './mcp.js';

const args = process.argv.slice(2);
let dbPath;
for (let index = 0; index < args.length; index++) {
	if (args[index] === '-q' || args[index] === '--quiet') continue;
	if (args[index] !== '--db' || !args[index + 1])
		throw new Error('Usage: mcp-server [--db <path>] [-q]');
	dbPath = args[++index];
}
const options = dbPath === undefined ? {} : { dbPath };
const refusal = check(options);
if (refusal === undefined) await serveGrimoireMcp(options);
else {
	process.stderr.write(`${refusal}\n`);
	process.exitCode = 2;
}
