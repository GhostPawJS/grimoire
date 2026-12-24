/** The published package with its namespaces flattened, as the tests use them. */
import './sandbox.ts';
import {
	catalogue as catalogues,
	drafts,
	events,
	git,
	health,
	indexing,
	notes,
	provenance,
	registry,
	scouting,
	skills,
	soul,
	spec,
	spells,
	tools,
	validation,
} from '@ghostpaw/grimoire';

export type * from '@ghostpaw/grimoire';
export {
	DEFAULTS,
	GrimoireConflictError,
	GrimoireError,
	GrimoireInvariantError,
	GrimoireNotFoundError,
	GrimoireStateError,
	GrimoireValidationError,
	init,
	initGrimoireTables,
	isGrimoireError,
	read,
	resolveNow,
	tools,
	withTransaction,
	write,
} from '@ghostpaw/grimoire';
export type CatalogueOptions = catalogues.CatalogueOptions;
export type ChapterBalance = catalogues.ChapterBalance;
export type OrphanCluster = catalogues.OrphanCluster;
export type SpellHealth = catalogues.SpellHealth;
export type DraftStatus = drafts.DraftStatus;
export type SpellDraft = drafts.SpellDraft;
export type SpellDraftRow = drafts.SpellDraftRow;
export type SubmitDraftInput = drafts.SubmitDraftInput;
export type LogEventInput = events.LogEventInput;
export type ResonanceColor = events.ResonanceColor;
export type ResonanceOptions = events.ResonanceOptions;
export type ResonanceResult = events.ResonanceResult;
export type SpellEvent = events.SpellEvent;
export type SpellEventRow = events.SpellEventRow;
export type SpellEventType = events.SpellEventType;
export type GitContext = git.GitContext;
export type HistoryEntry = git.HistoryEntry;
export type PendingChange = git.PendingChange;
export type PendingChangesResult = git.PendingChangesResult;
export type RollbackResult = git.RollbackResult;
export type SealResult = git.SealResult;
export type Tier = git.Tier;
export type TierInfo = git.TierInfo;
export type CatalogueReadiness = health.CatalogueReadiness;
export type CatalogueReadinessReason = health.CatalogueReadinessReason;
export type CatalogueSnapshot = health.CatalogueSnapshot;
export type CatalogueSnapshotRow = health.CatalogueSnapshotRow;
export type SaveCatalogueInput = health.SaveCatalogueInput;
export type IndexEntry = indexing.IndexEntry;
export type IndexOptions = indexing.IndexOptions;
export type DropNoteInput = notes.DropNoteInput;
export type NoteCountRecord = notes.NoteCountRecord;
export type NoteListOptions = notes.NoteListOptions;
export type NoteStatus = notes.NoteStatus;
export type SpellNote = notes.SpellNote;
export type SpellNoteRow = notes.SpellNoteRow;
export type Provenance = provenance.Provenance;
export type ProvenanceInput = provenance.ProvenanceInput;
export type ProvenanceRow = provenance.ProvenanceRow;
export type ProvenanceSourceType = provenance.ProvenanceSourceType;
export type RefreshIndexOptions = registry.RefreshIndexOptions;
export type RegistryEntry = registry.RegistryEntry;
export type RegistryEntryRow = registry.RegistryEntryRow;
export type RegistrySource = registry.RegistrySource;
export type RepoAnalysis = registry.RepoAnalysis;
export type SearchResult = registry.SearchResult;
export type SearchSkillsOptions = registry.SearchSkillsOptions;
export type UpsertRegistryEntryInput = registry.UpsertRegistryEntryInput;
export type AdoptResult = scouting.AdoptResult;
export type AdoptSpellOptions = scouting.AdoptSpellOptions;
export type AdoptSpellResult = scouting.AdoptSpellResult;
export type ApplyUpdateResult = scouting.ApplyUpdateResult;
export type DiscoveredSkill = scouting.DiscoveredSkill;
export type FetchHandle = scouting.FetchHandle;
export type Reconciliation = scouting.Reconciliation;
export type ResolvedSource = scouting.ResolvedSource;
export type ScoutOptions = scouting.ScoutOptions;
export type ScoutResult = scouting.ScoutResult;
export type UpdateCheck = scouting.UpdateCheck;
export type SkillMdFrontmatter = spec.SkillMdFrontmatter;
export type SkillMdParseResult = spec.SkillMdParseResult;
export type SkillMdValidationResult = spec.SkillMdValidationResult;
export type DuplicationWarning = spells.DuplicationWarning;
export type InscribeInput = spells.InscribeInput;
export type InscribeResult = spells.InscribeResult;
export type ListSpellsOptions = spells.ListSpellsOptions;
export type RenderContentOptions = spells.RenderContentOptions;
export type RenderedContent = spells.RenderedContent;
export type RepairFix = spells.RepairFix;
export type RepairResult = spells.RepairResult;
export type Spell = spells.Spell;
export type SpellFiles = spells.SpellFiles;
export type GrimoireToolContext = tools.GrimoireToolContext;
export type JsonSchema = tools.JsonSchema;
export type JsonSchemaType = tools.JsonSchemaType;
export type ToolBaseResult = tools.ToolBaseResult;
export type ToolClarificationCode = tools.ToolClarificationCode;
export type ToolDefinitionRegistry = tools.ToolDefinitionRegistry;
export type ToolEntityKind = tools.ToolEntityKind;
export type ToolEntityKindSet = tools.ToolEntityKindSet;
export type ToolEntityRef = tools.ToolEntityRef;
export type ToolErrorCode = tools.ToolErrorCode;
export type ToolErrorKind = tools.ToolErrorKind;
export type ToolFailure = tools.ToolFailure;
export type ToolInputDescriptions = tools.ToolInputDescriptions;
export type ToolMappingEntry = tools.ToolMappingEntry;
export type ToolNeedsClarification = tools.ToolNeedsClarification;
export type ToolNextStepHint = tools.ToolNextStepHint;
export type ToolNextStepHintKind = tools.ToolNextStepHintKind;
export type ToolOutcomeKind = tools.ToolOutcomeKind;
export type ToolOutputDescription = tools.ToolOutputDescription;
export type ToolSideEffects = tools.ToolSideEffects;
export type ToolWarning = tools.ToolWarning;
export type ToolWarningCode = tools.ToolWarningCode;
export type SpellValidationResult = validation.SpellValidationResult;
export type ValidationIssue = validation.ValidationIssue;
export type ValidationSeverity = validation.ValidationSeverity;
export type GrimoireToolDefinition<
	TInput = Record<string, unknown>,
	TResult extends ToolResult = ToolResult,
