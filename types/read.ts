/** The `read` namespace: everything that only looks. */
export { pendingDrafts } from './drafts.ts';
export { allResonance, eventsSince, resonance } from './events.ts';
export {
	allRanks,
	diff,
	history,
	isGitAvailable,
	pendingChanges,
	rank,
	tier,
	tierInfo,
} from './git.ts';
export { catalogueReadiness, readCatalogue } from './health.ts';
export { buildIndex, formatIndex } from './indexing.ts';
export { listNotes, noteCounts, pendingNoteCount, pendingNotes } from './notes.ts';
export { allProvenance, getProvenance } from './provenance.ts';
export { searchIndex } from './registry.ts';
export { countBodyLines, parseSkillMd, serializeSkillMd, validateSkillMd } from './spec.ts';
export { getContent, getSpell, listChapters, listSpells, renderContent } from './spells.ts';
export { checkTierRequirements, validate, validateAll } from './validation.ts';
