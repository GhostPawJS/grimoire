import type { GrimoireDb } from '../database.ts';
import { GrimoireValidationError } from '../errors.ts';
import { updatePendingNote } from './update_pending_note.ts';

export function distill(
	db: GrimoireDb,
	noteId: number,
	spellPath?: string | null,
	reason?: string,
): void {
	const trimmedReason = reason?.trim() || null;
	if (!spellPath?.trim() && !trimmedReason)
		throw new GrimoireValidationError('Provide a spell or reason');
	updatePendingNote(
		db,
		noteId,
		"status = 'distilled', distilled_by = ?, reason = ?",
		spellPath ?? null,
		trimmedReason,
	);
}
