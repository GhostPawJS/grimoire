import { run } from '#melange/main.js';
import { serveGrimoireMcp } from './mcp.js';

run((dbPath) => serveGrimoireMcp({ dbPath }));
