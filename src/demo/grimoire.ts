/** What the demo uses of the published package, and two small helpers that the package keeps to itself. */
import {
	catalogue,
	drafts,
	events,
	git,
	health,
	type indexing,
	notes,
	provenance,
	registry,
	spec,
	type spells,
} from '@ghostpaw/grimoire';

export type * from '@ghostpaw/grimoire';
export {
	DEFAULTS,
	GrimoireNotFoundError,
	GrimoireValidationError,
	initGrimoireTables,
	resolveNow,
	withTransaction,
} from '@ghostpaw/grimoire';
export type CatalogueOptions = catalogue.CatalogueOptions;
export type CatalogueSnapshot = health.CatalogueSnapshot;
export type DuplicationWarning = spells.DuplicationWarning;
export type IndexEntry = indexing.IndexEntry;
export type IndexOptions = indexing.IndexOptions;
export type InscribeInput = spells.InscribeInput;
export type InscribeResult = spells.InscribeResult;
export type RegistryEntry = registry.RegistryEntry;
export type RegistrySource = registry.RegistrySource;
export type ResonanceResult = events.ResonanceResult;
export type SearchResult = registry.SearchResult;
export type Spell = spells.Spell;
export type SpellEventRow = events.SpellEventRow;
export type Tier = git.Tier;
export const {
	clusterOrphans,
	computeChapterBalance,
	computeSealVelocity,
	computeSpellHealth,
	computeStaleness,
	routeNotes,
} = catalogue;
export const { pendingDrafts, submitDraft } = drafts;
export const { allResonance, logEvent, mapEventRow, resonance } = events;
export const { tier } = git;
export const { readCatalogue, saveCatalogue } = health;
export const { dropNote, noteCounts, pendingNoteCount, pendingNotes } = notes;
export const { getProvenance, recordProvenance } = provenance;
export const { searchIndex, upsertIndexEntry } = registry;
export const { countBodyLines, parseSkillMd, validateSkillMd } = spec;

export interface DiscoveredSpell {
	name: string;
	chapter: string;
	path: string;
}

export const isValidSpellName = (name: string): boolean =>
	name.length <= 64 && /^[a-z0-9]+(-[a-z0-9]+)*$/.test(name);

function trigrams(text: string): Set<string> {
	const normal = text.toLowerCase().trim();
	if (normal.length < 3) return new Set(normal ? [normal] : []);
	return new Set(Array.from({ length: normal.length - 2 }, (_, at) => normal.slice(at, at + 3)));
}

/** How much two texts have in common, from 0 to 1. */
export function trigramJaccard(a: string, b: string): number {
	const [first, second] = [trigrams(a), trigrams(b)];
	if (first.size === 0 && second.size === 0) return 1;
	const shared = [...first].filter((piece) => second.has(piece)).length;
	return shared / (first.size + second.size - shared);
}
