/**
 * Unit access to the transpiled OCaml core, below the published surface.
 * Each export only converts between JavaScript values and OCaml's lists, options and variants.
 */
import './sandbox.ts';
import * as grimoire from '@ghostpaw/grimoire';
import { createGrimoireMcpServer, type JsonSchema } from '@ghostpaw/grimoire/mcp';
import type {
	DiscoveredSkill,
	GrimoireDb,
	IndexEntry,
	SpellFiles,
	ToolFailure,
	ToolWarning,
} from './api.ts';

export class CliRefusal extends Error {
	readonly errorCode: string | undefined;
	readonly exitCode = 2;
	constructor(message: string | undefined, code: string | undefined) {
		super(message);
		this.errorCode = code;
	}
}
/** The modules below have error classes of their own; tests know those of the package. */
const known = (error: unknown): unknown => {
	const refusal = error as { MEL_EXN_ID?: string; message?: string; code?: string };
	if (
		refusal?.MEL_EXN_ID?.startsWith('Opening.Refused') ||
		refusal?.MEL_EXN_ID?.includes('Refused')
	)
		return new CliRefusal(refusal.message, refusal.code);
	const published = (grimoire as Record<string, unknown>)[(error as Error)?.name];
	if (error instanceof Error && typeof published === 'function')
		Object.setPrototypeOf(error, published.prototype);
	return error;
};
// biome-ignore lint/suspicious/noExplicitAny: the output of the compiler has no types
const load = async (name: string): Promise<Record<string, any>> => {
	const module = await import(
		new URL(`../../_build/default/js/dist/js/${name}.js`, import.meta.url).href
	);
	const wrap = (value: unknown) =>
		typeof value !== 'function'
			? value
			: (...inputs: unknown[]) => {
					try {
						return value(...inputs);
					} catch (error) {
						throw known(error);
					}
				};
	return Object.fromEntries(Object.entries(module).map(([key, value]) => [key, wrap(value)]));
};
const args = await load('args');
const cli = await load('cli');
const clusters = await load('clusters');
const codec = await load('codec');
const completion = await load('completion');
const frontmatter = await load('frontmatter');
const git = await load('git');
const gitDirectory = await load('git_dir');
const given = await load('given');
const http = await load('http');
const jsonSchema = await load('json_schema');
const lock = await load('lock');
const manual = await load('manual');
const notes = await load('notes');
const opening = await load('opening');
const patience = await load('patience');
const safePath = await load('safe_path');
const scouting = await load('scouting');
const skill = await load('skill');
const spell = await load('spell');
const spellIndex = await load('spell_index');
const surface = await load('surface');
const tool = await load('tool');
const tools = await load('tools');
const trigram = await load('trigrams');
const version = await load('version');
const writeState = await load('write_state');

type List<T> = 0 | { hd: T; tl: List<T> };
const toList = <T>(items: readonly T[]): List<T> =>
	items.reduceRight<List<T>>((tl, hd) => ({ hd, tl }), 0);
const toArray = <T>(list: List<T>): T[] => {
	const items: T[] = [];
	for (let rest = list; rest; rest = rest.tl) items.push(rest.hd);
	return items;
};
export const grimoireVersion: string = version.current;

// Git
interface Context {
	root: string;
	gitDir?: string | undefined;
}
const repository = ({ root, gitDir }: Context) => ({ root, git_dir: gitDir });
export const resolveGitDir = (root: string, gitDir?: string): string =>
	gitDirectory.resolve(root, gitDir);
export const execGit = (context: Context, argv: readonly string[]): string =>
	git
		.work(undefined, repository(context), resolveGitDir(context.root, context.gitDir), toList(argv))
		.trim();
export const withGitLock = <T>(gitDir: string, run: () => T): T => lock.with_(gitDir, run);
export const recordWrite = (context: Context, path: string, content: string): void =>
	writeState.record(resolveGitDir(context.root, context.gitDir), path, content);
export const isDirectEdit = (context: Context, path: string): boolean =>
	toArray(writeState.direct_edits(repository(context), toList([path]))).length > 0;

