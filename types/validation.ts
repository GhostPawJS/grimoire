/** The `validation` namespace: what is wrong or missing in a spell. */
import type { Tier } from './git.ts';

type ValidationSeverity = 'error' | 'warning';

type ValidationIssue = {
	severity: ValidationSeverity;
	code: string;
	message: string;
};

type SpellValidationResult = {
	path: string;
	valid: boolean;
	issues: ValidationIssue[];
};

declare function checkTierRequirements(body: string, t: Tier): ValidationIssue[];

declare function validate(
	root: string,
	path: string,
	options?: {
		strict?: boolean;
	},
): SpellValidationResult;

declare function validateAll(
	root: string,
	options?: {
		strict?: boolean;
	},
): SpellValidationResult[];

export type { SpellValidationResult, ValidationIssue, ValidationSeverity };
export { checkTierRequirements, validate, validateAll };
