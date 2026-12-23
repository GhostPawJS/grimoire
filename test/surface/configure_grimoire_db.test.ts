import assert from 'node:assert/strict';
import { test } from 'node:test';
import { openGrimoireDb, runPatiently } from '../support/core.ts';

test('WAL setup asks again while another process holds the lock and restores the timeout', () => {
	const calls: string[] = [];
	let left = 2;
	runPatiently((sql) => {
		calls.push(sql);
		if (sql.includes('journal_mode') && left-- > 0)
			throw Object.assign(new Error('database is locked'), {
				code: 'ERR_SQLITE_ERROR',
				errcode: 5,
			});
	}, 'PRAGMA journal_mode=WAL');
	assert.match(calls[0] ?? '', /^PRAGMA busy_timeout=/);
	assert.equal(calls.filter((sql) => sql === 'PRAGMA journal_mode=WAL').length, 3);
	assert.equal(calls.at(-1), 'PRAGMA busy_timeout=5000');
	assert.throws(
		() =>
			runPatiently((sql) => {
				if (sql.includes('journal_mode')) throw new Error('disk error');
			}, 'PRAGMA journal_mode=WAL'),
		/disk error/,
	);
});

test('a database in memory gets the timeout and no write-ahead log', async () => {
	const db = await openGrimoireDb(':memory:');
	try {
		assert.equal(db.prepare('PRAGMA busy_timeout').get<{ timeout: number }>()?.timeout, 5000);
		assert.equal(
			db.prepare('PRAGMA journal_mode').get<{ journal_mode: string }>()?.journal_mode,
			'memory',
		);
	} finally {
		db.close();
	}
});
