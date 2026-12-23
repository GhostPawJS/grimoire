import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { tools } from '@ghostpaw/grimoire';
import { toolMapping } from '../support/api.ts';

const names = Object.fromEntries(
	Object.entries(tools).filter(([name]) => name.endsWith('ToolName')),
) as Record<string, string>;

describe('toolMapping', () => {
	const validToolNames: Set<string> = new Set([...Object.values(names), 'update_spell']);

	it('contains entries for all tool names', () => {
		const mapped = new Set(toolMapping.map((e) => e.tool));
		for (const name of validToolNames) {
			assert.ok(mapped.has(name), `Missing mapping for tool "${name}".`);
		}
	});

	it('references only valid tool names', () => {
		for (const entry of toolMapping) {
			assert.ok(
				validToolNames.has(entry.tool),
				`Invalid tool name "${entry.tool}" in mapping for API "${entry.api}".`,
			);
		}
	});

	it('has unique API names', () => {
		const apis = toolMapping.map((e) => e.api);
		const unique = new Set(apis);
		assert.equal(apis.length, unique.size, 'Duplicate API entries in mapping.');
	});

	it('has at least 60 entries', () => {
		assert.ok(toolMapping.length >= 60, `Expected >= 60 entries, got ${toolMapping.length}.`);
	});
});
