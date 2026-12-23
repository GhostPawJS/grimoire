/** The `@ghostpaw/grimoire/mcp` entry: the Model Context Protocol server. */
import type { Readable, Writable } from 'node:stream';
import type { GrimoireDb } from './database.ts';

interface JsonSchema {
	pattern?: string | undefined;
	maxLength?: number | undefined;
	type?: string | readonly string[] | undefined;
	description?: string | undefined;
	properties?: Record<string, JsonSchema> | undefined;
	required?: readonly string[] | undefined;
	enum?: readonly unknown[] | undefined;
	items?: JsonSchema | undefined;
	oneOf?: readonly JsonSchema[] | undefined;
}

interface SurfaceTool<TCtx> {
	name: string;
	example?: Record<string, unknown>;
	cli?: {
		noun?: string;
		valueParsers?: Record<string, (raw: string) => unknown>;
		/** Input properties whose CLI value may be `@path`, `@-` or `@@text`; every other value is literal. */
		fileArgs?: readonly string[];
		verb: string;
		positionals?: string[];
		action?: {
			property: string;
			flags?: Record<string, string[]>;
			descriptions?: Record<string, string>;
			verbs?: Record<string, string>;
			positionals?: Record<string, string[]>;
		};
	};
	title?: string;
	description: string;
	inputSchema: JsonSchema & {
		type: 'object';
	};
	whenToUse?: string;
	whenNotToUse?: string;
	readOnly?: boolean;
	sideEffects?: string;
	handler(ctx: TCtx, input: Record<string, unknown>): unknown | Promise<unknown>;
}

interface ToolAnnotations {
	readOnlyHint: boolean;
	destructiveHint: boolean;
	idempotentHint: boolean;
	openWorldHint: boolean;
}

interface JsonRpcRequest {
	jsonrpc: '2.0';
	id?: string | number | null;
	method: string;
	params?: Record<string, unknown>;
}

interface JsonRpcError {
	code: number;
	message: string;
	data?: unknown;
}

type JsonRpcResponse = {
	jsonrpc: '2.0';
	id: string | number | null;
} & (
	| {
			result: object;
	  }
	| {
			error: JsonRpcError;
	  }
);

interface McpServer {
	handleMessage(msg: unknown): Promise<object | undefined>;
	handleLine(line: string): Promise<string | undefined>;
}

declare function isErrorResult(result: unknown): boolean;

declare const MCP_LATEST_PROTOCOL_VERSION = '2026-07-28';

declare const MCP_SUPPORTED_PROTOCOL_VERSIONS: readonly [
	'2026-07-28',
	'2025-11-25',
	'2025-06-18',
	'2025-03-26',
	'2024-11-05',
];

interface McpServerOptions<TCtx> {
	name: string;
	version: string;
	title?: string;
	description?: string;
	instructions?: string;
	tools: readonly SurfaceTool<TCtx>[];
	context: () => TCtx | Promise<TCtx>;
	/** Override context for a call without opening or caching the default context. */
	contextForCall?: (
		tool: SurfaceTool<TCtx>,
		input: Record<string, unknown>,
	) => TCtx | Promise<TCtx> | undefined;
	annotations?: (tool: SurfaceTool<TCtx>) => ToolAnnotations;
	isErrorResult?: (result: unknown) => boolean;
}

declare function createMcpServer<TCtx>(options: McpServerOptions<TCtx>): McpServer;

declare function serveMcpStdio(
	server: McpServer,
	options?: {
		input?: Readable;
		output?: Writable;
	},
): Promise<void>;

declare const grimoireMcpInstructions: string;

/** A server on the caller's connection, or on its own database file. */
declare function createGrimoireMcpServer(options?: {
	db?: GrimoireDb;
	dbPath?: string;
	root?: string;
	gitDir?: string;
}): McpServer;

/** Serves a grimoire over standard input and output until the input ends. */
declare function serveGrimoireMcp(options?: {
	db?: GrimoireDb;
	dbPath?: string;
	root?: string;
	gitDir?: string;
}): Promise<void>;

export type {
	JsonRpcError,
	JsonRpcRequest,
	JsonRpcResponse,
	JsonSchema,
	McpServer,
	McpServerOptions,
	SurfaceTool,
	ToolAnnotations,
};
export {
	MCP_LATEST_PROTOCOL_VERSION,
	MCP_SUPPORTED_PROTOCOL_VERSIONS,
	createGrimoireMcpServer,
	createMcpServer,
	grimoireMcpInstructions,
	isErrorResult,
	serveGrimoireMcp,
	serveMcpStdio,
};
