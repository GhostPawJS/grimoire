/** The `indexing` namespace: the overview of all spells. */
import type { Tier } from './git.ts';

type IndexEntry = {
	path: string;
	chapter: string;
	name: string;
	tier: Tier;
	rank: number;
	description: string;
};

type IndexOptions = {
	chapters?: string[];
	gitDir?: string;
};

declare function buildIndex(root: string, options?: IndexOptions): IndexEntry[];

declare function formatIndex(entries: IndexEntry[]): string;

export type { IndexEntry, IndexOptions };
export { buildIndex, formatIndex };
