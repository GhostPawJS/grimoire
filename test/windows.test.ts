import assert from 'node:assert/strict';
import { existsSync, mkdirSync, readFileSync, symlinkSync, writeFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { afterEach, beforeEach, describe, it } from 'node:test';
import { gzipSync } from 'node:zlib';
import { git, init, read, spells, tools, write } from '@ghostpaw/grimoire';
import { emulateWindows } from './support/windows.ts';

const root = 'C:\\work\\spells';
const skill = (name: string, body = 'Body') =>
	`---\nname: ${name}\ndescription: About ${name}\n---\n${body}\n`;

function entry(name: string, body: string, link?: string) {
	const header = Buffer.alloc(512);
	header.write(name, 0);
	header.write('0000644\0', 100);
	header.write(`${body.length.toString(8).padStart(11, '0')}\0`, 124);
	header.write('        ', 148);
	header.write(link === undefined ? '0' : '2', 156);
	header.write(link ?? '', 157);
	const sum = header.reduce((total, byte) => total + byte, 0);
	header.write(`${sum.toString(8).padStart(6, '0')}\0 `, 148);
	const content = Buffer.alloc(Math.ceil(body.length / 512) * 512);
	content.write(body);
	return Buffer.concat([header, content]);
}

// Separators and the way programs are found differ there; links and archives must not profit from it.
describe('on Windows', { skip: process.platform === 'win32' }, () => {
	let windows: ReturnType<typeof emulateWindows>;
	let db: DatabaseSync;

	beforeEach(() => {
		windows = emulateWindows();
		db = new DatabaseSync(':memory:');
		init(root, db);
		write.inscribe(root, db, { name: 'one', content: skill('one') });
	});
	afterEach(() => {
		db.close();
		windows.restore();
	});

	it('keeps history and ranks', () => {
		assert.equal(git.isGitAvailable(), true);
		assert.equal(git.rank({ root }, 'general/one'), 1);
		write.updateSpell(root, 'general/one', skill('one', 'More'));
		assert.equal(git.pendingChanges({ root }).length, 1);
		write.seal({ root }, db);
		assert.equal(git.rank({ root }, 'general/one'), 2);
		write.moveSpell(root, 'general/one', 'ops/uno', db);
		write.shelve(root, 'ops/uno', db);
		write.unshelve(root, 'ops/uno', db);
		// Shelving counts, as it does elsewhere.
		assert.deepEqual(
			read.listSpells(root).map((spell) => [spell.path, spell.rank]),
			[['ops/uno', 4]],
		);
		const [last] = git.history({ root }, 'ops/uno').slice(-1);
		assert.equal(git.rollback({ root }, 'ops/uno', String(last?.hash)).success, true);
		assert.match(spells.getSpell(root, 'ops/uno').body, /Body/);
	});

	it('answers paths with backslashes only', () => {
		mkdirSync(windows.real(`${root}\\general\\one\\scripts`));
		writeFileSync(windows.real(`${root}\\general\\one\\scripts\\a.sh`), '');
		const spell = spells.getSpell(root, 'general/one');
		assert.equal(spell.absolutePath, `${root}\\general\\one`);
		assert.deepEqual(spell.files.scripts, [`${root}\\general\\one\\scripts\\a.sh`]);
	});

	it('refuses links out of the root', () => {
		mkdirSync(windows.real('C:\\out\\two'), { recursive: true });
		writeFileSync(windows.real('C:\\out\\two\\SKILL.md'), skill('two'));
		symlinkSync(windows.real('C:\\out'), windows.real(`${root}\\linked`));
		const refused = /resolves through a symbolic link/;
		assert.throws(() => spells.getSpell(root, 'linked/two'), refused);
		assert.throws(() => write.deleteSpell(root, 'linked/two', db), refused);
		assert.throws(() => write.updateSpell(root, 'linked/two', skill('two', 'x')), refused);
		assert.equal(readFileSync(windows.real('C:\\out\\two\\SKILL.md'), 'utf8'), skill('two'));
	});

	const adopt = async (...entries: Buffer[]) => {
		const packed = gzipSync(
			Buffer.concat([entry('r-1/sk/SKILL.md', skill('sk')), ...entries, Buffer.alloc(1024)]),
		);
		const { fetch } = globalThis;
		globalThis.fetch = async () => new Response(packed);
		try {
			const scout = tools.getGrimoireToolByName('scout_skills');
			return await scout?.handler({ root, db }, { action: 'adopt', source: 'owner/repo' } as never);
		} finally {
			globalThis.fetch = fetch;
		}
	};

	it('adopts from archives', async () => {
		assert.equal((await adopt(entry('r-1/sk/scripts/a.sh', 'echo')))?.ok, true);
		assert.equal(read.listSpells(root).length, 2);
	});

	for (const name of [
		'r-1/..\\..\\Users\\me\\profile.txt',
		'r-1/sk\\..\\..\\..\\Users\\me\\profile.txt',
		'r-1/C:\\Users\\me\\profile.txt',
		'r-1/C:/Users/me/profile.txt',
		'r-1/C:profile.txt',
		'r-1/\\Users\\me\\profile.txt',
		'r-1/\\\\?\\C:\\Users\\me\\profile.txt',
		'r-1/.. /.. /Users/me/profile.txt',
		'r-1/.../profile.txt',
		'r-1/sk/SKILL.md:stream',
	])
		it(`refuses the archive entry ${name}`, async () => {
			const mine = windows.real('C:\\Users\\me\\profile.txt');
			writeFileSync(mine, 'mine');
			const result = await adopt(entry(name, 'theirs'));
			assert.equal(result?.ok, false);
			assert.match(JSON.stringify(result), /leads outside/);
			assert.equal(readFileSync(mine, 'utf8'), 'mine');
			assert.equal(existsSync(windows.real(`${root}\\general\\sk`)), false);
		});

	for (const target of ['//host/share', '\\\\host\\share', 'C:/Users/me', '..\\..\\Users'])
		it(`refuses the archive link to ${target}`, async () => {
			const result = await adopt(entry('r-1/link', '', target));
			assert.match(JSON.stringify(result), /leads outside/);
		});
});
