import type { GrimoireDb } from '../database.ts';
import { createMcpServer } from '../surfaces/mcp_server.ts';
import { defaultGrimoireDb } from './default_grimoire_db.ts';
import { grimoireMcpOptions } from './grimoire_mcp_options.ts';
import { openGrimoireContext, openInspectContext } from './open_grimoire_context.ts';
import { openGrimoireDb } from './open_grimoire_db.ts';
import { resolveGrimoireDbPath } from './resolve_grimoire_db_path.ts';

export interface ServerOptions {
	db?: GrimoireDb;
	dbPath?: string;
	root?: string;
	gitDir?: string;
	readOnly?: boolean;
}

export function grimoireOwnedMcpServer(options: ServerOptions = {}) {
	let memory: Promise<GrimoireDb> | undefined;
	let noticed = false;
	const config = grimoireMcpOptions(() => ({ root: '' }));
	const tools = config.tools.map((tool) => ({
		...tool,
		async handler(_: unknown, input: Record<string, unknown>) {
			if (options.readOnly && !tool.readOnly) throw new Error('--read-only refuses writes');
			if (!noticed && !options.db) {
				defaultGrimoireDb(options.dbPath, true);
				noticed = true;
			}
			let db = options.db;
			if (!db && (options.dbPath ?? resolveGrimoireDbPath()) === ':memory:') {
				memory ??= openGrimoireDb(':memory:');
				db = await memory;
				if (options.readOnly) db.exec('PRAGMA query_only=ON');
			}
			const opts = db ? { ...options, db } : options;
			const ctx =
				tool.name === 'inspect_grimoire_item' && !options.readOnly
					? await openInspectContext(opts)
					: await openGrimoireContext({ ...opts, readOnly: !!tool.readOnly });
			try {
				return await tool.handler(ctx, input);
			} finally {
				if (!db) ctx.db.close();
			}
		},
	}));
	const server = createMcpServer(
		options.db && !options.readOnly
			? grimoireMcpOptions(() => openGrimoireContext(options))
			: { ...config, tools },
	);
	return { server, close: async () => (await memory)?.close() };
}
