import assert from 'node:assert/strict';
import { test } from 'node:test';
import { grimoireSkills, grimoireTools } from '../support/api.ts';
import { renderSkillMarkdown } from '../support/core.ts';

const markdown = renderSkillMarkdown();

test('skill output has deterministic frontmatter, CLI, MCP and references', () => {
	assert.equal(markdown, renderSkillMarkdown());
	assert.ok(markdown.startsWith('---\nname: grimoire\ndescription: '));
	for (const expected of [
		'MCP:',
		'ghostpaw-grimoire call <tool>',
		'Read-only.',
		'| view | string | yes | ',
		...grimoireSkills.map(
			(guide) => `ghostpaw-grimoire skill ${guide.name}\`: ${guide.description}`,
		),
		'- Search before writing. Preserve provenance. Seal changes after review.',
	])
		assert.ok(markdown.includes(expected), expected);
});

test('skill metadata satisfies the Agent Skills limits', () => {
	const field = (name: string) => new RegExp(`^${name}: (.*)$`, 'm').exec(markdown)?.[1] ?? '';
	const name = field('name');
	assert.match(name, /^[a-z0-9]+(-[a-z0-9]+)*$/);
	assert.ok(name.length <= 64);
	const description: string = JSON.parse(field('description'));
	assert.ok(description.length > 0 && description.length <= 1024);
	assert.match(description, /Use when/);
});

test('workflow commands do not point at reference files', () => {
	assert.ok(!markdown.includes('references/search') && !markdown.includes('.md)'));
});

test('tool parameter tables name array element types and document every parameter', () => {
	assert.match(markdown, /\| noteIds \| array of integer \| no \|/);
	for (const tool of grimoireTools) {
		const section = markdown.split(`\n## ${tool.name}\n`)[1]?.split('\n## ')[0] ?? '';
		for (const parameter of Object.keys(tool.inputSchema.properties ?? {}))
			assert.ok(section.includes(`| ${parameter} | `), `${tool.name}.${parameter}`);
	}
});
