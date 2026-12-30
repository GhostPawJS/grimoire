import { existsSync } from 'node:fs';
import { GrimoireValidationError } from '../errors.ts';
import { resonance } from '../events/resonance.ts';
import type { ResonanceResult } from '../events/types.ts';
import { history } from '../git/history.ts';
import { isGitAvailable } from '../git/is_git_available.ts';
import { tierInfo } from '../git/tier_info.ts';
import type { HistoryEntry, TierInfo } from '../git/types.ts';
import { resolveGitDir } from '../lib/exec_git.ts';
import { getProvenance } from '../provenance/get_provenance.ts';
import type { Provenance } from '../provenance/types.ts';
import { getSpell } from '../spells/get_spell.ts';
import type { Spell } from '../spells/types.ts';
import type { SpellValidationResult } from '../validation/types.ts';
import { validate } from '../validation/validate.ts';
import { sharedGitWarning } from './shared_git_warning.ts';
import { translateToolError } from './tool_errors.ts';
import { defineOperation, objectSchema, stringSchema } from './tool_metadata.ts';
import { inspectGrimoireItemToolName } from './tool_names.ts';
import { honeNext, manageSpellNext, reviewViewNext } from './tool_next.ts';
import { toProvenanceRef, toSpellRef } from './tool_ref.ts';
import type { ToolNextStepHint, ToolResult, ToolWarning } from './tool_types.ts';
import { toolSuccess, toolWarning } from './tool_types.ts';

type InspectInput = { strict?: boolean; path: string };

type InspectData = {
	spell: Spell;
	tierInfo: TierInfo;
	validation: SpellValidationResult;
	resonance?: ResonanceResult & { lastSealAtIso?: string | null };
	provenance?: Provenance;
	history?: HistoryEntry[];
};

export const inspectGrimoireItemOperation = defineOperation<InspectInput, ToolResult<InspectData>>({
	name: inspectGrimoireItemToolName,
	description: 'Inspect spell content, tier, resonance, validation, provenance, and history.',
	sideEffects: 'none',
	readOnly: true,
	inputSchema: objectSchema(
		{
			strict: {
				type: 'boolean',
				description: 'Reject invalid YAML and unknown frontmatter.',
			},
			path: stringSchema('Spell path'),
		},
		['path'],
	),
	handler(ctx, input) {
		try {
			const spell = getSpell(ctx.root, input.path, ctx.db, ctx.gitDir);
			const ti = tierInfo(spell.rank);
			const validationResult = validate(ctx.root, input.path, { ...input, gitDir: ctx.gitDir });

			if (input.strict && !validationResult.valid)
				throw new GrimoireValidationError(
					validationResult.issues
						.filter((i) => i.severity === 'error')
						.map((i) => i.message)
						.join('; '),
				);

			const res = ctx.db ? resonance(ctx.db, input.path) : undefined;
			const prov = ctx.db ? getProvenance(ctx.db, input.path) : undefined;
			const gitDir = resolveGitDir(ctx.root, ctx.gitDir);
			const gitWorks = existsSync(gitDir) && isGitAvailable();
			const hist = gitWorks ? history({ root: ctx.root, gitDir }, input.path) : undefined;

			const data: InspectData = {
				spell,
				tierInfo: ti,
				validation: validationResult,
			};
			if (res !== undefined) {
				data.resonance = {
					...res,
					lastSealAtIso: res.lastSealTs === null ? null : new Date(res.lastSealTs).toISOString(),
				};
			}
			if (prov !== undefined) {
				data.provenance = prov;
			}
			if (hist !== undefined && hist.length > 0) {
				data.history = hist;
			}

			const entities = [toSpellRef(spell)];
			if (prov !== undefined) {
				entities.push(toProvenanceRef(prov));
			}

			const next: ToolNextStepHint[] = [];
			if (spell.tier === 'Uncheckpointed') {
				next.push(honeNext([input.path]));
			}
			if (!validationResult.valid) {
				next.push(manageSpellNext('repair', input.path));
			}
			next.push(reviewViewNext('health'));

			const warnings: ToolWarning[] = sharedGitWarning(ctx);
			if (!ctx.db) {
				warnings.push(
					toolWarning(
						'degraded_no_db',
						'Database not available; resonance and provenance data omitted.',
					),
				);
			}
			if (!gitWorks) {
				warnings.push(
					toolWarning('degraded_no_git', 'Git directory not configured; history omitted.'),
				);
			}

			return toolSuccess(`Inspected spell \`${input.path}\` (${ti.tier}, rank ${ti.rank}).`, data, {
				entities,
				next,
				warnings,
			});
		} catch (error) {
			return translateToolError(error);
		}
	},
});

export const inspectGrimoireItemTool: import('./tool_metadata.ts').GrimoireToolDefinition<
	InspectInput,
	ToolResult<InspectData>
> = {
	...inspectGrimoireItemOperation,
	whenToUse: 'Inspect one spell by path.',
	whenNotToUse: 'Use review_grimoire for an overview.',
	supportsClarification: false,
	targetKinds: ['spell'],
	inputDescriptions: {
		path: 'chapter/name',
	},
	outputDescription: 'Spell content, health, provenance, and history.',
};
