import { pendingDrafts } from '../drafts/pending_drafts.ts';
import { GrimoireValidationError } from '../errors.ts';
import { allResonance } from '../events/all_resonance.ts';
import { readCatalogue } from '../health/read_catalogue.ts';
import { buildIndex } from '../indexing/build_index.ts';
import { formatIndex } from '../indexing/format_index.ts';
import { noteCounts } from '../notes/note_counts.ts';
import { pendingNotes } from '../notes/pending_notes.ts';
import { allProvenance } from '../provenance/all_provenance.ts';
import { listChapters } from '../spells/list_chapters.ts';
import { listSpells } from '../spells/list_spells.ts';
import { validateAll } from '../validation/validate_all.ts';
import { sharedGitWarning } from './shared_git_warning.ts';
import { translateToolError } from './tool_errors.ts';
import { defineOperation, enumSchema, integerSchema, objectSchema } from './tool_metadata.ts';
import { reviewGrimoireToolName } from './tool_names.ts';
import {
	catalogueNext,
	honeNext,
	inspectSpellNext,
	manageSpellNext,
	reviewViewNext,
} from './tool_next.ts';
import {
	toDraftRef,
	toIndexEntryRef,
	toNoteRef,
	toProvenanceRef,
	toSpellPathRef,
	toSpellRef,
} from './tool_ref.ts';
import { count, summarizeCount } from './tool_summary.ts';
import type { ToolResult } from './tool_types.ts';
import { toolFailure, toolSuccess, toolWarning } from './tool_types.ts';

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
	offset?: number;
	now?: number;
	format?: 'prompt';
};

function dbRequiredFailure(view: string) {
	return toolFailure(
		'system',
		'invalid_state',
		`The "${view}" view requires a database.`,
		'Database is not available.',
		{ warnings: [toolWarning('degraded_no_db', 'No database configured.')] },
	);
}

export const reviewGrimoireOperation = defineOperation<
	ReviewInput,
	ToolResult<Record<string, unknown>>
