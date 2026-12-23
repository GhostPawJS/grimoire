import { type GrimoireDb, initGrimoireTables } from './api.ts';
import { openTestDatabase } from './open-test-database.ts';

export function createTestDb(): GrimoireDb {
	const db = openTestDatabase();
	initGrimoireTables(db);
	return db;
}
