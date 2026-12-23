// Repeatable random choices.
export function randomness(seed) {
	let state = Number(seed) * 2654435761 + 1;
	const random = () => {
		state = (Math.imul(state ^ (state >>> 15), 0x2c1b3c6d) + 0x9e3779b9) >>> 0;
		return ((state ^ (state >>> 13)) >>> 0) / 4294967296;
	};
	const below = (limit) => Math.floor(random() * limit);
	const pick = (list) => list[below(list.length)];
	const maybe = (chance, ...items) => (random() < chance ? items : []);
	const some = (count, make) => Array.from({ length: below(count + 1) }, make);
	return { random, below, pick, maybe, some };
}
