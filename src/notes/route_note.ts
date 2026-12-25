import type { GrimoireDb } from '../database.ts';
import { GrimoireValidationError } from '../errors.ts';
import { isValidSpellName } from '../spec/validate_skill_md.ts';
import { updatePendingNote } from './update_pending_note.ts';

export function assertNotePath(path: string): void {
	const parts = typeof path === 'string' ? path.split('/') : [];
	if (parts.length !== 2 || !parts.every(isValidSpellName))
		throw new GrimoireValidationError('Expected a valid <chapter>/<spell> path');
}

export function routeNote(db: GrimoireDb, noteId: number, domain: string): void {
	assertNotePath(domain);
	updatePendingNote(db, noteId, 'domain = ?', domain);
}
