/** The `tools` namespace: structured, validated tools for language models. */
import type { GrimoireDb } from './database.ts';
import type { SpellDraft } from './drafts.ts';
import type { ResonanceResult } from './events.ts';
import type { HistoryEntry, Tier, TierInfo } from './git.ts';
import type { CatalogueSnapshot } from './health.ts';
import type { IndexEntry } from './indexing.ts';
import type { SpellNote } from './notes.ts';
import type { Provenance } from './provenance.ts';
import type { DuplicationWarning, Spell } from './spells.ts';
import type { SpellValidationResult } from './validation.ts';

type GrimoireToolContext = {
	root: string;
	db?: GrimoireDb | undefined;
	gitDir?: string | undefined;
	/** Whether gitDir came from explicit configuration rather than automatic resolution. */
	gitDirExplicit?: boolean;
};

type JsonSchemaType = 'array' | 'boolean' | 'integer' | 'null' | 'number' | 'object' | 'string';

interface JsonSchema {
	pattern?: string | undefined;
	maxLength?: number | undefined;
	type?: JsonSchemaType | undefined;
	description?: string | undefined;
	enum?: ReadonlyArray<boolean | number | string | null> | undefined;
	const?: boolean | number | string | null;
	items?: JsonSchema | undefined;
	properties?: Readonly<Record<string, JsonSchema>> | undefined;
	required?: ReadonlyArray<string> | undefined;
	additionalProperties?: boolean | undefined;
	oneOf?: ReadonlyArray<JsonSchema> | undefined;
}

type ToolSideEffects = 'none' | 'writes_state';

type ToolInputDescriptions = Readonly<Record<string, string>>;

type ToolOutputDescription = string;

type ToolEntityKindSet = readonly ('spell' | 'note' | 'draft' | 'provenance' | 'cluster')[];

interface GrimoireToolDefinition<
	TInput = Record<string, unknown>,
	TResult extends ToolResult<unknown> = ToolResult<unknown>,
> {
	name: string;
	description: string;
	whenToUse: string;
	whenNotToUse?: string | undefined;
	sideEffects: ToolSideEffects;
	readOnly: boolean;
	supportsClarification: boolean;
	targetKinds: ToolEntityKindSet;
	inputDescriptions: ToolInputDescriptions;
	outputDescription: ToolOutputDescription;
	inputSchema: JsonSchema;
	handler: {
		bivarianceHack(ctx: GrimoireToolContext, input: TInput): TResult | Promise<TResult>;
	}['bivarianceHack'];
}

// biome-ignore lint/suspicious/noExplicitAny: every tool has an input and a result type of its own
type ToolDefinitionRegistry = readonly GrimoireToolDefinition<any, any>[];

declare function defineGrimoireTool<TInput, TResult extends ToolResult<unknown>>(
	tool: GrimoireToolDefinition<TInput, TResult>,
): GrimoireToolDefinition<TInput, TResult>;

declare function stringSchema(description: string, options?: Partial<JsonSchema>): JsonSchema;

declare function numberSchema(description: string, options?: Partial<JsonSchema>): JsonSchema;

declare function integerSchema(description: string, options?: Partial<JsonSchema>): JsonSchema;

declare function booleanSchema(description: string, options?: Partial<JsonSchema>): JsonSchema;

declare function enumSchema(
	description: string,
	values: ReadonlyArray<boolean | number | string | null>,
): JsonSchema;

declare function literalSchema(
	value: boolean | number | string | null,
	description?: string,
): JsonSchema;

declare function arraySchema(items: JsonSchema, description: string): JsonSchema;

declare function objectSchema(
	properties: Record<string, JsonSchema>,
	required: ReadonlyArray<string>,
	description?: string,
): JsonSchema;

declare function oneOfSchema(schemas: ReadonlyArray<JsonSchema>, description?: string): JsonSchema;

type ToolEntityKind = 'spell' | 'note' | 'draft' | 'provenance' | 'cluster';

type ToolOutcomeKind = 'success' | 'no_op' | 'needs_clarification' | 'error';

type ToolErrorCode =
	| 'conflict'
	| 'not_found'
	| 'invalid_input'
	| 'invalid_state'
	| 'validation_failed'
	| 'system_error';

type ToolErrorKind = 'domain' | 'protocol' | 'system';

type ToolWarningCode =
	| 'auth_required'
	| 'path_unresolved'
	| 'notes_expired'
	| 'projected'
	| 'shared_git_dir'
	| 'empty_result'
	| 'duplication_detected'
	| 'degraded_no_db'
	| 'degraded_no_git'
	| 'invalid_state'
	| 'oversize'
	| 'stale';

