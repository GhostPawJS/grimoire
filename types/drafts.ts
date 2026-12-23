/** The `drafts` namespace: proposals for spells. */
import type { GrimoireDb } from './database.ts';

type DraftStatus = 'pending' | 'approved' | 'dismissed';

type SpellDraftRow = {
	id: number;
	title: string;
	rationale: string;
	note_ids: string;
	chapter: string;
	status: string;
	created_at: number;
};

interface SpellDraft {
	id: number;
	title: string;
	rationale: string;
	noteIds: number[];
	chapter: string;
	status: DraftStatus;
	createdAt: number;
}

interface SubmitDraftInput {
	title: string;
	rationale: string;
	noteIds: number[];
	chapter: string;
	now?: number;
}

declare function approveDraft(db: GrimoireDb, draftId: number): void;

declare function dismissDraft(db: GrimoireDb, draftId: number): void;

declare function initDraftTables(db: GrimoireDb): void;

declare function mapDraftRow(row: SpellDraftRow): SpellDraft;

declare function pendingDrafts(db: GrimoireDb): SpellDraft[];

declare function submitDraft(
	db: GrimoireDb,
	input: SubmitDraftInput,
): {
	id: number;
};

export type { DraftStatus, SpellDraft, SpellDraftRow, SubmitDraftInput };
export { approveDraft, dismissDraft, initDraftTables, mapDraftRow, pendingDrafts, submitDraft };
