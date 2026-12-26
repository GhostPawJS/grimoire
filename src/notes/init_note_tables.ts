import { accessSync, constants, existsSync } from 'node:fs';
import type { GrimoireDb } from '../database.ts';

function canWrite(path: string): boolean {
	try {
		accessSync(path, constants.W_OK);
		return true;
	} catch {
		return false;
	}
}

export function initNoteTables(db: GrimoireDb): void {
	if (db.prepare('PRAGMA query_only').get()?.query_only === 1) return;
	// SQLite lists the main database first (sequence 0).
	const file = db.prepare('PRAGMA database_list').get<{ file: string }>()?.file;
	if (file && !canWrite(file)) return;

	// SQLite can open a writable file read-only without setting query_only.
	// An unwritable WAL or shared memory file is a migration failure.
	function write(sql: string): boolean {
		try {
			db.exec(sql);
			return true;
		} catch (error) {
			if (
				!file ||
				!/readonly/i.test(String(error)) ||
				['-wal', '-shm'].some((s) => existsSync(file + s) && !canWrite(file + s))
			)
				throw error;
			return false;
		}
	}

	const exists = db.prepare('SELECT 1 FROM sqlite_master WHERE name = ?');
	const createTable = `
		CREATE TABLE IF NOT EXISTS spell_notes (
			id            INTEGER PRIMARY KEY,
			source        TEXT    NOT NULL,
			source_id     TEXT,
			content       TEXT    NOT NULL,
			domain        TEXT,
			status        TEXT    NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','distilled','expired')),
			distilled_by  TEXT,
			created_at    INTEGER NOT NULL,
			reason        TEXT
		)
	`;
	const createIndex = `
		CREATE INDEX IF NOT EXISTS idx_notes_status ON spell_notes(status, domain)
	`;
	if (!exists.get('spell_notes') && !write(createTable)) return;
	if (!exists.get('idx_notes_status') && !write(createIndex)) return;
	if (
		!db
			.prepare('PRAGMA table_info(spell_notes)')
			.all()
			.some((column) => column.name === 'reason')
	)
		write('ALTER TABLE spell_notes ADD COLUMN reason TEXT');
}
