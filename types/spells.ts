/** The `spells` namespace: spell files. */
import type { GrimoireDb } from './database.ts';
import type { Tier } from './git.ts';
import type { SkillMdFrontmatter } from './spec.ts';

type SpellFiles = {
	scripts: string[];
	references: string[];
	assets: string[];
};

type Spell = {
	name: string;
	chapter: string;
	path: string;
	absolutePath: string;
	skillMdPath: string;
	description: string;
	body: string;
	bodyLines: number;
	rank: number;
	tier: Tier;
	files: SpellFiles;
	frontmatter: SkillMdFrontmatter;
};

type RenderedContent = {
	body: string;
	compiledSummary?: string;
	allowedTools?: string;
	tier: Tier;
	rank: number;
};

type ListSpellsOptions = {
	chapters?: string[];
};

type DuplicationWarning = {
	existingPath: string;
	similarity: number;
};

type RepairFix = {
	code: string;
	description: string;
};

type RepairResult = {
	path: string;
	fixes: RepairFix[];
};

type InscribeInput = {
	strict?: boolean;
	force?: boolean;
	name: string;
	chapter?: string;
	content: string;
	now?: number;
	gitDir?: string;
};

type InscribeResult = {
	noOp?: boolean;
	spell: Spell;
	warnings: DuplicationWarning[];
};

declare function deleteSpell(
	root: string,
	path: string,
	db?: GrimoireDb,
	options?: {
		gitDir?: string;
	},
): void;

declare function getContent(root: string, path: string, db?: GrimoireDb): string;

declare function getSpell(root: string, path: string, db?: GrimoireDb, gitDir?: string): Spell;

declare function inscribe(
	root: string,
	db: GrimoireDb | undefined,
	input: InscribeInput,
): InscribeResult;

declare function listChapters(root: string): string[];

declare function listSpells(root: string, options?: ListSpellsOptions): Spell[];

declare function moveSpell(
	root: string,
	from: string,
	to: string,
	db?: GrimoireDb,
	options?: {
		force?: boolean;
		gitDir?: string;
	},
): {
	from: string;
	to: string;
};

interface RenderContentOptions {
	contextId?: string | number;
	gitDir?: string;
}

declare function renderContent(
	root: string,
	path: string,
	db?: GrimoireDb,
	options?: RenderContentOptions,
): RenderedContent;

declare function repair(
	root: string,
	path: string,
	options?: {
		gitDir?: string;
	},
): RepairResult;

declare function repairAll(
	root: string,
	options?: {
		gitDir?: string;
	},
): RepairResult[];

declare function shelve(
	root: string,
	path: string,
	db?: GrimoireDb,
	options?: {
		gitDir?: string;
	},
): {
	path: string;
};

declare function unshelve(
	root: string,
	shelvedPath: string,
	db?: GrimoireDb,
	options?: {
		force?: boolean;
		gitDir?: string;
	},
): {
	path: string;
};

/**
 * Write new SKILL.md content to an existing spell, leaving the change
 * uncommitted. Call hone_spell / write.seal afterward to advance rank.
 */
declare function updateSpell(
	root: string,
	path: string,
	content: string,
	options?: {
		gitDir?: string;
		strict?: boolean;
	},
): void;

export type {
	DuplicationWarning,
	InscribeInput,
	InscribeResult,
	ListSpellsOptions,
	RenderContentOptions,
	RenderedContent,
	RepairFix,
	RepairResult,
	Spell,
	SpellFiles,
};
export {
	deleteSpell,
	getContent,
	getSpell,
	inscribe,
	listChapters,
	listSpells,
	moveSpell,
	renderContent,
	repair,
	repairAll,
	shelve,
	unshelve,
	updateSpell,
};
