import { pendingSealPaths } from '../git/seal.ts';
import { errorMessage } from '../lib/error_message.ts';
import type { ToolCliOptions } from './cli.ts';
import {
	type CliArgument,
	type CliSpec,
	CliUsageError,
	parseCliArgs,
	readFileValue,
	renderCliHelp,
	renderCliUsage,
} from './cli_args.ts';
import { cliCompletion } from './cli_completion.ts';
import { cliErrorCode } from './cli_error_code.ts';
import { cliFlagName, cliPropertyName } from './cli_names.ts';
import { cliVersionOutput } from './cli_version.ts';
import { jsonLine } from './json_line.ts';
import { readCliStdin } from './read_cli_stdin.ts';
import type { JsonSchema, SurfaceTool } from './surface_types.ts';
import { validateInput } from './validate_input.ts';

const updateFlags: CliArgument[] = [
	{ name: 'replace', type: 'array', file: true, description: 'Exact text; repeat with --with.' },
	{ name: 'with', type: 'array', file: true, description: 'Replacement text.' },
	{ name: 'append-section', type: 'string', description: 'New section heading.' },
	{ name: 'body', type: 'string', file: true, description: 'Section body.' },
];
const isUpdateFlag = (flag: string | undefined) =>
	updateFlags.some((arg) => flag === `--${arg.name}`);

