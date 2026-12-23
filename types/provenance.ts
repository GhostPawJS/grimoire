/** The `provenance` namespace: where adopted spells come from. */
import type { GrimoireDb } from './database.ts';

type ProvenanceSourceType = 'agentskillhub' | 'github' | 'local';

type ProvenanceRow = {
	spell_path: string;
	source_type: string;
	source_url: string | null;
	source_repo: string | null;
	source_path: string | null;
	source_commit: string | null;
	source_version: string | null;
	imported_at: string;
	updated_at: string | null;
};

interface Provenance {
	spellPath: string;
	sourceType: ProvenanceSourceType;
	sourceUrl: string | null;
	sourceRepo: string | null;
	sourcePath: string | null;
	sourceCommit: string | null;
	sourceVersion: string | null;
	importedAt: string;
	updatedAt: string | null;
}

interface ProvenanceInput {
	spellPath: string;
	sourceType: ProvenanceSourceType;
	sourceUrl?: string;
	sourceRepo?: string;
	sourcePath?: string;
	sourceCommit?: string;
	sourceVersion?: string;
}

declare function allProvenance(db: GrimoireDb): Provenance[];

declare function deleteProvenance(db: GrimoireDb, spellPath: string): void;

declare function getProvenance(db: GrimoireDb, spellPath: string): Provenance | undefined;

declare function initProvenanceTables(db: GrimoireDb): void;

declare function mapProvenanceRow(row: ProvenanceRow): Provenance;

declare function recordProvenance(db: GrimoireDb, input: ProvenanceInput): void;

declare function updateProvenance(db: GrimoireDb, input: ProvenanceInput): void;

export type { Provenance, ProvenanceInput, ProvenanceRow, ProvenanceSourceType };
export {
	allProvenance,
	deleteProvenance,
	getProvenance,
	initProvenanceTables,
	mapProvenanceRow,
	recordProvenance,
	updateProvenance,
};
