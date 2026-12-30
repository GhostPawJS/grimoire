import { accessSync, constants, existsSync, realpathSync, statSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import type { GrimoireDb } from '../database.ts';
import { init } from '../init.ts';
import { resolveGitDir } from '../lib/exec_git.ts';
import { openGrimoireDb } from './open_grimoire_db.ts';
import { resolveGrimoireDbPath } from './resolve_grimoire_db_path.ts';
import { resolveGrimoireRoot } from './resolve_grimoire_root.ts';
export async function openGrimoireContext(
	options: {
		db?: GrimoireDb;
		dbPath?: string;
		root?: string;
		gitDir?: string;
		readOnly?: boolean;
	} = {},
) {
	const db =
		options.db ??
		(await openGrimoireDb(
			resolveGrimoireDbPath(options.dbPath === undefined ? {} : { flag: options.dbPath }),
			options.readOnly,
		));
	const root = resolveGrimoireRoot(options);
	try {
		const configuredGitDir = options.gitDir ?? (process.env.GHOSTPAW_GRIMOIRE_GIT_DIR || undefined);
		const gitDir = options.readOnly
			? resolve(configuredGitDir ?? resolve(root, '.grimoire-git'))
			: resolveGitDir(root, configuredGitDir);
		if (!options.readOnly) init(root, db, { gitDir });
		return { root, db, gitDir, gitDirExplicit: configuredGitDir !== undefined };
	} catch (error) {
		if (!options.db) db.close();
		throw error;
	}
}

// Check before opening SQLite, which can create WAL sidecars even on a failed write.
function writable(path: string) {
	try {
		accessSync(path, constants.W_OK);
		// Respect chmod even when running with elevated privileges.
		return (statSync(path).mode & 0o222) !== 0;
	} catch (error) {
		if (['EACCES', 'EPERM', 'EROFS'].includes((error as NodeJS.ErrnoException).code ?? ''))
			return false;
		throw error;
	}
}

export async function openInspectContext(
	options: NonNullable<Parameters<typeof openGrimoireContext>[0]>,
) {
	const path = options.dbPath ?? resolveGrimoireDbPath();
	if (options.db || path === ':memory:' || !existsSync(path)) return openGrimoireContext(options);
	const file = realpathSync(path);
	if (writable(file) && writable(dirname(file))) {
		try {
			return await openGrimoireContext(options);
		} catch (error) {
			// SQLite can report SQLITE_READONLY (including extended codes) after the access check.
			const { errcode } = error as { errcode?: number };
			if (errcode === undefined || (errcode & 255) !== 8) throw error;
		}
	}
	return openGrimoireContext({ ...options, readOnly: true });
}
