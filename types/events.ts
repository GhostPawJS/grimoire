/** The `events` namespace: what happened to spells. */
import type { GrimoireDb } from './database.ts';

type SpellEventType =
	| 'read'
	| 'seal'
	| 'inscribe'
	| 'shelve'
	| 'unshelve'
	| 'move'
	| 'hone'
	| 'adopt';

type SpellEventRow = {
	id: number;
	spell: string;
	event: string;
	context_id: string | null;
	ts: number;
};

interface SpellEvent {
	id: number;
	spell: string;
	event: SpellEventType;
	contextId: string | null;
	ts: number;
}

interface LogEventInput {
	spell: string;
	event: SpellEventType;
	contextId?: string | number;
	now?: number;
}

type ResonanceColor = 'grey' | 'green' | 'yellow' | 'orange';

type ResonanceResult = {
	color: ResonanceColor;
	weightedReads: number;
	readCount: number;
	lastSealTs: number | null;
};

type ResonanceOptions = {
	resonanceHalfLife?: number;
	now?: number;
};

declare function allResonance(
	db: GrimoireDb,
	options?: ResonanceOptions,
): Record<string, ResonanceResult>;

declare function eventsSince(db: GrimoireDb, since: number): SpellEvent[];

declare function initEventTables(db: GrimoireDb): void;

declare function logEvent(
	db: GrimoireDb,
	input: LogEventInput,
): {
	id: number;
};

declare function mapEventRow(row: SpellEventRow): SpellEvent;

declare function resonance(
	db: GrimoireDb,
	path: string,
	options?: ResonanceOptions,
): ResonanceResult;

export type {
	LogEventInput,
	ResonanceColor,
	ResonanceOptions,
	ResonanceResult,
	SpellEvent,
	SpellEventRow,
	SpellEventType,
};
export { allResonance, eventsSince, initEventTables, logEvent, mapEventRow, resonance };
