// Stands in for the network: a few GitHub repositories and the skill registry, answered from memory.
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';

const skill = (name, body, extra = '') =>
	`---\nname: ${name}\ndescription: ${name} does things\n${extra}---\n# ${name}\n\n${body}\n`;

function archive(files) {
	const root = mkdtempSync(join(tmpdir(), 'grimoire-archive-'));
	try {
		for (const [path, text] of Object.entries(files)) {
			mkdirSync(dirname(join(root, 'repo-main', path)), { recursive: true });
			writeFileSync(join(root, 'repo-main', path), text);
		}
		execFileSync('tar', ['-czf', 'archive.tgz', 'repo-main'], {
			cwd: root,
			env: { ...process.env, COPYFILE_DISABLE: '1' },
		});
		return readFileSync(join(root, 'archive.tgz'));
	} finally {
		rmSync(root, { recursive: true });
	}
}

/** What the outside world holds; `advance` lets upstream publish a new version. */
export function world() {
	let version = 1;
	const repositories = {
		'octo/tools': () => ({
			'SKILL.md': skill('tools', `Version ${version}`),
			'references/a.md': `reference ${version}`,
			LICENSE: 'MIT',
		}),
		'octo/many': () => ({
			'skills/first/SKILL.md': skill('first', `Version ${Math.ceil(version / 2)}`),
			'skills/second/SKILL.md': skill('second', 'Stable', 'license: MIT\n'),
			'skills/second/scripts/run.sh': `echo ${version}`,
			'skills/broken/SKILL.md': 'nothing',
			'readme.md': 'x',
		}),
		'octo/none': () => ({ 'readme.md': 'x' }),
	};
	const cache = new Map();
	const tarball = (name) => {
		const key = `${name}@${version}`;
		if (!cache.has(key)) cache.set(key, archive(repositories[name]()));
		return cache.get(key);
	};
	const entries = [
		{
			slug: 'first',
			name: 'first',
			description: 'First skill',
			sourceRepo: 'octo/many',
			totalInstalls: 12,
		},
		{
			slug: 'second',
			name: 'second',
			description: 'Second',
			source_repo: 'https://github.com/octo/many.git',
			skill_path: 'skills/second/SKILL.md',
			ref: 'v 1',
		},
		{
			slug: 'tools',
			name: 'tools',
			description: 'Tools',
			repository: { full_name: 'octo/tools' },
			path: 'SKILL.md',
			adoptionCount: 3,
		},
		{ slug: 'odd', name: 'odd', description: 'Odd', repo: '../etc' },
		{ slug: 7, name: null },
		null,
		{
			slug: 'first',
			name: 'again',
			description: 'Again',
			sourceRepo: 'octo/many',
			fetchUrl: 'https://x.test/',
		},
		{ slug: 'lost', name: 'lost', description: 'Ünï 😀', sourceRepo: 'octo/none', sourcePath: 5 },
	];
	const json = (value, status = 200) => new Response(JSON.stringify(value), { status });
	const requests = [];
	const answer = (url, init) => {
		const { host, pathname, searchParams } = new URL(url);
		if (host === 'codeload.github.com') {
			const [, owner, repo, , ref] = pathname.split('/');
			const name = `${owner}/${repo}`;
			if (!(name in repositories) || ref === 'gone')
				return new Response('404: Not Found', { status: 404, statusText: 'Not Found' });
			if (ref === 'garbage') return new Response('this is no archive');
			return new Response(tarball(name));
		}
		if (host === 'api.github.com' && pathname === '/search/code') {
			const query = searchParams.get('q');
			if (query.includes('secret')) return json({}, 401);
			if (query.includes('empty')) return json({ items: null });
			return json({
				items: [
					{
						name: 'SKILL.md',
						path: 'skills/first/SKILL.md',
						repository: { full_name: 'octo/many' },
					},
					{ name: 'SKILL.md', path: 'SKILL.md', repository: { full_name: 'octo/tools' } },
					{ name: 'SKILL.md', path: 'ä b/SKILL.md', repository: { full_name: 'octo/tools' } },
					{ name: 'SKILL.md', path: 3 },
					null,
				],
			});
		}
		if (host === 'api.github.com') {
			const name = pathname.split('/').slice(2, 4).join('/');
			if (!(name in repositories)) return json({}, 404);
			return json({
				tree: Object.keys(repositories[name]()).map((path) => ({ path, type: 'blob' })),
			});
		}
		if (pathname === '/api/v1/search') {
			const query = searchParams.get('q');
			if (query.includes('down')) return json({}, 503);
			const found = entries.slice(0, Number(searchParams.get('limit')));
			if (query.includes('wrapped')) return json({ results: found });
			if (query.includes('skills')) return json({ skills: found });
			if (query.includes('data')) return json({ data: found });
			if (query.includes('nothing')) return json({ hello: 1 });
			return json(found);
		}
		if (pathname === '/api/v1/repos/analyze') {
			const { url: repo } = JSON.parse(init.body);
			if (repo.includes('fail')) return new Response('', { status: 500, statusText: 'Broken' });
			return json({
				repo,
				branch: 'main',
				skills: [{ name: 'a', path: 'b', description: 'c', extra: [1.5] }],
			});
		}
		if (pathname.startsWith('/api/v1/skills/')) {
			const slug = pathname.slice('/api/v1/skills/'.length);
			if (slug === 'tools') return json({ repo: 'octo/tools' });
			if (slug === 'pinned') return json({ repo: 'octo/many', ref: 'v1' });
			if (slug === 'empty') return json({});
			return new Response('', { status: 404, statusText: 'Not Found' });
		}
		throw new TypeError('fetch failed');
	};
	return {
		requests,
		advance: () => version++,
		fetch: async (url, init) => {
			requests.push(
				`${init?.method ?? 'GET'} ${url} ${JSON.stringify(init?.headers ?? {})} ${init?.body ?? ''}`,
			);
			return answer(String(url), init);
		},
	};
}