type ToolClarificationCode = 'ambiguous_action' | 'ambiguous_target' | 'missing_required_choice';

type ToolNextStepHintKind = 'ask_user' | 'inspect_item' | 'review_view' | 'retry_with' | 'use_tool';

interface ToolEntityRef {
	kind: ToolEntityKind;
	id: number | string;
	title?: string | undefined;
	state?: string | undefined;
}

interface ToolWarning {
	code: ToolWarningCode;
	message: string;
}

interface ToolNextStepHint {
	kind: ToolNextStepHintKind;
	message: string;
	tool?: string | undefined;
	suggestedInput?: Record<string, unknown> | undefined;
}

interface ToolBaseResult {
	ok: boolean;
	outcome: ToolOutcomeKind;
	summary: string;
	entities: ToolEntityRef[];
	warnings?: ToolWarning[] | undefined;
	next?: ToolNextStepHint[] | undefined;
}

interface ToolSuccess<TData> extends ToolBaseResult {
	ok: true;
	outcome: 'success' | 'no_op';
	data: TData;
}

interface ToolNeedsClarification extends ToolBaseResult {
	ok: false;
	outcome: 'needs_clarification';
	clarification: {
		code: ToolClarificationCode;
		question: string;
		missing: string[];
		options?:
			| Array<{
					label: string;
					value: number | string;
			  }>
			| undefined;
	};
}

interface ToolFailure extends ToolBaseResult {
	ok: false;
	outcome: 'error';
	error: {
		kind: ToolErrorKind;
		code: ToolErrorCode;
		message: string;
		recovery?: string | undefined;
		details?: Record<string, unknown> | undefined;
	};
}

type ToolResult<TData> = ToolFailure | ToolNeedsClarification | ToolSuccess<TData>;

interface ToolResultOptions {
	entities?: ToolEntityRef[] | undefined;
	next?: ToolNextStepHint[] | undefined;
	warnings?: ToolWarning[] | undefined;
}

interface ToolClarificationOptions extends ToolResultOptions {
	options?:
		| Array<{
				label: string;
				value: number | string;
		  }>
		| undefined;
}

interface ToolFailureOptions extends ToolResultOptions {
	details?: Record<string, unknown> | undefined;
	recovery?: string | undefined;
}

declare function toolWarning(code: ToolWarningCode, message: string): ToolWarning;

declare function toolSuccess<TData>(
	summary: string,
	data: TData,
	options?: ToolResultOptions,
): ToolSuccess<TData>;

declare function toolNoOp<TData>(
	summary: string,
	data: TData,
	options?: ToolResultOptions,
): ToolSuccess<TData>;

declare function toolNeedsClarification(
	code: ToolClarificationCode,
	question: string,
	missing: string[],
	options?: ToolClarificationOptions,
): ToolNeedsClarification;

declare function toolFailure(
	kind: ToolErrorKind,
	code: ToolErrorCode,
	summary: string,
	message: string,
	options?: ToolFailureOptions,
): ToolFailure;

type DropNoteInput = {
	content: string;
	source: string;
	domain?: string;
};

type DropNoteData = {
	noteId: number;
};

declare const dropNoteTool: GrimoireToolDefinition<DropNoteInput, ToolResult<DropNoteData>>;

type HoneInput = {
	paths?: string[];
	message?: string;
	note_ids?: number[];
	noteIds?: number[];
	verbose?: boolean;
};

type HoneData = {
	spells?: ReturnType<typeof spellWriteData>[];
	commitHash: string;
	rollbackHash?: string;
	sealedPaths: string[];
	ranks: Record<string, number>;
	tiers: Record<string, TierInfo>;
	distilledNoteIds: number[];
};

declare const honeSpellTool: GrimoireToolDefinition<HoneInput, ToolResult<HoneData>>;

type InscribeToolInput = {
	name: string;
	strict?: boolean;
	content: string;
	chapter?: string;
	force?: boolean;
	verbose?: boolean;
};

type InscribeToolData = {
	path: string;
	chapter: string;
	name: string;
	strict?: boolean;
	rank: number;
	tier: string;
	commit?: string;
	commitHash?: string;
	rollbackHash?: string;
	spell?: Spell;
	warnings: DuplicationWarning[];
};

declare const inscribeSpellTool: GrimoireToolDefinition<
	InscribeToolInput,
	ToolResult<InscribeToolData>
>;

type InspectInput = {
	strict?: boolean;
	path: string;
};

