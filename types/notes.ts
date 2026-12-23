/** The `notes` namespace: observations from practice. */
import type { GrimoireDb } from './database.ts';

type NoteStatus = 'pending' | 'distilled' | 'expired';

type SpellNoteRow = {
	id: number;
	source: string;
	source_id: string | null;
	content: string;
	domain: string | null;
	status: string;
	distilled_by: string | null;
	created_at: number;
};

interface SpellNote {
	id: number;
	source: string;
	sourceId: string | null;
	content: string;
	domain: string | null;
	status: NoteStatus;
	distilledBy: string | null;
	createdAt: number;
}

interface DropNoteInput {
	source: string;
	sourceId?: string;
	content: string;
	domain?: string;
	now?: number;
}

interface NoteListOptions {
	domain?: string;
	status?: NoteStatus;
	limit?: number;
	offset?: number;
}

interface NoteCountRecord {
	source: string;
	domain: string | null;
	count: number;
}

declare function distill(db: GrimoireDb, noteId: number, spellPath: string): void;

declare function dropNote(
	db: GrimoireDb,
	input: DropNoteInput,
): {
	id: number;
};

declare function dropNotes(
	db: GrimoireDb,
	inputs: DropNoteInput[],
): {
	ids: number[];
};

declare function enforceNoteCap(
	db: GrimoireDb,
	cap: number,
): {
	expired: number;
};

declare function expireNotes(
	db: GrimoireDb,
	maxAgeMs: number,
	now?: number,
): {
	expired: number;
};

declare function initNoteTables(db: GrimoireDb): void;

declare function listNotes(db: GrimoireDb, options?: NoteListOptions): SpellNote[];

declare function mapNoteRow(row: SpellNoteRow): SpellNote;

declare function normalizeNoteContent(content: string): string;

declare function noteCounts(db: GrimoireDb): NoteCountRecord[];

declare function pendingNoteCount(db: GrimoireDb): number;

declare function pendingNotes(db: GrimoireDb, domain?: string): SpellNote[];

export type {
	DropNoteInput,
	NoteCountRecord,
	NoteListOptions,
	NoteStatus,
	SpellNote,
	SpellNoteRow,
};
export {
	distill,
	dropNote,
	dropNotes,
	enforceNoteCap,
	expireNotes,
	initNoteTables,
	listNotes,
	mapNoteRow,
	normalizeNoteContent,
	noteCounts,
	pendingNoteCount,
	pendingNotes,
};
