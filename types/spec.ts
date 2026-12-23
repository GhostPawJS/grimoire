/** The `spec` namespace: reading and writing SKILL.md. */

type SkillMdFrontmatter = {
	name: string;
	description: string;
	license?: string;
	compatibility?: string;
	allowedTools?: string;
	disableModelInvocation?: boolean;
	metadata?: Record<string, string>;
};

type SkillMdValidationResult = {
	valid: boolean;
	errors: string[];
	warnings: string[];
};

type SkillMdParseResult =
	| {
			ok: true;
			frontmatter: SkillMdFrontmatter;
			body: string;
	  }
	| {
			ok: false;
			error: string;
	  };

declare function countBodyLines(content: string): number;

declare function normalizeFrontmatter(raw: Record<string, unknown>): SkillMdFrontmatter;

declare function parseFrontmatterYaml(yamlBlock: string): Record<string, unknown>;

declare function parseSkillMd(content: string): SkillMdParseResult;

declare function serializeSkillMd(frontmatter: SkillMdFrontmatter, body: string): string;

declare function validateSkillMd(
	content: string,
	options?: {
		strict?: boolean;
	},
): SkillMdValidationResult;

export type { SkillMdFrontmatter, SkillMdParseResult, SkillMdValidationResult };
export {
	countBodyLines,
	normalizeFrontmatter,
	parseFrontmatterYaml,
	parseSkillMd,
	serializeSkillMd,
	validateSkillMd,
};