>({
	name: reviewGrimoireToolName,
	description:
		'Review check (resonance and saved catalogue), chapters, health, resonance, notes, drafts, validation, provenance, or index.',
	sideEffects: 'none',
	readOnly: true,
	inputSchema: objectSchema(
		{
			strict: {
				type: 'boolean',
				description: 'Reject invalid YAML and unknown frontmatter.',
			},
			view: enumSchema('Review view', [
				'check',
				'chapters',
				'health',
				'resonance',
				'notes',
				'drafts',
				'validation',
				'provenance',
				'index',
			]),
			limit: integerSchema('Maximum results to return'),
			offset: integerSchema('Notes offset'),
			now: integerSchema('Timestamp override'),
			format: enumSchema('Index output format', ['prompt']),
		},
		['view'],
	),
	handler(ctx, input) {
		try {
			const limitedTo = <T>(items: T[]) =>
				input.limit !== undefined ? items.slice(0, input.limit) : items;
			const sharedWarnings = input.view === 'check' ? [] : sharedGitWarning(ctx);
			const success = (
				summary: string,
				data: Record<string, unknown>,
				options: NonNullable<Parameters<typeof toolSuccess>[2]> = {},
			) =>
				toolSuccess(summary, data, {
					...options,
					warnings: [...sharedWarnings, ...(options.warnings ?? [])],
				});

			switch (input.view) {
				case 'chapters': {
					const chapters = listChapters(ctx.root);
					const spells = listSpells(ctx.root, { gitDir: ctx.gitDir });
					const counts: Record<string, number> = {};
					for (const ch of chapters) {
						counts[ch] = spells.filter((s) => s.chapter === ch).length;
					}
					const entities = spells.slice(0, 10).map(toSpellRef);
					return success(
						`Found ${count(chapters.length, 'chapter')} with ${count(spells.length, 'spell')}.`,
						{ chapters: counts, totalSpells: spells.length },
						{ entities, next: [reviewViewNext('index')] },
					);
				}

				case 'health': {
					if (!ctx.db) return dbRequiredFailure('health');
					const snapshot = readCatalogue(ctx.db);
					if (!snapshot) {
						return success(
							'No catalogue data available.',
							{ snapshot: null },
							{
								warnings: [
									toolWarning('empty_result', 'No catalogue snapshot. Run the catalogue first.'),
								],
								next: [catalogueNext()],
							},
						);
					}
					return success(
						`Catalogue snapshot from ${snapshot.computedAt}: ${count(snapshot.totalSpells, 'spell')}.`,
						{ snapshot },
						{ next: [catalogueNext()] },
					);
				}

				case 'check':
				case 'resonance': {
					if (!ctx.db) return dbRequiredFailure(input.view);
					const resOptions = input.now !== undefined ? { now: input.now } : undefined;
					const all = allResonance(ctx.db, resOptions);
					const sorted = Object.entries(all).sort(
						([, a], [, b]) => b.weightedReads - a.weightedReads,
					);
					const limited = limitedTo(sorted);
					const entities = limited.slice(0, 10).map(([path]) => toSpellPathRef(path));
					const snapshot = input.view === 'check' ? (readCatalogue(ctx.db) ?? null) : undefined;
					const first = limited[0];
					const next = first ? [inspectSpellNext(first[0])] : [];
					return success(
						`Resonance data for ${count(sorted.length, 'spell')}.`,
						{
							resonance: Object.fromEntries(limited),
							totalSpells: sorted.length,
							...(input.view === 'check' ? { snapshot } : {}),
						},
						{ entities, next, warnings: [] },
					);
				}

				case 'notes': {
					if (!ctx.db) return dbRequiredFailure('notes');
					const { offset = 0, limit } = input;
					for (const value of [offset, limit]) {
						if (value !== undefined && (!Number.isInteger(value) || value < 0))
							throw new GrimoireValidationError('Expected non-negative integer offset and limit');
					}
					const notes = pendingNotes(ctx.db);
					const total = notes.length;
					const counts = noteCounts(ctx.db);
					const limited = notes.slice(offset, limit === undefined ? undefined : offset + limit);
					const returned = limited.length;
					const truncated = offset + returned < total;
					const nextCursor = truncated ? offset + returned : null;
					const entities = limited.slice(0, 10).map(toNoteRef);
					const pending = count(total, 'pending note');
					const next = truncated ? `; next --offset ${nextCursor}` : '';
					const summary =
						truncated || offset > 0
							? `Showing ${returned} of ${pending} (offset ${offset}${next})`
							: pending;
					return success(
						`${summary} across ${count(counts.length, 'source')}.`,
						{
							notes: limited,
							pendingCount: total,
							total,
							returned,
							offset,
							nextCursor,
							truncated,
							countsBySource: counts,
						},
						{ entities, next: [reviewViewNext('drafts')] },
					);
				}

				case 'drafts': {
					if (!ctx.db) return dbRequiredFailure('drafts');
					const drafts = pendingDrafts(ctx.db);
					const limited = limitedTo(drafts);
					const entities = limited.slice(0, 10).map(toDraftRef);
					return success(
						`${count(drafts.length, 'pending draft')}.`,
						{ drafts: limited, totalDrafts: drafts.length },
						{ entities },
					);
				}

				case 'validation': {
					const results = validateAll(ctx.root, { ...input, gitDir: ctx.gitDir });
					const invalid = results.filter((r) => !r.valid);
					if (input.strict && invalid.length)
						throw new GrimoireValidationError(
							invalid
								.map(
									(r) =>
										`${r.path}: ${r.issues
											.filter((i) => i.severity === 'error')
											.map((i) => i.message)
											.join('; ')}`,
								)
								.join('; '),
						);
					const limited = limitedTo(results);
					const entities = invalid.slice(0, 10).map((r) => toSpellPathRef(r.path));
					const firstInvalid = invalid[0];
					const next = firstInvalid ? [manageSpellNext('repair', firstInvalid.path)] : [];
					return success(
						`Validated ${count(results.length, 'spell')}; ${invalid.length} with issues.`,
						{ results: limited, invalidCount: invalid.length },
						{ entities, next, warnings: [] },
					);
				}

				case 'provenance': {
					if (!ctx.db) return dbRequiredFailure('provenance');
					const records = allProvenance(ctx.db);
					const limited = limitedTo(records);
					const entities = limited.slice(0, 10).map(toProvenanceRef);
					const first = limited[0];
					const next = first ? [inspectSpellNext(first.spellPath)] : [];
					return success(
						summarizeCount(records.length, 'provenance record'),
						{ provenance: limited, totalRecords: records.length },
						{ entities, next, warnings: [] },
					);
				}

				case 'index': {
					const entries = buildIndex(ctx.root, ctx.gitDir ? { gitDir: ctx.gitDir } : undefined);
					const formatted = formatIndex(entries);
					const limited = limitedTo(entries);
					const entities = limited.slice(0, 10).map(toIndexEntryRef);
					const first = limited[0];
					const next = first ? [inspectSpellNext(first.path, first.name)] : [];
					const unsealed = entries.filter((entry) => entry.rank === 0).map((entry) => entry.path);
					if (unsealed.length) next.unshift(honeNext(unsealed));
					return success(
						`Grimoire index with ${count(entries.length, 'spell')}.`,
						input.format === 'prompt'
							? { formatted }
							: { entries: limited, formatted, totalEntries: entries.length },
						{ entities, next, warnings: [] },
					);
				}
			}
		} catch (error) {
			return translateToolError(error);
		}
	},
});

export const reviewGrimoireTool: import('./tool_metadata.ts').GrimoireToolDefinition<
	ReviewInput,
	ToolResult<Record<string, unknown>>
> = {
	...reviewGrimoireOperation,
	whenToUse: 'Review grimoire state by view.',
	whenNotToUse: 'Inspect one spell with inspect_grimoire_item.',
	supportsClarification: false,
	targetKinds: ['spell', 'note', 'draft', 'provenance'],
	inputDescriptions: {
		view: 'Which dashboard view to display.',
		limit: 'Maximum number of items to return.',
		now: 'Timestamp override for time-based calculations.',
	},
	outputDescription: 'View-specific data snapshot of the grimoire.',
};
