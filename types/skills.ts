/** The `skills` namespace: procedural guides for language models. */

interface GrimoireSkill {
	name: string;
	description: string;
	content: string;
}

type GrimoireSkillRegistry = readonly GrimoireSkill[];

declare function defineGrimoireSkill<TSkill extends GrimoireSkill>(skill: TSkill): TSkill;

declare const grimoireSkills: { name: string; description: string; content: string }[];

declare function listGrimoireSkills(): { name: string; description: string; content: string }[];

declare function getGrimoireSkillByName(
	name: string,
): { name: string; description: string; content: string } | null;

declare const archiveAndPruneSpellsSkill: { name: string; description: string; content: string };
declare const decomposeOversizedSpellsSkill: { name: string; description: string; content: string };
declare const distillNotesIntoSpellsSkill: { name: string; description: string; content: string };
declare const evolveSpellThroughTiersSkill: { name: string; description: string; content: string };
declare const handleEdgeCasesGracefullySkill: {
	name: string;
	description: string;
	content: string;
};
declare const honeSpellFromEvidenceSkill: { name: string; description: string; content: string };
declare const inscribeSpellsCorrectlySkill: { name: string; description: string; content: string };
declare const maintainGrimoireHealthSkill: { name: string; description: string; content: string };
declare const reconcileUpstreamUpdatesSkill: { name: string; description: string; content: string };
declare const reorganizeSpellChaptersSkill: { name: string; description: string; content: string };
declare const resolveValidationFailuresSkill: {
	name: string;
	description: string;
	content: string;
};
declare const scoutAndAdoptSkillsSkill: { name: string; description: string; content: string };
declare const searchAndRetrieveSpellsSkill: { name: string; description: string; content: string };

export type { GrimoireSkill, GrimoireSkillRegistry };
export {
	archiveAndPruneSpellsSkill,
	decomposeOversizedSpellsSkill,
	defineGrimoireSkill,
	distillNotesIntoSpellsSkill,
	evolveSpellThroughTiersSkill,
	getGrimoireSkillByName,
	grimoireSkills,
	handleEdgeCasesGracefullySkill,
	honeSpellFromEvidenceSkill,
	inscribeSpellsCorrectlySkill,
	listGrimoireSkills,
	maintainGrimoireHealthSkill,
	reconcileUpstreamUpdatesSkill,
	reorganizeSpellChaptersSkill,
	resolveValidationFailuresSkill,
	scoutAndAdoptSkillsSkill,
	searchAndRetrieveSpellsSkill,
};
