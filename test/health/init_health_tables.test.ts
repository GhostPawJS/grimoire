import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { initHealthTables } from '../support/api.ts';
import { openTestDatabase } from '../support/open-test-database.ts';

describe('initHealthTables', () => {
	it('creates the grimoire_health table', () => {
		const db = openTestDatabase();
		initHealthTables(db);

		const tables = db
			.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'grimoire_health'")
			.all<{ name: string }>();
		assert.equal(tables.length, 1);

		db.close();
	});

	it('is idempotent', () => {
		const db = openTestDatabase();
		initHealthTables(db);
		initHealthTables(db);

		const tables = db
			.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'grimoire_health'")
			.all<{ name: string }>();
		assert.equal(tables.length, 1);

		db.close();
	});
});
