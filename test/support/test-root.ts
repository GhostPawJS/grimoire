import './sandbox.ts';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from './tmpdir.ts';

export interface TestSpellLayout {
	name: string;
	content?: string;
}

export interface TestChapterLayout {
	name: string;
	spells: TestSpellLayout[];
}

export interface TestRootLayout {
	chapters?: TestChapterLayout[];
}

function skillMd(name: string): string {
	return `---\nname: ${name}\ndescription: A test spell named ${name}\n---\n\n# ${name}\n\nBody content for ${name}.\n`;
}

export function createTestRoot(layout?: TestRootLayout): {
	root: string;
	cleanup: () => void;
} {
	const base = mkdtempSync(join(tmpdir(), 'grimoire-test-root-'));
	try {
		const root = join(base, 'root');
		mkdirSync(root);

		if (layout?.chapters) {
			for (const chapter of layout.chapters) {
				for (const spell of chapter.spells) {
					const spellDir = join(root, chapter.name, spell.name);
					mkdirSync(spellDir, { recursive: true });
					writeFileSync(join(spellDir, 'SKILL.md'), spell.content ?? skillMd(spell.name));
				}
			}
		}

		return {
			root,
			cleanup: () => rmSync(base, { recursive: true, force: true }),
		};
	} catch (error) {
		rmSync(base, { recursive: true, force: true });
		throw error;
	}
}
