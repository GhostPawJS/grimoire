/** @ghostpaw/grimoire: procedural knowledge in files, with Git history and SQLite state. */
import type { GrimoireDb } from './database.ts';

/** The thresholds that apply unless a caller names others. */
declare const DEFAULTS: {
	readonly defaultChapter: 'general';
	readonly noteCap: 50;
	readonly noteExpiryDays: 90;
	readonly staleDays: 90;
	readonly dormantDays: 60;
	readonly oversizeLines: 500;
	readonly resonanceHalfLife: 30;
	readonly routingThreshold: 0.3;
	readonly clusteringThreshold: 0.4;
};

/** Prepares a spell root with its Git history, and the tables if a database is given. */
declare function init(root: string, db?: GrimoireDb, options?: { gitDir?: string }): void;

/** Creates whatever tables are missing. */
declare function initGrimoireTables(db: GrimoireDb): void;

declare function resolveNow(now?: number): number;

/** Runs a function in a transaction; nested calls use savepoints. */
declare function withTransaction<T>(db: GrimoireDb, fn: () => T): T;

export * as catalogue from './catalogue.ts';
export type { GrimoireDb, GrimoireRunResult, GrimoireStatement } from './database.ts';
export { DEFAULTS, init, initGrimoireTables, resolveNow, withTransaction };
export * as drafts from './drafts.ts';
export * from './errors.ts';
export * as events from './events.ts';
export * as git from './git.ts';
export * as health from './health.ts';
export * as indexing from './indexing.ts';
export * as network from './network.ts';
export * as notes from './notes.ts';
export * as provenance from './provenance.ts';
export * as read from './read.ts';
export * as registry from './registry.ts';
export * as scouting from './scouting.ts';
export type * from './skills.ts';
export * as skills from './skills.ts';
export type * from './soul.ts';
export * as soul from './soul.ts';
export * as spec from './spec.ts';
export * as spells from './spells.ts';
export * as tools from './tools.ts';
export * as validation from './validation.ts';
export * as write from './write.ts';