// Paths
export const parseSpellPath = (path: string, strict = false): [string, string] =>
	safePath.parse(strict, path);
export const assertSpellName = (name: string): void => safePath.check_name(name);
export const assertChapter = (chapter: string): void => safePath.check_chapter(chapter);
export const resolveInsideRoot = (root: string, ...segments: string[]): string =>
	safePath.inside(root, segments.join('/'));
export const validateStagingPaths = (root: string, paths: string[]): void =>
	safePath.check_files(root, toList(paths));

// Spells and notes
export const frontmatterWarnings = (yaml: string): string[] =>
	toArray(frontmatter.warnings(false, yaml));
export const discoverSpells = (root: string): { path: string; chapter: string; name: string }[] =>
	toArray(spell.discover(root));
export const assertSpellExists = (root: string, path: string): void =>
	spell.check_exists(root, path);
export const scanSpellDir = (folder: string): SpellFiles => {
	const files = spell.read_files(folder);
	return {
		scripts: toArray(files.scripts),
		references: toArray(files.references),
		assets: toArray(files.assets),
	};
};
export const assertNoteIds = (db: GrimoireDb, ids: number[]): void =>
	notes.check_ids(db, toList(ids));
export const trigrams = (text: string): Set<string> => trigram.of_text(text);
export const trigramJaccard = (a: string, b: string): number =>
	trigram.similarity(trigram.of_text(a), trigram.of_text(b));
export const bigrams = (text: string): string[] => toArray(clusters.bigrams(text));
export const topBigrams = (texts: string[], limit?: number): string[] =>
	toArray(clusters.top_terms(limit, toList(texts)));
interface Entry {
	place: { path: string };
}
export const scoreSearch = (root: string, _entries: IndexEntry[], query: string) =>
	toArray<[Entry, number]>(
		spellIndex.search(spellIndex.build(undefined, repository({ root })), query),
	).map(([entry, score]) => ({
		...(codec.entry(entry) as IndexEntry),
		score,
	}));

// Sources
export const cloneRepo = async (url: string, target: string, ref?: string): Promise<void> =>
	scouting.clone(url, target, ref);
export const downloadTarball = async (url: string, target: string): Promise<void> =>
	http.run(scouting.download(url, target));
export const scanStaging = (folder: string, options?: { strict?: boolean }): DiscoveredSkill[] =>
	toArray(scouting.find_skills(options?.strict, folder)).map((found) => codec.skill(found));

// Tools
export const validateInput = (declared: JsonSchema, value: unknown): string[] =>
	toArray(jsonSchema.validate(undefined, given.schema(declared), value));
export const validateToolInput = (
	declared: JsonSchema,
	value: unknown,
): ToolFailure | undefined => {
	const refused = tool.invalid_input(given.schema(declared), value);
	return refused && tool.to_json(refused);
};
export const sharedGitWarning = (context: Context): ToolWarning[] =>
	toArray(
		tools.shared_git_warning({
			repository: repository(context),
			db: undefined,
			has_own_git_dir: isExplicit.has(context),
		}),
	).map((warning) => tool.warning_json(warning));

// Opening databases
interface Options {
	dbPath?: string;
	db?: GrimoireDb;
	root?: string;
	gitDir?: string;
}
const placesOf = ({ dbPath, root, gitDir }: Options) => ({ db: dbPath, root, git_dir: gitDir });
const isExplicit = new WeakSet<object>();
export const openGrimoireDb = async (path: string): Promise<GrimoireDb> =>
	opening.open_database(path);
export const openGrimoireContext = async (
	options: Options = {},
): Promise<{ root: string; db: GrimoireDb; gitDir: string }> => {
	const opened = options.db
		? opening.on_database(placesOf(options), options.db)
		: opening.open_(placesOf(options));
	const context = {
		root: opened.repository.root,
		db: opened.db,
		gitDir: opened.repository.git_dir,
	};
	if (opened.has_own_git_dir) isExplicit.add(context);
	return context;
};
export const resolveGrimoireDbPath = (options: Options = {}): string =>
	opening.database(placesOf(options));
