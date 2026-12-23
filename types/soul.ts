/** The `soul` namespace: the character of a model that keeps a grimoire. */
interface GrimoireSoulTrait {
	principle: string;
	provenance: string;
}
interface GrimoireSoul {
	slug: string;
	name: string;
	description: string;
	essence: string;
	traits: readonly GrimoireSoulTrait[];
}
declare const grimoireSoulEssence: string;
declare const grimoireSoulTraits: {
	principle: string;
	provenance: string;
}[];
declare const grimoireSoul: GrimoireSoul;
declare function renderGrimoireSoulPromptFoundation(soul?: GrimoireSoul): string;
export type { GrimoireSoul, GrimoireSoulTrait };
export {
	grimoireSoul,
	grimoireSoulEssence,
	grimoireSoulTraits,
	renderGrimoireSoulPromptFoundation,
};
