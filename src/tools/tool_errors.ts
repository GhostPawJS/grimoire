import { isGrimoireError } from '../errors.ts';
import { errorMessage } from '../lib/error_message.ts';
import { reviewViewNext, searchNext } from './tool_next.ts';
import type {
	ToolEntityRef,
	ToolErrorCode,
	ToolErrorKind,
	ToolFailure,
	ToolNextStepHint,
} from './tool_types.ts';
import { toolFailure } from './tool_types.ts';

interface TranslateToolErrorOptions {
	entities?: ToolEntityRef[];
	next?: ToolNextStepHint[];
	summary?: string;
}

export function translateToolError(
	error: unknown,
	options: TranslateToolErrorOptions = {},
): ToolFailure {
	if (isGrimoireError(error)) {
		const { code, message } = error;
		const fail = (
			kind: ToolErrorKind,
			key: ToolErrorCode,
			recovery = 'Resolve the reported state or repository configuration and retry.',
			next?: ToolNextStepHint[],
		) =>
			toolFailure(kind, key, options.summary ?? message, message, {
				entities: options.entities,
				next: options.next ?? next,
				recovery,
			});
		switch (code) {
			case 'GRIMOIRE_NOT_FOUND':
				return fail(
					'domain',
					'not_found',
					message.startsWith('Rollback failed')
						? 'For rollback, use inspect <path> to find an existing history hash.'
						: 'Search by name to locate the spell.',
					[
						searchNext('', 'Search for the spell by name to find the correct path.'),
						reviewViewNext('chapters', 'Browse chapters to find the spell.'),
					],
				);
			case 'GRIMOIRE_CONFLICT':
				return fail(
					'domain',
					'conflict',
					message.includes('force: true')
						? 'Inspect the existing spell before replacing it.'
						: 'Choose another target or pass force: true to replace it.',
				);
			case 'GRIMOIRE_VALIDATION':
				return fail('protocol', 'validation_failed', 'Fix the invalid input fields and retry.');
			case 'GRIMOIRE_STATE':
				return fail('domain', 'invalid_state');
			default:
				return fail('system', 'system_error');
		}
	}
	const message = errorMessage(error);
	return toolFailure(
		'system',
		'system_error',
		options.summary ?? 'An unexpected error occurred.',
		message,
		{
			recovery:
				'Check filesystem permissions, Git configuration, and network availability when scouting; retry after resolving the reported error.',
		},
	);
}

export function withToolHandling<TArgs extends unknown[], TResult>(
	fn: (...args: TArgs) => TResult,
	options: TranslateToolErrorOptions = {},
): (...args: TArgs) => TResult | ToolFailure {
	return (...args: TArgs) => {
		try {
			return fn(...args);
		} catch (error) {
			return translateToolError(error, options) as TResult | ToolFailure;
		}
	};
}
