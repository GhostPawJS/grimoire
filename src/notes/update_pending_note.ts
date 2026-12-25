import type { GrimoireDb } from '../database.ts';
import { GrimoireNotFoundError, GrimoireValidationError } from '../errors.ts';

export function updatePendingNote(
	db: GrimoireDb,
	id: number,
	assignment: string,
	...values: (string | null)[]
): void {
	if (!Number.isSafeInteger(id) || id < 1)
		throw new GrimoireValidationError('Expected a positive safe integer note ID');
	const result = db
		.prepare(`UPDATE spell_notes SET ${assignment} WHERE id = ? AND status = 'pending'`)
		.run(...values, id);
	if (Number(result.changes) === 0)
		throw new GrimoireNotFoundError(`Note ${id} not found or not pending`);
}
