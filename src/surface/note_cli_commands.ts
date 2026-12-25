import { GrimoireNotFoundError } from '../errors.ts';
import { distill } from '../notes/distill.ts';
import { expireNote } from '../notes/expire_note.ts';
import { assertNotePath, routeNote } from '../notes/route_note.ts';
import type { SurfaceTool } from '../surfaces/surface_types.ts';
import { translateToolError } from '../tools/tool_errors.ts';
import type { GrimoireToolContext } from '../tools/tool_metadata.ts';
import { toolFailure, toolSuccess } from '../tools/tool_types.ts';

const path = { type: 'string', description: '<chapter>/<spell>' };
const reason = { type: 'string', description: 'Reason for closing the note.' };

function noteCommand(
	verb: 'route' | 'distill' | 'expire',
	description: string,
): SurfaceTool<GrimoireToolContext> {
	return {
		name: `${verb}_note`,
		description,
		cli: { noun: 'note', verb, positionals: ['id'] },
		inputSchema: {
			type: 'object',
			properties: {
				id: { type: 'integer', description: 'Pending note ID' },
				...(verb === 'route' ? { domain: path } : { reason }),
				...(verb === 'distill' ? { spell: path } : {}),
			},
			required: verb === 'distill' ? ['id'] : ['id', verb === 'route' ? 'domain' : 'reason'],
		},
		handler({ db }, input) {
			if (!db) throw new Error('Database is not available.');
			const { id, domain, spell, reason } = input as {
				id: number;
				domain: string;
				spell?: string;
				reason: string;
			};
			try {
				if (verb === 'route') routeNote(db, id, domain);
				else if (verb === 'expire') expireNote(db, id, reason);
				else {
					if (spell !== undefined) assertNotePath(spell);
					distill(db, id, spell, reason);
				}
				return toolSuccess(`Note ${id} ${verb === 'distill' ? 'distilled' : `${verb}d`}.`, {
					noteId: id,
				});
			} catch (error) {
				if (error instanceof GrimoireNotFoundError)
					return toolFailure('domain', 'not_found', error.message, error.message);
				return translateToolError(error);
			}
		},
	};
}

export const noteCliCommands = [
	noteCommand('route', 'Assign a pending note to a spell.'),
	noteCommand('distill', 'Distill a pending note with --reason, --spell or both.'),
	noteCommand('expire', 'Expire a pending note with a reason.'),
];
