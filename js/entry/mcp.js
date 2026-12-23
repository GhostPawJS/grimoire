import { own } from '#melange/mcp_api.js';
import { serveMcpStdio } from './stdio.js';

export {
	grimoireMcpInstructions,
	createGrimoireMcpServer,
	createMcpServer,
	latest as MCP_LATEST_PROTOCOL_VERSION,
	supported as MCP_SUPPORTED_PROTOCOL_VERSIONS,
} from '#melange/mcp_api.js';
export { serveMcpStdio };

/** Serves a grimoire over standard input and output until the input ends. */
export async function serveGrimoireMcp(options = {}) {
	const [server, close] = own(options);
	try {
		await serveMcpStdio(server);
	} finally {
		close();
	}
}
