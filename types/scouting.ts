/** The `scouting` namespace: adopting skills and following their changes. */
import type { GrimoireDb } from './database.ts';
import type { HistoryEntry } from './git.ts';
import type { Provenance, ProvenanceInput } from './provenance.ts';
import type { DuplicationWarning, Spell } from './spells.ts';

type ResolvedSource = {
	type: 'github' | 'agentskillhub' | 'local' | 'git';
	url?: string;
	owner?: string;
	repo?: string;
	ref?: string;
	subpath?: string;
	slug?: string;
};

type DiscoveredSkill = {
	name: string;
	description: string;
	localPath: string;
	repoPath?: string;
	valid: boolean;
	errors: string[];
	warnings: string[];
};

type FetchHandle = {
	source: string;
	resolvedRepo?: string;
	resolvedCommit?: string;
	skills: DiscoveredSkill[];
	cleanup: () => void;
};

type AdoptSpellOptions = {
	strict?: boolean;
	chapter?: string;
	provenance?: ProvenanceInput;
	now?: number;
	gitDir?: string;
};

type AdoptSpellResult = {
	spell: Spell;
	warnings: DuplicationWarning[];
	provenance?: Provenance;
};

type AdoptResult = {
	adopted: AdoptSpellResult[];
	skipped: string[];
	errors: Array<{
		path: string;
		error: string;
		code?: string;
	}>;
};

type ScoutOptions = {
	strict?: boolean;
	gitDir?: string;
	chapter?: string;
	filter?: (skill: DiscoveredSkill) => boolean;
};

type ScoutResult = {
	imported: AdoptSpellResult[];
	skipped: string[];
	errors: Array<{
		path: string;
		error: string;
		code?: string;
	}>;
};

type UpdateCheck = {
	spellPath: string;
	provenance: Provenance;
	latestCommit?: string;
	hasLocalEvolution: boolean;
	localRank: number;
};

type Reconciliation = {
	spellPath: string;
	originalContent: string;
	currentContent: string;
	upstreamContent: string;
	localRank: number;
	sealHistory: HistoryEntry[];
};

type ApplyUpdateResult =
	| {
			applied: true;
			newRank: number;
	  }
	| {
			applied: false;
			reconciliation: Reconciliation;
	  };

declare function adoptSpell(
	root: string,
	db: GrimoireDb | undefined,
	localPath: string,
	options?: AdoptSpellOptions,
): AdoptSpellResult;

declare function adoptSpells(
	root: string,
	db: GrimoireDb | undefined,
	localPaths: string[],
	options?: AdoptSpellOptions,
): AdoptResult;

declare function applyUpdate(
	root: string,
	db: GrimoireDb,
	spellPath: string,
	options?: {
		gitDir?: string;
		strict?: boolean;
	},
): Promise<ApplyUpdateResult>;

declare function checkUpdates(
	root: string,
	db: GrimoireDb,
	options?: {
		gitDir?: string;
	},
): Promise<UpdateCheck[]>;

declare function fetchSkills(
	source: string,
	options?: {
		strict?: boolean;
	},
): Promise<FetchHandle>;

declare function resolveSource(source: string): ResolvedSource;

declare function scout(
	root: string,
	db: GrimoireDb,
	source: string,
	options?: ScoutOptions,
): Promise<ScoutResult>;

export type {
	AdoptResult,
	AdoptSpellOptions,
	AdoptSpellResult,
	ApplyUpdateResult,
	DiscoveredSkill,
	FetchHandle,
	Reconciliation,
	ResolvedSource,
	ScoutOptions,
	ScoutResult,
	UpdateCheck,
};
export { adoptSpell, adoptSpells, applyUpdate, checkUpdates, fetchSkills, resolveSource, scout };
