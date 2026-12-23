import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { grimoireSkills, grimoireTools } from '../support/api.ts';
import { runOn } from '../support/cli.ts';
import {
	cheatCommands,
	listMcpTools,
	renderGrimoireSkillCommand,
	renderSkillMarkdown,
	toolExample,
	validateInput,
	validateToolInput,
} from '../support/core.ts';

test('skill has exactly one valid example per tool and a binary-first opening', async () => {
	const rendered = renderSkillMarkdown();
	const opening = rendered.split('## Without the binary')[0] ?? '';
	assert.doesNotMatch(opening, /npx|Node\.js 24/);
	for (const tool of await listMcpTools()) {
		const start = `Example: \`ghostpaw-grimoire call ${tool.name} `;
		const examples = rendered.split('\n').filter((line) => line.startsWith(start));
		assert.equal(examples.length, 1, tool.name);
		const example = toolExample(tool.name);
		assert.ok(examples[0]?.includes(JSON.stringify(example)), tool.name);
		assert.deepEqual(validateInput(tool.inputSchema, example), [], tool.name);
		const original = grimoireTools.find((candidate) => candidate.name === tool.name);
		assert.ok(original);
		assert.equal(validateToolInput(original.inputSchema, example), undefined, tool.name);
	}
});

test('skill command returns generated guides byte for byte and gives usage or typo recovery', () => {
	assert.equal(
		renderGrimoireSkillCommand([]),
		readFileSync(new URL('../../skills/grimoire/SKILL.md', import.meta.url), 'utf8'),
	);
	for (const workflow of grimoireSkills) {
		assert.equal(
			renderGrimoireSkillCommand([workflow.name]),
			readFileSync(
				new URL(`../../skills/grimoire/references/${workflow.name}.md`, import.meta.url),
				'utf8',
			),
		);
		assert.ok(
			renderGrimoireSkillCommand(['--list']).includes(`${workflow.name}  ${workflow.description}`),
		);
	}
	assert.match(renderGrimoireSkillCommand(['--help']), /Usage: ghostpaw-grimoire skill/);
	assert.throws(
		() => renderGrimoireSkillCommand(['search-and-retreve-spells']),
		/did you mean search-and-retrieve-spells.*skill --list/,
	);
});

test('every cheat-sheet command parses through the real CLI without usage errors', async () => {
	const dir = mkdtempSync(join(tmpdir(), 'grimoire-cheat-'));
	const content = '---\nname: verify-release\ndescription: Verify release\n---\nBody\n';
	writeFileSync(join(dir, 'SKILL.md'), content);
	try {
		const commands = cheatCommands();
		assert.ok(commands.length > 20);
		const parsed = new Set<string>();
		for (const command of commands) {
			const args = command.map((arg) =>
				arg === '@SKILL.md' || arg === '@-' ? `@${join(dir, 'SKILL.md')}` : arg,
			);
			const result = await runOn({ root: join(dir, 'root') }, [...args, '--json'], {
				cwd: dir,
				input: JSON.stringify({ content }),
			});
			const what = `${args.join(' ')}: ${result.out}${result.err}`;
			assert.doesNotMatch(result.err, /Unknown|Missing|See ghostpaw-grimoire/, what);
			assert.notEqual(result.code, 70, what);
			if (!['skill', 'tools', 'describe'].includes(command[0] ?? '')) {
				// The command got as far as the tool, which may miss the spells of the examples.
				const answer = JSON.parse(result.out);
				assert.notEqual(answer.error?.code, 'usage_error', what);
				assert.notEqual(answer.error?.code, 'invalid_input', what);
			}
			parsed.add(command[0] ?? '');
		}
		assert.ok(
			['search', 'review', 'inspect', 'spell', 'note', 'draft', 'scout'].every((noun) =>
				parsed.has(noun),
			),
		);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
