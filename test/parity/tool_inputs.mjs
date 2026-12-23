// Random inputs for every tool, good ones and bad ones.
import { chapters, contentOf, names, words } from './content.mjs';

export function toolInputs(chance, { source, now }) {
	const { random, below, pick } = chance;
	const content = contentOf(chance);
	const flag = () => pick([undefined, undefined, true, false]);
	const list = (make) => pick([undefined, [], [make()], [make(), make()]]);
	const id = () => (random() < 0.05 ? pick([0, -1, 99999]) : 1 + below(15));
	const chapter = () =>
		pick([undefined, undefined, ...chapters, random() < 0.1 ? 'Bad One' : 'web']);
	const skill = (name) => (random() < 0.7 ? content.plain(name) : content.spell(name));
	const path = () =>
		random() < 0.92
			? `${pick(chapters)}/${pick(names)}`
			: pick([
					'nope',
					'ops/',
					'/alpha',
					'a/b/c',
					'../x/y',
					'ops/Alpha',
					'.shelved/ops',
					'ops/alpha/',
					'',
					'öps/x',
					'.grimoire-git/x',
					'.',
					'..',
					'ops/..',
				]);
	const make = {
		search_grimoire: () => ({
			query: pick([content.phrase(2), '***', 'x']),
			chapters: list(() => pick(chapters)),
		}),
		review_grimoire: () => ({
			view: pick([
				'check',
				'chapters',
				'health',
				'resonance',
				'notes',
				'drafts',
				'validation',
				'provenance',
				'index',
				'zzz',
			]),
			limit: pick([undefined, undefined, 0, 2, -1, 1.5]),
			now: now(),
			format: pick([undefined, undefined, 'prompt']),
			strict: flag(),
		}),
		inspect_grimoire_item: () => ({ path: path(), strict: flag() }),
		inscribe_spell: () => {
			const name = pick(names);
			return {
				name,
				content: skill(name),
				chapter: chapter(),
				force: flag(),
				verbose: flag(),
				strict: flag(),
			};
		},
		update_spell: () => {
			const at = path();
			return pick([
				{ path: at, content: skill(at.split('/')[1] ?? 'x'), verbose: flag() },
				{ path: at, replace: [{ old: pick([...words, 'name', '$&']), with: content.phrase(2) }] },
				{ path: at, appendSection: { heading: 'Failure paths', body: content.body(4) } },
				{ path: at },
			]);
		},
		hone_spell: () => ({
			paths: list(path),
			message: pick([undefined, 'm', '']),
			note_ids: list(id),
			noteIds: list(id),
			verbose: flag(),
		}),
		manage_spell: () => ({
			action: pick([
				'shelve',
				'unshelve',
				'move',
				'delete',
				'repair',
				'repair_all',
				'rollback',
				'burn',
			]),
			path: pick([undefined, path(), path(), path()]),
			target: path(),
			ref: pick(['HEAD', 'HEAD~1', 'x']),
			force: flag(),
			verbose: flag(),
		}),
		drop_note: () => ({
			source: pick(['practice', 'failure', ' ', '']),
			content: pick([content.phrase(10), content.phrase(10), content.phrase(10), '', '\ud800']),
			domain: chapter(),
		}),
		manage_draft: () => ({
			action: pick(['submit', 'submit', 'approve', 'dismiss']),
			title: content.phrase(2),
			rationale: content.phrase(2),
			noteIds: list(id),
			note_ids: list(id),
			chapter: chapter(),
			draftId: id(),
		}),
		run_catalogue: () => ({ now: now() }),
		scout_skills: () => ({
			action: pick(['adopt', 'search', 'check_updates', 'apply_update']),
			source: source(),
			query: pick(['deploy', 'secret', 'down', '']),
			chapter: chapter(),
			path: path(),
			strict: flag(),
		}),
	};
	/** Now and then with a field that is missing, superfluous or of the wrong type. */
	const spoil = (input) => {
		const keys = Object.keys(input);
		if (random() > 0.12 || !keys.length) return input;
		const key = pick(keys);
		return pick([
			() => ({ ...input, [key]: pick([null, 5, 'x', [], {}, true, [1], [null]]) }),
			() => ({ ...input, surprise: 1 }),
			() => Object.fromEntries(Object.entries(input).filter(([name]) => name !== key)),
		])();
	};
	return Object.fromEntries(
		Object.entries(make).map(([name, input]) => [name, () => spoil(input())]),
	);
}
