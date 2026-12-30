function formatCount(n: number, singular: string, plural = `${singular}s`): string {
	return `${n} ${n === 1 ? singular : plural}`;
}

export { formatCount as count };

export function summarizeCount(count: number, singular: string, plural = `${singular}s`): string {
	return `Found ${formatCount(count, singular, plural)}.`;
}

export function summarizeSpellAction(action: string, path: string): string {
	return `${action.charAt(0).toUpperCase()}${action.slice(1)} spell \`${path}\`.`;
}
