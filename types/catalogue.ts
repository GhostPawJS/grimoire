/** The `catalogue` namespace: taking stock of all spells. */
import type { GrimoireDb } from './database.ts';
import type { CatalogueSnapshot, OrphanCluster } from './health.ts';

type CatalogueOptions = {
	gitDir?: string;
	staleDays?: number;
	dormantDays?: number;
	oversizeLines?: number;
	routingThreshold?: number;
	clusteringThreshold?: number;
	resonanceHalfLife?: number;
	now?: number;
};

type SpellHealth = {
	path: string;
	staleness: number;
	oversizeRatio: number;
	resonanceWeight: number;
	health: number;
	sealVelocity: number;
	isStale: boolean;
	isDormant: boolean;
	isOversized: boolean;
};

type ChapterBalance = {
	chapter: string;
	spellCount: number;
	pendingNotes: number;
	noteLoadRatio: number;
};

declare function catalogue(
	root: string,
	db: GrimoireDb,
	options?: CatalogueOptions,
): CatalogueSnapshot;

declare function clusterOrphans(db: GrimoireDb, threshold?: number): OrphanCluster[];

declare function computeChapterBalance(
	spellsByChapter: Map<string, number>,
	notesByChapter: Map<string, number>,
): ChapterBalance[];

declare function computeSealVelocity(sealTimestamps: number[], now: number): number;

declare function computeSpellHealth(
	staleness: number,
	oversizeRatio: number,
	resonanceWeight: number,
): number;

declare function computeStaleness(
	lastSealTs: number,
	lastReadTs: number | null,
	now: number,
	staleDays: number,
	dormantDays: number,
): {
	isStale: boolean;
	isDormant: boolean;
	staleness: number;
};

declare function routeNotes(
	db: GrimoireDb,
	spellDescriptions: Map<string, string>,
	threshold?: number,
): number;

export type { CatalogueOptions, ChapterBalance, OrphanCluster, SpellHealth };
export {
	catalogue,
	clusterOrphans,
	computeChapterBalance,
	computeSealVelocity,
	computeSpellHealth,
	computeStaleness,
	routeNotes,
};
