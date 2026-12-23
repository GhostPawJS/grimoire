import assert from 'node:assert/strict';
import { test } from 'node:test';
import { grimoireTools } from '../support/api.ts';
import { listMcpTools } from '../support/core.ts';

test('annotations identify network access and destructive tool variants', async () => {
	const listed = await listMcpTools();
	assert.equal(listed.length, grimoireTools.length);
	for (const { name, annotations } of listed) {
		const tool = grimoireTools.find((candidate) => candidate.name === name);
		assert.equal(annotations.readOnlyHint, tool?.sideEffects === 'none');
		assert.equal(annotations.openWorldHint, name === 'scout_skills');
		assert.equal(
			annotations.destructiveHint,
			['inscribe_spell', 'manage_spell', 'manage_draft', 'run_catalogue'].includes(name),
		);
	}
});
