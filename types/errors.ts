/** Everything a caller may want to tell apart about a failure. */
type GrimoireErrorCode =
	| 'GRIMOIRE_CONFLICT'
	| 'GRIMOIRE_NOT_FOUND'
	| 'GRIMOIRE_VALIDATION'
	| 'GRIMOIRE_STATE'
	| 'GRIMOIRE_INVARIANT';
declare class GrimoireError extends Error {
	readonly name: string;
	readonly code: GrimoireErrorCode;
	constructor(code: GrimoireErrorCode, message: string);
}
declare class GrimoireNotFoundError extends GrimoireError {
	readonly name = 'GrimoireNotFoundError';
	constructor(message: string);
}
declare class GrimoireValidationError extends GrimoireError {
	readonly name = 'GrimoireValidationError';
	constructor(message: string);
}
declare class GrimoireStateError extends GrimoireError {
	readonly name = 'GrimoireStateError';
	constructor(message: string);
}
declare class GrimoireInvariantError extends GrimoireError {
	readonly name = 'GrimoireInvariantError';
	constructor(message: string);
}
declare function isGrimoireError(value: unknown): value is GrimoireError;
declare class GrimoireConflictError extends GrimoireError {
	readonly name = 'GrimoireConflictError';
	constructor(path: string);
}
export type { GrimoireErrorCode };
export {
	GrimoireConflictError,
	GrimoireError,
	GrimoireInvariantError,
	GrimoireNotFoundError,
	GrimoireStateError,
	GrimoireValidationError,
	isGrimoireError,
};