export function cliCommands<T>(tools: readonly SurfaceTool<T>[]) {
	return tools.flatMap((tool) => {
		const split = tool.name.indexOf('_');
		const cli = tool.cli ?? { noun: tool.name.slice(split + 1), verb: tool.name.slice(0, split) };
		const action =
			cli.action ??
			(tool.inputSchema.properties?.action?.enum ? { property: 'action' } : undefined);
		const actions = action
			? (tool.inputSchema.properties?.[action.property]?.enum ?? [])
			: [undefined];
		return actions.flatMap((value) => {
			const verb =
				value === undefined ? cli.verb : (action?.verbs?.[String(value)] ?? String(value));
			const command = {
				tool,
				description: action?.descriptions?.[String(value)] ?? tool.description,
				path: [cli.noun, verb].filter(Boolean).join(' '),
				fixed: action && value !== undefined ? { [action.property]: value } : {},
				positionals: action?.positionals?.[String(value)] ?? cli.positionals ?? [],
				flags: action?.flags?.[String(value)],
			};
			return tool.name === 'review_grimoire'
				? [command, { ...command, path: 'check', fixed: { view: 'check' }, positionals: [] }]
				: [command];
		});
	});
}
export async function runCliCommand<T>(
	argv: string[],
	options: ToolCliOptions<T>,
	readOnly = false,
): Promise<number | undefined> {
	const stdout = options.stdout ?? process.stdout;
	const stderr = options.stderr ?? process.stderr;
	const stdin = options.stdin ?? process.stdin;
	const args = [...argv];
	const commands = [...options.tools, ...(options.cliOnly ?? [])];
	const tree = cliCommands(commands);
	let json = false,
		quiet = process.env.GHOSTPAW_QUIET === '1',
		compact = false,
		help = false;
	let db: string | undefined;
	let root: string | undefined;
	let gitDir: string | undefined;
	const contextOptions = () => ({
		...(db === undefined ? {} : { db }),
		...(root === undefined ? {} : { root }),
		...(gitDir === undefined ? {} : { gitDir }),
	});
	const fail = (
		message: string,
		code: number,
		errorCode = code === 2 ? 'usage_error' : 'internal_error',
	) => {
		stderr.write(`${message}\n`);
		if (json)
			stdout.write(`${JSON.stringify({ ok: false, error: { code: errorCode, message } })}\n`);
		return code;
	};
	const legacy = ['tools', 'describe', 'call', 'mcp', 'skill'];
	let first: string | undefined;
	for (let i = 0; i < argv.length; i++) {
		const token = argv[i] as string;
		if (['--db', '--root', '--git-dir'].includes(token)) {
			i++;
			continue;
		}
		if (token.startsWith('-')) continue;
		first = token;
		break;
	}
	if (
		legacy.includes(first ?? '') ||
		options.tools.some((tool) => tool.name.replace(/[-_]/g, '') === first?.replace(/[-_]/g, ''))
	)
		return undefined;
	try {
		for (let i = 0; i < args.length; i++) {
			const flag = args[i];
			if (flag === '--') break;
			const key = flag?.split('=')[0];
			if (['--root', '--git-dir', '--db'].includes(key ?? '')) {
				const inline = flag?.includes('=');
				const value = inline
					? flag?.slice((flag?.indexOf('=') ?? 0) + 1)
					: args.splice(i + 1, 1)[0];
				if (
					!value ||
					(!inline && (key === '--db' ? /^--[a-z]/i.test(value) : value.startsWith('--')))
				)
					throw new CliUsageError(`${key} requires a path`);
				if (key === '--root') root = value;
				else if (key === '--git-dir') gitDir = value;
				else db = value;
			} else if (flag === '--json') json = true;
			else if (flag === '--quiet' || flag === '-q') quiet = true;
			else if (flag === '--compact') compact = true;
			else if (flag === '--help' || flag === '-h') help = true;
			else if (['--version', '-V', '-v'].includes(flag ?? '')) {
				stdout.write(cliVersionOutput(options.version, argv, { bin: options.bin }));
				return 0;
			} else if (flag !== '--no-color') {
				const valueFlag =
					isUpdateFlag(flag) ||
					commands.some((tool) =>
						Object.entries(tool.inputSchema.properties ?? {}).some(
							([name, schema]) => schema.type !== 'boolean' && flag === `--${cliFlagName(name)}`,
						),
					);
				if (valueFlag) i++;
				continue;
			}
			args.splice(i--, 1);
		}
		if (args[0] === 'version') {
			stdout.write(cliVersionOutput(options.version, argv, { bin: options.bin }));
			return 0;
		}
		if (args[0] === 'help') {
			help = true;
			args.shift();
		}
		if (!args.length) help = true;
		if (args[0] === 'migrate') {
			if (args.length > 1) throw new CliUsageError('Unexpected migrate argument');
			if (help)
				stdout.write(
					`Usage: ${options.bin} migrate [--json]\nCreate or upgrade the database schema.\n`,
				);
			else {
				const ctx = await options.openContext(
					{ ...contextOptions(), migrate: true },
					(before, after) => {
						if (json) stdout.write(`${JSON.stringify({ ok: true, before, after })}\n`);
					},
				);
				await options.closeContext?.(ctx);
			}
			return 0;
		}
		const entry = tree.find((command) =>
			command.path.split(' ').every((part, i) => args[i] === part),
		);
		const specFor = (command: (typeof tree)[number]): CliSpec => {
			const argument = (name: string, schema: JsonSchema): CliArgument => {
				const property = cliPropertyName(name);
				const arg: CliArgument = {
					name,
					type:
						schema.type === 'object' || !schema.type
							? 'json'
							: (schema.type as CliArgument['type']),
					description: schema.description,
					enum: schema.enum,
					parseValue: command.tool.cli?.valueParsers?.[property],
				};
				if (command.tool.cli?.fileArgs?.includes(property)) arg.file = true;
				if (schema.items?.type) arg.itemType = schema.items.type as CliArgument['type'];
				return arg;
			};
			const properties = command.tool.inputSchema.properties ?? {};
			const spec: CliSpec = {
				command: `${options.bin} ${command.path}`,
				description: command.tool.description,
				requiredFields: command.tool.inputSchema.required,
				positionals: command.positionals.map((name) => ({
					...argument(name, properties[name] ?? {}),
					...(properties[name]?.type === 'array'
						? {
								type: (properties[name]?.items?.type as CliArgument['type']) ?? 'string',
								variadic: true,
							}
						: {}),
				})),
				flags: Object.entries(properties)
					.filter(
						([name]) =>
							!(name in command.fixed) && (!command.flags || command.flags.includes(name)),
					)
					.map(([name, schema]) => ({
						...argument(cliFlagName(name), schema),
						description: `${schema.description ?? ''}${command.tool.inputSchema.required?.includes(name) ? (command.positionals.includes(name) ? ' (required unless given positionally)' : ' (required)') : ''}`,
					})),
			};
			if (command.tool.name === 'update_spell') {
				spec.flags = [
					...(spec.flags ?? []).filter(
						(flag) => !['replace', 'append-section'].includes(flag.name),
					),
					...updateFlags,
				];
			}

			if (command.path === 'spell hone')
				spec.flags = [
					...(spec.flags ?? []),
					{
						name: 'all',
						type: 'boolean',
						description:
							'Seal every pending edit; bare hone warns and will require --all in a future minor.',
					},
				];
			return spec;
		};
		if (
			!entry &&
			args.length === 1 &&
			tree.some((command) => command.path.startsWith(`${args[0]} `))
		)
			help = true;
		const positionalChoices =
			entry?.tool.inputSchema.properties?.[entry.positionals[0] ?? '']?.enum;
		if (
			!help &&
			entry &&
			args.length === entry.path.split(' ').length &&
			positionalChoices?.length
		) {
			stdout.write(
				`Usage: ${options.bin} ${entry.path} <view>\n${positionalChoices.map((value) => `  ${entry.path} ${String(value)}  Review the ${String(value)} view.`).join('\n')}\n`,
			);
			return 0;
		}
		if (help) {
			const matches = tree.filter((command) => command.path.startsWith(args.join(' ')));
			if (!entry && !matches.length) throw new CliUsageError(`Unknown command: ${args.join(' ')}`);
			stdout.write(
				entry
					? renderCliHelp(specFor(entry))
					: `${options.bin} ${options.version}\n${options.description}\n${options.describeDb ? `\n${options.describeDb(contextOptions())}\n` : ''}\nCommands:\n${matches.map((command) => `  ${command.path}  ${command.description}`).join('\n')}\n  migrate  Create or upgrade the database schema.\n  mcp, skill, tools [--json], describe <tool>, call <tool> [JSON|-], completions <bash|zsh|fish>, version\nGlobal flags: --read-only, --db <path>, --root <path>, --git-dir <path>, --json, -q, --quiet, --compact, --help/-h, --version/-V/-v, --no-color\n`,
			);
			return 0;
		}
		if (args[0] === 'completions' || args[0] === 'completion') {
			const shell = args[1];
			if (!['bash', 'zsh', 'fish'].includes(shell ?? ''))
				throw new CliUsageError('Expected completion shell: bash, zsh or fish');
			stdout.write(
				cliCompletion(
					options.bin,
					shell as string,
					tree.flatMap((command) => {
						const flags = (specFor(command).flags ?? []).map((flag) => `--${flag.name}`);
						const choices =
							command.tool.inputSchema.properties?.[command.positionals[0] ?? '']?.enum ?? [];
						return [
							{ path: command.path, flags },
							...choices.map((choice) => ({ path: `${command.path} ${String(choice)}`, flags })),
						];
					}),
				),
			);
			return 0;
		}
		if (!entry) throw new CliUsageError(`Unknown command: ${args.join(' ')}`);
		if (readOnly && !entry.tool.readOnly) throw new CliUsageError('--read-only refuses writes');
		const rest = args.slice(entry.path.split(' ').length);
		let base: unknown = {};
		const spec = specFor(entry);
		let lastPositional: number | undefined;
		let ended = false;
		for (let i = 0; i < rest.length; i++) {
			const token = rest[i] as string;
			if (!ended && token === '--') {
				ended = true;
				continue;
			}
			if (!ended && token.startsWith('--')) {
				const flag = spec.flags?.find((arg) => `--${arg.name}` === token);
				if (!token.includes('=') && flag && flag.type !== 'boolean') i++;
			} else lastPositional = i;
		}
		const stdinIndex = rest[lastPositional as number] === '-' ? lastPositional : undefined;
		// The check alias already supplies its view and needs no implicit stdin input.
		const fixedCheck = entry.tool.name === 'review_grimoire' && entry.fixed.view === 'check';
		if (stdinIndex !== undefined || (!rest.length && !stdin.isTTY && !fixedCheck)) {
			if (stdinIndex !== undefined) rest.splice(stdinIndex, 1);
			const raw = await readCliStdin(stdin);
			try {
				base = raw.trim() ? JSON.parse(raw) : {};
			} catch {
				throw new CliUsageError('Invalid stdin JSON');
			}
			if (!base || typeof base !== 'object' || Array.isArray(base))
				throw new CliUsageError('Expected stdin JSON object');
		}
		const updateInput: Record<string, unknown> = {};
		if (entry.tool.name === 'update_spell') {
			const old: string[] = [],
				replacements: string[] = [];
			let heading: string | undefined, body: string | undefined;
			for (let i = 0; i < rest.length; i++) {
				const token = rest[i] as string;
				if (token === '--') break;
				const key = token.split('=')[0];
				if (!isUpdateFlag(key)) continue;
				const value = token.includes('=') ? token.slice(token.indexOf('=') + 1) : rest[i + 1];
				if (value === undefined || (!token.includes('=') && value.startsWith('--')))
					throw new CliUsageError(`${key} requires a value`);
				if (key === '--replace') old.push(readFileValue(value, '--replace'));
				else if (key === '--with') replacements.push(readFileValue(value, '--with'));
				else if (key === '--append-section') heading = value;
				else body = readFileValue(value, '--body');
				rest.splice(i, token.includes('=') ? 1 : 2);
				i--;
			}
			if (old.length !== replacements.length)
				throw new CliUsageError('--replace and --with counts must match');
			if ((heading === undefined) !== (body === undefined))
				throw new CliUsageError('--append-section requires --body');
			if (old.length)
				updateInput.replace = old.map((value, i) => ({ old: value, with: replacements[i] }));
			if (heading !== undefined) updateInput.appendSection = { heading, body };
		}
		const input = {
			...(base as object),
			...parseCliArgs(rest, spec),
			...updateInput,
			...entry.fixed,
		};
		const hone = entry.path === 'spell hone';
		const all = (input as Record<string, unknown>).all;
		if (hone) {
			delete (input as Record<string, unknown>).all;
			if (all && (input as { paths?: string[] }).paths?.length)
				throw new CliUsageError('--all cannot be combined with spell paths');
			if (
				!all &&
				!(input as { paths?: string[] }).paths?.length &&
				process.env.GHOSTPAW_GRIMOIRE_REQUIRE_EXPLICIT === '1'
			)
				throw new CliUsageError(
					'pass spell paths or --all; bare hone will require --all in a future minor',
				);
		}
		const errors = validateInput(entry.tool.inputSchema, input);
		if (errors.length) {
			const missing = errors
				.map((error) => /^\$\.([^:]+): required$/.exec(error)?.[1])
				.filter(Boolean);
			throw new CliUsageError(
				`${missing.length ? `Missing required argument: ${missing.join(', ')}.` : errors.join('\n')} ${renderCliUsage(spec)}. See ${spec.command} --help.`,
			);
		}
		const context = await options.openContext({
			...contextOptions(),
			...(entry.path === 'inspect' && !readOnly
				? { recordRead: true }
				: entry.tool.readOnly
					? { readOnly: true }
					: {}),
		});
		try {
			if (hone && !all && !(input as { paths?: string[] }).paths?.length) {
				const paths = pendingSealPaths(context as import('../git/types.ts').GitContext);
				stderr.write(
					`WARNING: sealing pending edits: ${paths.join(', ')}\npass spell paths or --all; bare hone will require --all in a future minor\n`,
				);
			}
			const result = await entry.tool.handler(context, input);
			const record = result as {
				ok?: boolean;
				outcome?: string;
				error?: { code?: string; message?: string; recovery?: string };
				clarification?: { question: string; missing: string[] };
				summary?: string;
				data?: unknown;
			};
			const code =
				record.outcome === 'needs_clarification'
					? 3
					: record.error?.code === 'version_mismatch'
						? 4
						: (cliErrorCode(record.error?.code) ?? (record.ok === false ? 1 : 0));
			if (code) {
				const missing = record.clarification?.missing.map((name) => `--${cliFlagName(name)}`);
				stderr.write(
					`${record.clarification?.question ?? record.error?.message ?? record.summary ?? 'Tool failed'}\n${missing?.length ? `Missing: ${missing.join(', ')}\n` : ''}${record.error?.recovery ? `${record.error.recovery}\n` : ''}`,
				);
			}
			const writeJson = () =>
				stdout.write(
					jsonLine(
						compact && entry.tool.name === 'inspect_grimoire_item' && options.formatResult
							? JSON.parse(options.formatResult(result, entry.tool, input, false, true))
							: result,
						compact,
					),
				);
			if (json || !(stdout as { isTTY?: boolean }).isTTY) writeJson();
			else if (!code && options.formatResult) {
				stdout.write(options.formatResult(result, entry.tool, input, false, compact));
				const warnings = (result as { warnings?: { code?: string; message?: string }[] }).warnings;
				if (!quiet)
					for (const warning of warnings ?? [])
						if (warning.code !== 'empty_result') stderr.write(`warning: ${warning.message}\n`);
			} else if (!code) writeJson();
			return code;
		} finally {
			await options.closeContext?.(context);
		}
	} catch (error) {
		return fail(
			errorMessage(error),
			(error as { exitCode?: number })?.exitCode ?? 70,
			error instanceof CliUsageError ? error.errorCode : 'internal_error',
		);
	}
}
