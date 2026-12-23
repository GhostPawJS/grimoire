import assert from 'node:assert/strict';
import { existsSync, mkdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { createGrimoireMcpServer } from '@ghostpaw/grimoire/mcp';
import {
	decomposeOversizedSpellsSkill,
	grimoireTools,
	honeSpellTool,
	inscribe,
	inscribeSpellTool,
	manageSpellTool,
	updateSpellTool,
} from '../support/api.ts';
import { noTerminal, on, runInTerminal, runOn } from '../support/cli.ts';
import { execGit, listMcpTools, openGrimoireDb } from '../support/core.ts';
import { createTestGitRoot } from '../support/test-git.ts';
import { createTestRoot } from '../support/test-root.ts';

const content =
	'---\nname: sample\ndescription: A sample procedure\n---\n\n# Sample\n\nFollow this rule.\n';

test('compression and re-measurement precede splitting', () => {
	const text = decomposeOversizedSpellsSkill.content;
	assert.ok(text.indexOf('better abstraction') < text.indexOf('last resort, split'));
	assert.ok(text.indexOf('re-measure') < text.indexOf('last resort, split'));
	assert.match(text, /merge duplicated cases/);
});

test('MCP payload stays below seventy percent without changing schema structure', async () => {
	const unopened = join(tmpdir(), `grimoire-listing-${process.pid}`, 'state.db');
	const server = createGrimoireMcpServer({ dbPath: unopened });
	const response = await server.handleLine(
		JSON.stringify({
			jsonrpc: '2.0',
			id: 1,
			method: 'tools/list',
			params: {
				_meta: {
					'io.modelcontextprotocol/protocolVersion': '2026-07-28',
					'io.modelcontextprotocol/clientCapabilities': {},
				},
			},
		}),
	);
	assert.equal(existsSync(unopened), false, 'listing must not open state');
	const payload = JSON.parse(response as string).result.tools;
	assert.equal(payload.length, 11);
	assert.ok(Buffer.byteLength(JSON.stringify(payload)) <= 10714 * 0.7);
	const withoutText = (value: unknown): unknown => {
		if (Array.isArray(value)) return value.map(withoutText);
		if (value && typeof value === 'object')
			return Object.fromEntries(
				Object.entries(value)
					.filter(([key]) => key !== 'description')
					.map(([key, child]) => [key, withoutText(child)]),
			);
		return value;
	};
	for (const tool of await listMcpTools()) {
		assert.deepEqual(
			withoutText(tool.inputSchema),
			withoutText(grimoireTools.find((original) => original.name === tool.name)?.inputSchema),
		);
	}
});

test('database directory creation and bad parent CLI error', async () => {
	const { root, cleanup } = createTestRoot();
	try {
		const path = join(root, 'missing', 'nested', 'state.db');
		const db = await openGrimoireDb(path);
		db.close();
		assert.ok(existsSync(path));
		const file = join(root, 'file');
		writeFileSync(file, 'occupied');
		const directory = join(file, 'nested');
		const message = `Cannot create database directory ${directory}: a path component is not a directory`;
		await assert.rejects(openGrimoireDb(join(directory, 'state.db')), { message });
		const { code, out, err } = await runOn({ root, db: join(directory, 'state.db') }, [
			'review',
			'chapters',
		]);
		assert.equal(code, 2);
		assert.ok((out + err).includes(message));
	} finally {
		cleanup();
	}
});

test('force re-inscription advances rank only for changed content and hone identifies its seal', async () => {
	const { root, gitDir, cleanup } = createTestGitRoot();
	const ctx = { root, gitDir };
	try {
		const created = await inscribeSpellTool.handler(ctx, { name: 'sample', content });
		assert.ok(created.ok && created.data.commitHash);
		const first = inscribe(root, undefined, { name: 'sample', content, gitDir, force: true });
		assert.equal(first.spell.rank, 1);
		assert.throws(
			() => inscribe(root, undefined, { name: 'sample', content, gitDir }),
			/Spell already exists: general\/sample.*--force/,
		);
		assert.equal(
			inscribe(root, undefined, { name: 'sample', content, gitDir, force: true }).spell.rank,
			1,
		);
		assert.equal(
			inscribe(root, undefined, {
				name: 'sample',
				content: `${content}\nMore detail.\n`,
				gitDir,
				force: true,
			}).spell.rank,
			2,
		);
		const initialHash = await honeSpellTool.handler(ctx, { paths: ['general/sample'] });
		assert.ok(initialHash.ok && initialHash.data.commitHash);
		const honed = await honeSpellTool.handler(ctx, { paths: ['general/sample'] });
		assert.equal(honed.outcome, 'no_op');
		assert.match(honed.summary, /^already sealed by inscribe [a-f0-9]{8}$/);
		const update = await updateSpellTool.handler(ctx, {
			path: 'general/sample',
			content: `${content}\nChanged again.\n`,
		});
		assert.ok(update.ok && 'rollbackHash' in update.data);
		const seal = await honeSpellTool.handler(ctx, { paths: ['general/sample'] });
		assert.ok(seal.ok && seal.data.commitHash);
		const unchanged = await honeSpellTool.handler(ctx, { paths: ['general/sample'] });
		assert.match(unchanged.summary, /^already sealed by hone [a-f0-9]{8}$/);
		const moved = await manageSpellTool.handler(ctx, {
			action: 'move',
			path: 'general/sample',
			target: 'general/renamed',
		});
		assert.ok(moved.ok && moved.data.commitHash);
		const restored = await manageSpellTool.handler(ctx, {
			action: 'rollback',
			path: 'general/renamed',
			ref: initialHash.ok ? initialHash.data.commitHash : '',
		});
		assert.ok(restored.ok && restored.data.commitHash);
		const repaired = await manageSpellTool.handler(ctx, { action: 'repair_all' });
		assert.ok(repaired.ok && (repaired.data.commitHash || repaired.data.rollbackHash));
		for (const action of ['shelve', 'unshelve', 'repair', 'delete'] as const) {
			const result = await manageSpellTool.handler(ctx, { action, path: 'general/renamed' });
			assert.ok(result.ok && (result.data.commitHash || result.data.rollbackHash), action);
		}
	} finally {
		cleanup();
	}
});

test('inscribe refuses occupied files and force replaces them', async () => {
	const { root, cleanup } = createTestRoot();
	try {
		const name = 'general';
		const chapter = join(root, name);
		mkdirSync(chapter);
		writeFileSync(join(chapter, 'sample'), 'occupied');
		const result = await inscribeSpellTool.handler(
			{ root },
			{ name: 'sample', chapter: name, content },
		);
		assert.equal(result.ok, false);
		assert.equal(result.outcome, 'error');
		assert.match(result.summary, /--force/);
		assert.ok(
			(
				await inscribeSpellTool.handler(
					{ root },
					{ name: 'sample', chapter: name, content, force: true },
				)
			).ok,
		);
		writeFileSync(join(chapter, 'occupied'), 'another file');
		const refused = await manageSpellTool.handler(
			{ root },
			{ action: 'move', path: 'general/sample', target: 'general/occupied' },
		);
		assert.equal(refused.outcome, 'error');
		assert.match(refused.summary, /Spell already exists: general\/occupied.*--force/);
		assert.ok(
			(
				await manageSpellTool.handler(
					{ root },
					{ action: 'move', path: 'general/sample', target: 'general/occupied', force: true },
				)
			).ok,
		);
	} finally {
		cleanup();
	}
});

test(
	'terminal writes end with the short commit or rollback hash',
	{ skip: noTerminal },
	async () => {
		const { root, gitDir, cleanup } = createTestGitRoot();
		try {
			const state = { root, gitDir };
			const edited = join(root, 'edited.md');
			writeFileSync(edited, `${content}\nMore detail.\n`);
			inscribe(root, undefined, { name: 'sample', content, gitDir });
			const head = () => execGit(state, ['rev-parse', '--short=8', 'HEAD']);
			const first = head();
			const run = (args: string[]) => runInTerminal([...on(state, args), '--quiet']);
			const updated = await run(['spell', 'update', 'general/sample', '--content', `@${edited}`]);
			assert.match(updated, new RegExp(`^.+\nrollback ${first}\n$`));
			const honed = await run(['spell', 'hone', 'general/sample']);
			assert.notEqual(head(), first);
			assert.match(honed, new RegExp(`^.+\ncommit ${head()}\n$`));
			assert.equal(
				await run(['spell', 'hone', 'general/sample']),
				`already sealed by hone ${head()}\nrollback ${head()}\n`,
			);
		} finally {
			cleanup();
		}
	},
);
