import { grimoireOwnedMcpServer, type ServerOptions } from './surface/grimoire_owned_mcp_server.ts';

export { grimoireMcpInstructions } from './surface/grimoire_mcp_instructions.ts';
export { serveGrimoireMcp } from './surface/serve_grimoire_mcp.ts';
export type { McpServerOptions } from './surfaces/mcp_server.ts';
export {
	createMcpServer,
	MCP_LATEST_PROTOCOL_VERSION,
	MCP_SUPPORTED_PROTOCOL_VERSIONS,
} from './surfaces/mcp_server.ts';
export { serveMcpStdio } from './surfaces/mcp_stdio.ts';
export type * from './surfaces/surface_types.ts';

export function createGrimoireMcpServer(options: ServerOptions = {}) {
	return grimoireOwnedMcpServer(options).server;
}
export { openGrimoireContext } from './surface/open_grimoire_context.ts';
export { openGrimoireDb } from './surface/open_grimoire_db.ts';
