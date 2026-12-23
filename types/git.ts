/** The `git` namespace: history, ranks and sealing. */

import type { GrimoireDb } from './database.ts';

interface GitContext {
	root: string;
	gitDir?: string;
}

type Tier = 'Uncheckpointed' | 'Apprentice' | 'Journeyman' | 'Expert' | 'Master';

type TierInfo = {
	tier: Tier;
	rank: number;
	sealsToNextTier: number;
};

type SealResult = {
	commitHash: string;
	sealedPaths: string[];
	ranks: Record<string, number>;
};

type RollbackResult = {
	success: boolean;
	restoredRef?: string;
};

type PendingChange = {
	status: 'created' | 'modified' | 'deleted';
	filePath: string;
};

type PendingChangesResult = {
	spellPath: string;
	changes: PendingChange[];
};

type HistoryEntry = {
	shortHash?: string;
	subject?: string;
	hash: string;
	message: string;
	date: string;
	files: string[];
};

declare function allRanks(ctx: GitContext): Record<string, number>;

declare function diff(ctx: GitContext, path: string): string;

declare function history(ctx: GitContext, path?: string): HistoryEntry[];

declare function isGitAvailable(): boolean;

declare function pendingChanges(ctx: GitContext, path?: string): PendingChangesResult[];

declare function rank(ctx: GitContext, path: string): number;

declare function rollback(ctx: GitContext, path: string, ref: string): RollbackResult;

declare function seal(
	ctx: GitContext,
	db?: GrimoireDb,
	paths?: string[],
	message?: string,
): SealResult;

declare function tier(rank: number): Tier;

declare function tierInfo(rank: number): TierInfo;

export type {
	GitContext,
	HistoryEntry,
	PendingChange,
	PendingChangesResult,
	RollbackResult,
	SealResult,
	Tier,
	TierInfo,
};
export {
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
};
