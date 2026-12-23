/** Runs `body` with environment variables set, or unset where the value is `undefined`. */
export function withEnv<T>(values: Record<string, string | undefined>, body: () => T): T {
	const set = (entries: [string, string | undefined][]) => {
		for (const [name, value] of entries)
			if (value === undefined) delete process.env[name];
			else process.env[name] = value;
	};
	const previous = Object.keys(values).map((name): [string, string | undefined] => [
		name,
		process.env[name],
	]);
	set(Object.entries(values));
	const restore = () => set(previous);
	try {
		const result = body();
		if (result instanceof Promise) return result.finally(restore) as T;
		restore();
		return result;
	} catch (error) {
		restore();
		throw error;
	}
}