export const resolveGrimoireRoot = (options: Options = {}): string =>
	opening.root(placesOf(options));
export const describeState = (options: Options = {}): string => cli.state(placesOf(options));
/** Executes a statement as often as another process is in the way. */
export const runPatiently = (exec: (sql: string) => void, sql: string): void =>
	patience.run(exec, () => exec(sql));

// Command line
export interface CliArgument {
	name: string;
	type: 'string' | 'integer' | 'boolean';
	short?: string;
	enum?: string[];
	repeated?: boolean;
	required?: boolean;
	file?: boolean;
}
export interface CliSpec {
	flags?: CliArgument[];
	positionals?: CliArgument[];
}
const declared = (spec: CliSpec) => {
	const declare = (argument: CliArgument) => ({
		name: argument.name,
		kind: ['string', 'integer', 'boolean'].indexOf(argument.type),
		shown: argument.type,
		repeated: argument.repeated ?? false,
		description: '',
		enum: toList(argument.enum ?? []),
		file: argument.file ?? false,
		parse: undefined,
	});
	const all = [...(spec.flags ?? []), ...(spec.positionals ?? [])];
	return {
		command: 'test',
		about: '',
		flags: toList((spec.flags ?? []).map(declare)),
		positionals: toList((spec.positionals ?? []).map(declare)),
		required: toList(all.filter((argument) => argument.required).map(({ name }) => name)),
	};
};
export const parseCliArgs = (argv: string[], spec: CliSpec): Record<string, unknown> =>
	Object.fromEntries(toArray<[string, unknown]>(args.parse(toList(argv), declared(spec))));
export const renderCliHelp = (spec: CliSpec): string => args.help(declared(spec));
export const readFileValue = (raw: string, name: string): string => args.read_file(raw, name);
export const parseCliTime = (raw: string): number => surface.parse_time(raw);
export const parseNoteContent = (raw: string): string => surface.parse_note(raw);
export const cliCompletion = (shell: string): string => completion.script(shell);
/** Every command: its words, the tool behind it and the input that it fixes. */
export const cliCommands = (): { path: string; tool: string; fixed: Record<string, string> }[] =>
	toArray<{ tool: { name: string }; fixed?: [string, string] }>(surface.commands).map(
		(command) => ({
			path: surface.path_name(command),
			tool: command.tool.name,
			fixed: command.fixed ? { [command.fixed[0]]: command.fixed[1] } : {},
		}),
	);

// The skill for agents
export const renderSkillMarkdown = (): string => skill.markdown();
export const renderGrimoireSkillCommand = (argv: string[]): string => skill.command(toList(argv));
export const toolExample = (name: string): unknown => skill.example(name);

// What MCP clients are told about the tools
export interface ListedTool {
	name: string;
	description: string;
	inputSchema: JsonSchema;
	annotations: { readOnlyHint: boolean; openWorldHint: boolean; destructiveHint: boolean };
}
export const listMcpTools = async (): Promise<ListedTool[]> => {
	const server = createGrimoireMcpServer({ dbPath: '/nonexistent/listing opens nothing.db' });
	await server.handleMessage({
		jsonrpc: '2.0',
		id: 0,
		method: 'initialize',
		params: { protocolVersion: '2025-11-25' },
	});
	const response = await server.handleMessage({ jsonrpc: '2.0', id: 1, method: 'tools/list' });
	return (response as { result: { tools: ListedTool[] } }).result.tools;
};

/** The commands of the cheat sheet, split into words as a shell does it. */
export const cheatCommands = (): string[][] =>
	(manual.cheat_sheet as string)
		.split('\n')
		.filter((line) => line.startsWith('ghostpaw-grimoire '))
		.map((line) =>
			(line.match(/'[^']*'|\S+/g) ?? []).slice(1).map((word) => word.replace(/^'(.*)'$/, '$1')),
		);
