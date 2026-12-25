import type { GrimoireDb } from '../database.ts';
import { DEFAULTS } from '../defaults.ts';
import { trigramJaccard } from '../lib/trigram_jaccard.ts';

export const unroutedNotes =
	"FROM spell_notes WHERE status = 'pending' AND (domain IS NULL OR instr(domain, '/') = 0)";

export function routeNotes(
	db: GrimoireDb,
	spellDescriptions: Map<string, string>,
	threshold?: number,
): number {
	const t = threshold ?? DEFAULTS.routingThreshold;

	const rows = db
		.prepare(`SELECT id, content, domain ${unroutedNotes}`)
		.all<{ id: number; content: string; domain: string | null }>();

	let routed = 0;

	for (const row of rows) {
		let bestPath: string | undefined;
		let bestScore = 0;

		for (const [path, description] of spellDescriptions) {
			if (row.domain !== null && !path.startsWith(`${row.domain}/`)) continue;
			const score = trigramJaccard(row.content, description);
			if (score > bestScore) {
				bestScore = score;
				bestPath = path;
			}
		}

		if (bestPath !== undefined && bestScore > t) {
			db.prepare('UPDATE spell_notes SET domain = ? WHERE id = ?').run(bestPath, row.id);
			routed++;
		}
	}

	return routed;
}
