import type { GrimoireDb } from '../database.ts';
import { GrimoireValidationError } from '../errors.ts';
import { updatePendingNote } from './update_pending_note.ts';

export function expireNote(db: GrimoireDb, noteId: number, reason: string): void {
	if (typeof reason !== 'string' || !reason.trim())
		throw new GrimoireValidationError('Expected a non-empty reason');
	updatePendingNote(db, noteId, "status = 'expired', reason = ?", reason.trim());
}
