// Everything a grimoire keeps: spell files, Git history and database rows.
import { spawnSync } from 'node:child_process';
import { existsSync, lstatSync, readdirSync, readFileSync, readlinkSync } from 'node:fs';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';

export function files(root) {
	const found = [];
	const visit = (path) => {
		const names = readdirSync(join(root, path), { encoding: 'buffer' }).sort(Buffer.compare);
		for (const bytes of names) {
			const name = join(path, bytes.toString());
			if (name === '.grimoire-git') continue;
			const info = lstatSync(join(root, name));
			if (info.isDirectory()) {
				found.push(`${name}/`);
				visit(name);
			} else if (info.isSymbolicLink()) found.push(`${name} -> ${readlinkSync(join(root, name))}`);
			else
				found.push(
					`${name} ${(info.mode & 0o777).toString(8)} ${JSON.stringify(readFileSync(join(root, name), 'latin1'))}`,
				);
		}
	};
	if (existsSync(root)) visit('');
	return found;
}

function git(root, args) {
	const dir = join(root, '.grimoire-git');
	if (!existsSync(dir)) return [];
	const { stdout, stderr } = spawnSync(
		'git',
		['-C', root, '--git-dir', dir, '--work-tree', root, ...args],
		{ encoding: 'utf8' },
	);
	return `${stdout}${stderr}`.split('\n');
}

function rows(path) {
	if (!existsSync(path)) return [];
	const db = new DatabaseSync(path, { readOnly: true });
	try {
		const tables = db
			.prepare("SELECT name, sql FROM sqlite_master WHERE type = 'table' ORDER BY name")
			.all();
		const definitions = db.prepare('SELECT type, name, sql FROM sqlite_master ORDER BY name').all();
		const all = definitions.map((row) => JSON.stringify(row));
		for (const { name } of tables) {
			const columns = db
				.prepare(`PRAGMA table_info(${name})`)
				.all()
				.map((column) => column.name);
			const types = columns.map((column) => `typeof(${column}) AS type_${column}`).join(', ');
			for (const row of db.prepare(`SELECT *, ${types} FROM ${name} ORDER BY rowid`).all())
				all.push(`${name} ${JSON.stringify(row)}`);
		}
		return all;
	} catch (error) {
		if (error.errstr !== 'file is not a database') throw error;
		return [readFileSync(path, 'latin1')];
	} finally {
		db.close();
	}
}

export function state(root, database) {
	return {
		files: files(root),
		history: git(root, ['log', '--format=%H %an %ae %s%n%b', '--name-status']),
		status: git(root, ['status', '--porcelain', '-uall']),
		rows: rows(database),
	};
}

/** Tells where two states differ. */
export function differences(left, right, scrub = (text) => text) {
	return Object.keys(left).flatMap((part) => {
		const [a, b] = [left[part].map(scrub), right[part].map(scrub)];
		if (a.join('\n') === b.join('\n')) return [];
		const at = Math.max(
			0,
			a.findIndex((line, index) => line !== b[index]),
		);
		return [
			`${part}[${at}] of ${a.length}/${b.length}\n  new: ${a[at]?.slice(0, 600)}\n  old: ${b[at]?.slice(0, 600)}`,
		];
	});
}

/** Undoes a bug of 0.7.4: chapters named like members of Object.prototype broke its counts. */
export const countable = (text) =>
	text.replace(/(\\?)"function Object\(\) \{ \[native code\] \}(1*)\1"/g, (_, _quote, ones) =>
		String(ones.length),
	);