type InspectData = {
	spell: Spell;
	tierInfo: TierInfo;
	validation: SpellValidationResult;
	resonance?: ResonanceResult & {
		lastSealAtIso?: string | null;
	};
	provenance?: Provenance;
	history?: HistoryEntry[];
};

declare const inspectGrimoireItemTool: GrimoireToolDefinition<
	InspectInput,
	ToolResult<InspectData>
>;

type ManageDraftInput =
	| {
			action: 'submit';
			title: string;
			rationale: string;
			noteIds?: number[];
			note_ids?: number[];
			chapter: string;
	  }
	| {
			action: 'approve';
			draftId: number;
	  }
	| {
			action: 'dismiss';
			draftId: number;
	  };

declare const manageDraftTool: GrimoireToolDefinition<
	ManageDraftInput,
	ToolResult<Record<string, unknown>>
>;

type ManageInput = (
	| {
			action: 'shelve';
			path: string;
	  }
	| {
			action: 'unshelve';
			path: string;
			force?: boolean;
	  }
	| {
			action: 'move';
			path: string;
			target: string;
			force?: boolean;
	  }
	| {
			action: 'delete';
			path: string;
	  }
	| {
			action: 'repair';
			path: string;
	  }
	| {
			action: 'repair_all';
	  }
	| {
			action: 'rollback';
			path: string;
			ref: string;
	  }
) & {
	verbose?: boolean;
};

declare const manageSpellTool: GrimoireToolDefinition<
	ManageInput,
	ToolResult<Record<string, unknown>>
>;

type ReviewView =
	| 'check'
	| 'chapters'
	| 'health'
	| 'resonance'
	| 'notes'
	| 'drafts'
	| 'validation'
	| 'provenance'
	| 'index';

type ReviewInput = {
	strict?: boolean;
	view: ReviewView;
	limit?: number;
	now?: number;
	format?: 'prompt';
};

declare const reviewGrimoireTool: GrimoireToolDefinition<
	ReviewInput,
	ToolResult<Record<string, unknown>>
>;

type CatalogueInput = {
	now?: number;
};

declare const runCatalogueTool: GrimoireToolDefinition<
	CatalogueInput,
	ToolResult<CatalogueSnapshot>
>;

type ScoutInput =
	| {
			action: 'adopt';
			source: string;
			chapter?: string;
			strict?: boolean;
	  }
	| {
			action: 'search';
			query: string;
	  }
	| {
			action: 'check_updates';
	  }
	| {
			action: 'apply_update';
			path: string;
			strict?: boolean;
	  };

declare const scoutSkillsTool: GrimoireToolDefinition<
	ScoutInput,
	ToolResult<Record<string, unknown>>
>;

type SearchInput = {
	query: string;
	chapters?: string[];
};

type SearchData = {
	results: (IndexEntry & {
		score: number;
	})[];
	count: number;
};

declare const searchGrimoireTool: GrimoireToolDefinition<SearchInput, ToolResult<SearchData>>;

declare function spellWriteData(
	context: {
		root: string;
		gitDir?: string | undefined;
	},
	path: string,
	verbose?: boolean,
): {
	spell?: Spell;
	path: string;
	chapter: string;
	name: string;
	rank: number;
	tier: Tier;
	commit: string;
	warnings: never[];
};

interface TranslateToolErrorOptions {
	entities?: ToolEntityRef[];
	next?: ToolNextStepHint[];
	summary?: string;
}

declare function translateToolError(
	error: unknown,
	options?: TranslateToolErrorOptions,
): ToolFailure;

declare function withToolHandling<TArgs extends unknown[], TResult>(
	fn: (...args: TArgs) => TResult,
	options?: TranslateToolErrorOptions,
): (...args: TArgs) => TResult | ToolFailure;

interface ToolMappingEntry {
	api: string;
	tool: string;
	action?: string | undefined;
	view?: string | undefined;
}

declare const toolMapping: readonly ToolMappingEntry[];

declare const searchGrimoireToolName = 'search_grimoire';

declare const reviewGrimoireToolName = 'review_grimoire';

declare const inspectGrimoireItemToolName = 'inspect_grimoire_item';

declare const inscribeSpellToolName = 'inscribe_spell';

declare const honeSpellToolName = 'hone_spell';

declare const manageSpellToolName = 'manage_spell';

declare const dropNoteToolName = 'drop_note';

declare const manageDraftToolName = 'manage_draft';

declare const runCatalogueToolName = 'run_catalogue';

declare const scoutSkillsToolName = 'scout_skills';

declare function inspectSpellNext(path: string, name?: string): ToolNextStepHint;

declare function reviewViewNext(view: string, message?: string): ToolNextStepHint;

