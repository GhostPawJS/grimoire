/** The `health` namespace: results of past catalogue runs. */
import type { GrimoireDb } from './database.ts';

type CatalogueSnapshotRow = {
	id: number;
	computed_at: string;
	total_spells: number;
	chapter_distribution: string;
	rank_distribution: string;
	stale_spells: string;
	dormant_spells: string;
	oversized_spells: string;
	pending_notes: number;
	notes_routed: number;
	orphan_clusters: string;
	drafts_queued: number;
	chapter_balance: string;
	spell_health: string;
	seal_velocity: string;
};

interface OrphanCluster {
	noteIds: number[];
	memberCount: number;
	sourceCount: number;
	suggestedTerms: string[];
}

interface CatalogueSnapshot {
	warnings?: {
		code: 'notes_expired' | 'projected';
		message: string;
	}[];
	id: number;
	computedAt: string;
	totalSpells: number;
	chapterDistribution: Record<string, number>;
	rankDistribution: Record<string, number>;
	staleSpells: string[];
	dormantSpells: string[];
	oversizedSpells: string[];
	pendingNotes: number;
	notesRouted: number;
	orphanClusters: OrphanCluster[];
	draftsQueued: number;
	chapterBalance: Record<string, number>;
	spellHealth: Record<string, number>;
	sealVelocity: Record<string, number>;
}

type CatalogueReadinessReason = 'no_prior_run' | 'new_notes' | 'new_events' | 'idle';

interface CatalogueReadiness {
	ready: boolean;
	reason: CatalogueReadinessReason;
	/** ISO timestamp of the most recent catalogue run, or null if never run. */
	lastCatalogueAt: string | null;
	/** Pending notes created after the last catalogue run. */
	newNotesSince: number;
	/** Spell events recorded after the last catalogue run. */
	newEventsSince: number;
}

type SaveCatalogueInput = {
	computedAt: string;
	totalSpells: number;
	chapterDistribution: Record<string, number>;
	rankDistribution: Record<string, number>;
	staleSpells: string[];
	dormantSpells: string[];
	oversizedSpells: string[];
	pendingNotes: number;
	notesRouted: number;
	orphanClusters: OrphanCluster[];
	draftsQueued: number;
	chapterBalance: Record<string, number>;
	spellHealth: Record<string, number>;
	sealVelocity: Record<string, number>;
};

declare function catalogueReadiness(db: GrimoireDb): CatalogueReadiness;

declare function initHealthTables(db: GrimoireDb): void;

declare function mapHealthRow(row: CatalogueSnapshotRow): CatalogueSnapshot;

declare function readCatalogue(db: GrimoireDb): CatalogueSnapshot | undefined;

declare function saveCatalogue(
	db: GrimoireDb,
	input: SaveCatalogueInput,
): {
	id: number;
};

export type {
	CatalogueReadiness,
	CatalogueReadinessReason,
	CatalogueSnapshot,
	CatalogueSnapshotRow,
	OrphanCluster,
	SaveCatalogueInput,
};
export { catalogueReadiness, initHealthTables, mapHealthRow, readCatalogue, saveCatalogue };
