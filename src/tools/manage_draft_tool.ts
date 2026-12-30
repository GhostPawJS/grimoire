import { approveDraft } from '../drafts/approve_draft.ts';
import { dismissDraft } from '../drafts/dismiss_draft.ts';
import { submitDraft } from '../drafts/submit_draft.ts';
import { assertNoteIds } from '../notes/assert_note_ids.ts';
import { translateToolError } from './tool_errors.ts';
import {
	arraySchema,
	defineOperation,
	enumSchema,
	integerSchema,
	objectSchema,
	stringSchema,
} from './tool_metadata.ts';
import { inscribeSpellToolName, manageDraftToolName } from './tool_names.ts';
import { reviewViewNext, useToolNext } from './tool_next.ts';
import type { ToolResult } from './tool_types.ts';
import { toolFailure, toolSuccess } from './tool_types.ts';

type ManageDraftInput =
	| {
			action: 'submit';
			title: string;
			rationale: string;
			noteIds?: number[];
			note_ids?: number[];
			chapter: string;
	  }
	| { action: 'approve'; draftId: number }
	| { action: 'dismiss'; draftId: number };

export const manageDraftOperation = defineOperation<
	ManageDraftInput,
	ToolResult<Record<string, unknown>>
>({
	name: manageDraftToolName,
	description: 'Submit, approve, or dismiss spell drafts.',
	sideEffects: 'writes_state',
	readOnly: false,
	inputSchema: objectSchema(
		{
			action: enumSchema('Draft action to perform: submit, approve, or dismiss.', [
				'submit',
				'approve',
				'dismiss',
			]),
			title: stringSchema('Draft title — required for submit.'),
			rationale: stringSchema('Required submission rationale.'),
			noteIds: arraySchema(
				integerSchema('Note ID'),
				'Note IDs backing this draft — required for submit.',
			),
			note_ids: arraySchema(integerSchema('Note ID'), 'Alias of noteIds'),
			chapter: stringSchema('Chapter for the potential spell — required for submit.'),
			draftId: integerSchema('Draft ID — required for approve and dismiss.'),
		},
		['action'],
		'Manage draft spells: submit, approve, or dismiss.',
	),
	handler(ctx, input) {
		if (!ctx.db) {
			return toolFailure(
				'system',
				'system_error',
				'Cannot manage drafts without a database.',
				'No database connection available.',
				{ recovery: 'Initialize grimoire with a database to use draft features.' },
			);
		}
		try {
			switch (input.action) {
				case 'submit': {
					const noteIds = [...new Set([...(input.noteIds ?? []), ...(input.note_ids ?? [])])];
					assertNoteIds(ctx.db, noteIds);
					const result = submitDraft(ctx.db, {
						title: input.title,
						rationale: input.rationale,
						noteIds,
						chapter: input.chapter,
					});
					return toolSuccess(
						`Submitted draft #${result.id} "${input.title}".`,
						{ action: 'submit', draftId: result.id },
						{ next: [reviewViewNext('drafts')] },
					);
				}
				case 'approve': {
					approveDraft(ctx.db, input.draftId);
					return toolSuccess(
						`Approved draft #${input.draftId}.`,
						{ action: 'approve', draftId: input.draftId },
						{
							next: [
								useToolNext(inscribeSpellToolName, 'Inscribe the approved draft as a new spell.'),
							],
						},
					);
				}
				case 'dismiss': {
					dismissDraft(ctx.db, input.draftId);
					return toolSuccess(
						`Dismissed draft #${input.draftId}.`,
						{ action: 'dismiss', draftId: input.draftId },
						{ next: [reviewViewNext('notes')] },
					);
				}
			}
		} catch (error) {
			return translateToolError(error);
		}
	},
});

export const manageDraftTool: import('./tool_metadata.ts').GrimoireToolDefinition<
	ManageDraftInput,
	ToolResult<Record<string, unknown>>
> = {
	...manageDraftOperation,
	whenToUse: 'Propose, approve, or dismiss drafts backed by notes.',
	whenNotToUse: 'Create directly with inscribe_spell.',
	supportsClarification: false,
	targetKinds: ['draft'],
	inputDescriptions: {
		action: 'Draft action: submit, approve, or dismiss.',
		title: 'Draft title (submit only).',
		rationale: 'Why this draft should become a spell (submit only).',
		noteIds: 'IDs of notes backing this draft (submit only).',
		chapter: 'Chapter for the potential spell (submit only).',
		draftId: 'ID of the draft (approve/dismiss only).',
	},
	outputDescription: 'The result of the draft action.',
};