declare function useToolNext(
	tool: string,
	message: string,
	suggestedInput?: Record<string, unknown>,
): ToolNextStepHint;

declare function honeNext(paths?: string[]): ToolNextStepHint;

declare function searchNext(query: string, message?: string): ToolNextStepHint;

declare function catalogueNext(): ToolNextStepHint;

declare function manageSpellNext(action: string, path?: string): ToolNextStepHint;

declare function askUserNext(message: string): ToolNextStepHint;

declare function retryNext(
	message: string,
	suggestedInput?: Record<string, unknown>,
): ToolNextStepHint;

declare function toSpellRef(spell: Spell): ToolEntityRef;

declare function toSpellPathRef(path: string, name?: string, tier?: string): ToolEntityRef;

declare function toNoteRef(note: SpellNote): ToolEntityRef;

declare function toDraftRef(draft: SpellDraft): ToolEntityRef;

declare function toProvenanceRef(prov: Provenance): ToolEntityRef;

declare function toIndexEntryRef(entry: IndexEntry): ToolEntityRef;

declare const grimoireTools: readonly [
	typeof searchGrimoireTool,
	typeof reviewGrimoireTool,
	typeof inspectGrimoireItemTool,
	typeof inscribeSpellTool,
	typeof updateSpellTool,
	typeof honeSpellTool,
	typeof manageSpellTool,
	typeof dropNoteTool,
	typeof manageDraftTool,
	typeof runCatalogueTool,
	typeof scoutSkillsTool,
];

declare function listGrimoireToolDefinitions(): ToolDefinitionRegistry;

declare function getGrimoireToolByName(name: string): (typeof grimoireTools)[number] | undefined;

declare function summarizeCount(count: number, singular: string, plural?: string): string;

declare function summarizeSpellAction(action: string, path: string): string;

type UpdateSpellInput = {
	strict?: boolean;
	path: string;
	content?: string;
	replace?: {
		old: string;
		with: string;
	}[];
	appendSection?: {
		heading: string;
		body: string;
	};
	verbose?: boolean;
};

type UpdateSpellData = ReturnType<typeof spellWriteData> & {
	commitHash?: string;
	rollbackHash?: string;
};

declare const updateSpellTool: GrimoireToolDefinition<
	UpdateSpellInput,
	ToolResult<UpdateSpellData>
>;

export type {
	GrimoireToolContext,
	GrimoireToolDefinition,
	JsonSchema,
	JsonSchemaType,
	ToolBaseResult,
	ToolClarificationCode,
	ToolDefinitionRegistry,
	ToolEntityKind,
	ToolEntityKindSet,
	ToolEntityRef,
	ToolErrorCode,
	ToolErrorKind,
	ToolFailure,
	ToolInputDescriptions,
	ToolMappingEntry,
	ToolNeedsClarification,
	ToolNextStepHint,
	ToolNextStepHintKind,
	ToolOutcomeKind,
	ToolOutputDescription,
	ToolResult,
	ToolSideEffects,
	ToolSuccess,
	ToolWarning,
	ToolWarningCode,
};
export {
	arraySchema,
	askUserNext,
	booleanSchema,
	catalogueNext,
	defineGrimoireTool,
	dropNoteTool,
	dropNoteToolName,
	enumSchema,
	getGrimoireToolByName,
	grimoireTools,
	honeNext,
	honeSpellTool,
	honeSpellToolName,
	inscribeSpellTool,
	inscribeSpellToolName,
	inspectGrimoireItemTool,
	inspectGrimoireItemToolName,
	inspectSpellNext,
	integerSchema,
	listGrimoireToolDefinitions,
	literalSchema,
	manageDraftTool,
	manageDraftToolName,
	manageSpellNext,
	manageSpellTool,
	manageSpellToolName,
	numberSchema,
	objectSchema,
	oneOfSchema,
	retryNext,
	reviewGrimoireTool,
	reviewGrimoireToolName,
	reviewViewNext,
	runCatalogueTool,
	runCatalogueToolName,
	scoutSkillsTool,
	scoutSkillsToolName,
	searchGrimoireTool,
	searchGrimoireToolName,
	searchNext,
	stringSchema,
	summarizeCount,
	summarizeSpellAction,
	toDraftRef,
	toIndexEntryRef,
	toNoteRef,
	toProvenanceRef,
	toSpellPathRef,
	toSpellRef,
	toolFailure,
	toolMapping,
	toolNeedsClarification,
	toolNoOp,
	toolSuccess,
	toolWarning,
	translateToolError,
	updateSpellTool,
	useToolNext,
	withToolHandling,
};
