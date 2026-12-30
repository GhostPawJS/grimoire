import { existsSync, mkdirSync, realpathSync, statSync } from 'node:fs';
import { dirname } from 'node:path';
import { pathToFileURL } from 'node:url';
import type { GrimoireDb } from '../database.ts';
import { initGrimoireTables } from '../init_grimoire_tables.ts';
import { CliUsageError } from '../surfaces/cli_args.ts';
import { withTransaction } from '../with_transaction.ts';
import { configureGrimoireDb } from './configure_grimoire_db.ts';

export const grimoireSchemaChange = new WeakMap<GrimoireDb, readonly [number, number]>();

export async function openGrimoireDb(path: string, readOnly = false): Promise<GrimoireDb> {
	const original = process.emitWarning;
	process.emitWarning = ((warning, ...args: unknown[]) => {
		const type =
			typeof args[0] === 'string'
				? args[0]
				: typeof args[0] === 'object' && args[0] !== null && 'type' in args[0]
					? args[0].type
					: warning instanceof Error
						? warning.name
						: undefined;
		const message = warning instanceof Error ? warning.message : warning;
		if (type === 'ExperimentalWarning' && message.startsWith('SQLite is an experimental feature'))
			return;
		Reflect.apply(original, process, [warning, ...args]);
	}) as typeof process.emitWarning;
	let sqlite: typeof import('node:sqlite');
	try {
		sqlite = process.getBuiltinModule('node:sqlite') as typeof sqlite;
	} finally {
		process.emitWarning = original;
	}
	if (path !== ':memory:') {
		if (readOnly) {
			if (!existsSync(path))
				throw Object.assign(
					new Error(`Database not found: ${path} (it is created by the first write)`),
					{ exitCode: 3 },
				);
			return snapshot(sqlite, realpathSync(path));
		}
		const directory = dirname(path);
		try {
			mkdirSync(directory, { recursive: true });
		} catch (error) {
			const code = (error as NodeJS.ErrnoException).code ?? 'UNKNOWN';
			const reason = ['ENOTDIR', 'EEXIST'].includes(code)
				? 'a path component is not a directory'
				: ['EACCES', 'EPERM'].includes(code)
					? 'permission denied'
					: code === 'EROFS'
						? 'read-only file system'
						: code;
			throw new CliUsageError(`Cannot create database directory ${directory}: ${reason}`);
		}
	}
	const db = new sqlite.DatabaseSync(path) as unknown as GrimoireDb;
	try {
		if (readOnly) {
			db.exec('PRAGMA query_only=ON');
			return db;
		}
		configureGrimoireDb(db, path !== ':memory:');
		const version = () => Number(db.prepare('PRAGMA schema_version').get()?.schema_version);
		const [before, after] = withTransaction(db, () => {
			const before = version();
			initGrimoireTables(db);
			return [before, version()] as const;
		});
		grimoireSchemaChange.set(db, [before, after]);
		return db;
	} catch (error) {
		db.close();
		throw error;
	}
}

// An immutable source avoids SQLite creating WAL sidecars. It ignores journals,
// so use SQLite's normal read locks for a live WAL and verify immutable copies.
async function snapshot(sqlite: typeof import('node:sqlite'), path: string) {
	const wal = `${path}-wal`;
	const journaled = () => existsSync(wal) || existsSync(`${path}-journal`);
	const stamp = () => {
		const { dev, ino, ctimeNs } = statSync(path, { bigint: true });
		return [dev, ino, ctimeNs].join();
	};
	const before = stamp();
	const live = journaled();
	if (existsSync(wal) && !existsSync(`${path}-shm`))
		throw Object.assign(
			new Error('Database WAL index is unavailable; open for writing to recover it.'),
			{ exitCode: 1 },
		);
	const source = new sqlite.DatabaseSync(live ? path : `${pathToFileURL(path).href}?immutable=1`, {
		readOnly: true,
	});
	try {
		const uri = `file:${crypto.randomUUID()}?mode=memory&cache=shared`;
		const db = new sqlite.DatabaseSync(uri);
		try {
			await sqlite.backup(source, uri);
			if (!live && (before !== stamp() || journaled()))
				throw new Error('Database changed during snapshot; retry the read.');
			db.exec('PRAGMA query_only=ON');
			return db as unknown as GrimoireDb;
		} catch (error) {
			db.close();
			throw error;
		}
	} finally {
		source.close();
	}
}
