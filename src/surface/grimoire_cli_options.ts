import { join, resolve } from 'node:path';
import type { ToolCliOptions } from '../surfaces/cli.ts';
import { jsonLine } from '../surfaces/json_line.ts';
import type { GrimoireToolContext } from '../tools/tool_metadata.ts';
import { grimoireVersion } from '../version.ts';
import { defaultGrimoireDb } from './default_grimoire_db.ts';
import { grimoireSurfaceTools } from './grimoire_surface_tools.ts';
import { noteCliCommands } from './note_cli_commands.ts';
import { openGrimoireContext, openInspectContext } from './open_grimoire_context.ts';
import { grimoireSchemaChange, openGrimoireDb } from './open_grimoire_db.ts';
import { renderGrimoireSkillCommand } from './render_grimoire_skill_command.ts';
import { resolveGrimoireDbPath } from './resolve_grimoire_db_path.ts';
import { resolveGrimoireRoot } from './resolve_grimoire_root.ts';
import { serveGrimoireMcp } from './serve_grimoire_mcp.ts';

function contextOptions(options: {
	db?: string;
	root?: string;
	gitDir?: string;
	readOnly?: boolean;
}) {
	return {
		...(options.readOnly ? { readOnly: true } : {}),
		...(options.db === undefined ? {} : { dbPath: options.db }),
		...(options.root === undefined ? {} : { root: options.root }),
		...(options.gitDir === undefined ? {} : { gitDir: options.gitDir }),
	};
}

export const grimoireCliOptions: ToolCliOptions<GrimoireToolContext> = {
	bin: 'ghostpaw-grimoire',
	version: grimoireVersion,
	description: 'Local procedural knowledge',
	defaultDbPath: defaultGrimoireDb,
	describeDb: (options) => {
		const root = resolveGrimoireRoot(options);
		return `State: DB ${resolveGrimoireDbPath(options.db ? { flag: options.db } : {})}\nRoot ${root}\nGit ${resolve(options.gitDir ?? (process.env.GHOSTPAW_GRIMOIRE_GIT_DIR || undefined) ?? join(root, '.grimoire-git'))}\nEnvironment: GHOSTPAW_GRIMOIRE_DB, GHOSTPAW_GRIMOIRE_ROOT, GHOSTPAW_GRIMOIRE_GIT_DIR\nDefault DB notice: stderr; suppress with -q/--quiet or GHOSTPAW_QUIET=1. GHOSTPAW_GRIMOIRE_REQUIRE_EXPLICIT=1 refuses default DB and bare hone; pass spell paths or --all.`;
	},
	tools: grimoireSurfaceTools,
	cliOnly: noteCliCommands,
	formatResult: (result, tool, _input, _quiet, compact) => {
		if (compact && tool.name === 'inspect_grimoire_item' && (result as { ok?: boolean }).ok) {
			const record = result as {
				data: { spell: { content?: string; body?: string }; history?: unknown[] };
				[key: string]: unknown;
			};
			const { content: _content, body: _body, ...spell } = record.data.spell;
			const history = record.data.history ?? [];
			return `${JSON.stringify({ ...record, data: { ...record.data, spell, history: undefined, historyCount: history.length, lastCommit: history[0] ?? null } })}\n`;
		}
		if (tool.readOnly) return jsonLine(result, compact);
		const record = result as {
			summary: string;
			outcome?: string;
			data?: { commitHash?: string; rollbackHash?: string };
		};
		const data = record.data;
		const hash = data?.commitHash || data?.rollbackHash;
		return `${record.summary}\n${hash ? `${data?.commitHash && record.outcome !== 'no_op' ? 'commit' : 'rollback'} ${hash.slice(0, 8)}\n` : ''}`;
	},
	openContext: async (options, report) => {
		const path = options.db ?? resolveGrimoireDbPath();
		// CLI memory reads start with an empty, usable Grimoire and no filesystem state.
		if (options.readOnly && path === ':memory:') {
			const db = await openGrimoireDb(path);
			db.exec('PRAGMA query_only=ON');
			return openGrimoireContext({ ...contextOptions(options), db });
		}
		const open = options.recordRead ? openInspectContext : openGrimoireContext;
		const ctx = options.migrate
			? { root: '', db: await openGrimoireDb(path) }
			: await open(contextOptions(options));
		const change = ctx.db && grimoireSchemaChange.get(ctx.db);
		if (change) report?.(...change);
		return ctx;
	},
	closeContext: (ctx) => ctx.db?.close(),
	commands: {
		mcp: async (options) => {
			await serveGrimoireMcp({
				...contextOptions(options),
			});
		},
		skill: async (args) => {
			return renderGrimoireSkillCommand(args);
		},
	},
};
