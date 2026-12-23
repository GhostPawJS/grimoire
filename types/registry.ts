/** The `registry` namespace: searching public skill registries. */
import type { GrimoireDb } from './database.ts';

type RegistrySource = 'agentskillhub' | 'github';

type RegistryEntryRow = {
	id: number;
	source: string;
	slug: string;
	name: string;
	description: string | null;
	adoption_count: number | null;
	source_repo: string | null;
	source_path: string | null;
	fetch_url: string | null;
	last_seen: string;
};

interface RegistryEntry {
	id: number;
	source: RegistrySource;
	slug: string;
	name: string;
	description: string | null;
	adoptionCount: number | null;
	sourceRepo: string | null;
	sourcePath: string | null;
	fetchUrl: string | null;
	lastSeen: string;
}

interface UpsertRegistryEntryInput {
	source: RegistrySource;
	slug: string;
	name: string;
	description?: string;
	adoptionCount?: number;
	sourceRepo?: string;
	sourcePath?: string;
	fetchUrl?: string;
}

type SearchResult = {
	source: RegistrySource;
	slug: string;
	name: string;
	description: string;
	adoptionCount?: number;
	sourceRepo: string;
	sourcePath?: string;
	fetchUrl: string;
};

type SearchSkillsOptions = {
	onWarning?: (warning: { code: 'auth_required' | 'path_unresolved'; message: string }) => void;
	sources?: Array<'agentskillhub' | 'github'>;
	limit?: number;
};

type RepoAnalysis = {
	repo: string;
	branch: string;
	skills: Array<{
		name: string;
		path: string;
		description: string;
		alreadyImported?: boolean;
	}>;
};

type RefreshIndexOptions = {
	searchTerms?: string[];
};

declare function analyzeRepo(url: string): Promise<RepoAnalysis>;

declare function initRegistryTables(db: GrimoireDb): void;

declare function mapRegistryRow(row: RegistryEntryRow): RegistryEntry;

declare function refreshIndex(
	db: GrimoireDb,
	options?: RefreshIndexOptions,
): Promise<{
	added: number;
	updated: number;
}>;

declare function searchIndex(db: GrimoireDb, query: string): RegistryEntry[];

declare function searchSkills(
	query: string,
	options?: SearchSkillsOptions,
): Promise<SearchResult[]>;

declare function upsertIndexEntry(
	db: GrimoireDb,
	input: UpsertRegistryEntryInput,
): {
	id: number;
};

export type {
	RefreshIndexOptions,
	RegistryEntry,
	RegistryEntryRow,
	RegistrySource,
	RepoAnalysis,
	SearchResult,
	SearchSkillsOptions,
	UpsertRegistryEntryInput,
};
export {
	analyzeRepo,
	initRegistryTables,
	mapRegistryRow,
	refreshIndex,
	searchIndex,
	searchSkills,
	upsertIndexEntry,
};
