import { serveMcpStdio } from '../surfaces/mcp_stdio.ts';
import { defaultGrimoireDb } from './default_grimoire_db.ts';
import { grimoireOwnedMcpServer, type ServerOptions } from './grimoire_owned_mcp_server.ts';

export async function serveGrimoireMcp(options: ServerOptions = {}): Promise<void> {
	if (!options.db) defaultGrimoireDb(options.dbPath);
	const { server, close } = grimoireOwnedMcpServer(options);
	try {
		await serveMcpStdio(server);
	} finally {
		await close();
	}
}