> = tools.GrimoireToolDefinition<TInput, TResult>;
export type ToolResult<T = unknown> = tools.ToolResult<T>;
export type ToolSuccess<T = unknown> = tools.ToolSuccess<T>;
export const {
	clusterOrphans,
	computeChapterBalance,
	computeSealVelocity,
	computeSpellHealth,
	computeStaleness,
	catalogue,
	routeNotes,
} = catalogues;
export const {
	approveDraft,
	dismissDraft,
	initDraftTables,
	mapDraftRow,
	pendingDrafts,
	submitDraft,
} = drafts;
export const { allResonance, eventsSince, initEventTables, logEvent, mapEventRow, resonance } =
	events;
export const {
	allRanks,
	diff,
	history,
	isGitAvailable,
	pendingChanges,
	rank,
	rollback,
	seal,
	tier,
	tierInfo,
} = git;
export const { catalogueReadiness, initHealthTables, mapHealthRow, readCatalogue, saveCatalogue } =
	health;
export const { buildIndex, formatIndex } = indexing;
export const {
	distill,
	dropNote,
	dropNotes,
	enforceNoteCap,
	expireNotes,
	initNoteTables,
	listNotes,
	mapNoteRow,
	normalizeNoteContent,
	noteCounts,
	pendingNoteCount,
	pendingNotes,
} = notes;
export const {
	allProvenance,
	deleteProvenance,
	getProvenance,
	initProvenanceTables,
	mapProvenanceRow,
	recordProvenance,
	updateProvenance,
} = provenance;
export const {
	analyzeRepo,
	initRegistryTables,
	mapRegistryRow,
	refreshIndex,
	searchIndex,
	searchSkills,
	upsertIndexEntry,
} = registry;
export const {
	adoptSpell,
	adoptSpells,
	applyUpdate,
	checkUpdates,
	fetchSkills,
	resolveSource,
	scout,
} = scouting;
export const {
	archiveAndPruneSpellsSkill,
	decomposeOversizedSpellsSkill,
	defineGrimoireSkill,
	distillNotesIntoSpellsSkill,
	evolveSpellThroughTiersSkill,
	getGrimoireSkillByName,
	grimoireSkills,
	handleEdgeCasesGracefullySkill,
	honeSpellFromEvidenceSkill,
	inscribeSpellsCorrectlySkill,
	listGrimoireSkills,
	maintainGrimoireHealthSkill,
	reconcileUpstreamUpdatesSkill,
	reorganizeSpellChaptersSkill,
	resolveValidationFailuresSkill,
	scoutAndAdoptSkillsSkill,
	searchAndRetrieveSpellsSkill,
} = skills;
export const {
	grimoireSoul,
	grimoireSoulEssence,
	grimoireSoulTraits,
	renderGrimoireSoulPromptFoundation,
} = soul;
export const {
	countBodyLines,
	normalizeFrontmatter,
	parseFrontmatterYaml,
	parseSkillMd,
	serializeSkillMd,
	validateSkillMd,
} = spec;
export const {
	deleteSpell,
	getContent,
	getSpell,
	inscribe,
	listChapters,
	listSpells,
	moveSpell,
	renderContent,
	repair,
	repairAll,
	shelve,
	unshelve,
	updateSpell,
} = spells;
export const {
	arraySchema,
	askUserNext,
	booleanSchema,
	catalogueNext,
	defineGrimoireTool,
	dropNoteTool,
	dropNoteToolName,
	enumSchema,
	getGrimoireToolByName,
	grimoireTools,
	honeNext,
	honeSpellTool,
	honeSpellToolName,
	inscribeSpellTool,
	inscribeSpellToolName,
	inspectGrimoireItemTool,
	inspectGrimoireItemToolName,
	inspectSpellNext,
	integerSchema,
	listGrimoireToolDefinitions,
	literalSchema,
	manageDraftTool,
	manageDraftToolName,
	manageSpellNext,
	manageSpellTool,
	manageSpellToolName,
	numberSchema,
	objectSchema,
	oneOfSchema,
	retryNext,
	reviewGrimoireTool,
	reviewGrimoireToolName,
	reviewViewNext,
	runCatalogueTool,
	runCatalogueToolName,
	scoutSkillsTool,
	scoutSkillsToolName,
	searchGrimoireTool,
	searchGrimoireToolName,
	searchNext,
	stringSchema,
	summarizeCount,
	summarizeSpellAction,
	toDraftRef,
	toIndexEntryRef,
	toNoteRef,
	toProvenanceRef,
	toSpellPathRef,
	toSpellRef,
	toolFailure,
	toolMapping,
	toolNeedsClarification,
	toolNoOp,
	toolSuccess,
	toolWarning,
	translateToolError,
	updateSpellTool,
	useToolNext,
	withToolHandling,
} = tools;
export const { checkTierRequirements, validate, validateAll } = validation;
