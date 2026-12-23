// Spell files as people, agents and attackers write them.
export const words =
	'deploy release verify checksum docker rollback staging database backup restore Café Über naïve reviews reviewing tests testing the a of config server 部署 emoji😀 v2.1 pre-flight'.split(
		' ',
	);
export const names = ['alpha', 'beta-two', 'gamma', 'verify-release', 'x1', 'constructor'];
export const chapters = ['general', 'ops', 'web', 'constructor'];

export function contentOf({ random, pick, maybe, some, below }) {
	const phrase = (count = 8) => [pick(words), ...some(count, () => pick(words))].join(' ');
	const line = () =>
		pick([
			() => phrase(12),
			() => `- ${phrase()}`,
			() => `${1 + below(9)}. ${phrase()}`,
			() => `# ${phrase(3)}`,
			() => `## ${pick(['Workflow', 'Failure paths', 'Edge cases', 'When to use', phrase(2)])}`,
			() => '',
			() => '```sh',
			() => '```',
			() => '---',
			() => `\t${phrase(3)}  `,
			() => `${phrase(3)}\r`,
			() => '<!-- note -->',
		])();
	const scalar = () =>
		pick([
			() => phrase(),
			() => `"${phrase()}"`,
			() => `'${phrase()}'`,
			() => `"a \\"quoted\\" ${phrase(2)}"`,
			() => `'it''s ${phrase(2)}'`,
			() => `>\n  ${phrase()}\n  ${phrase()}`,
			() => `|\n  ${phrase()}\n\n  ${phrase()}`,
			() => '|-\n  one\n    two\n',
			() => `${phrase(2)} # comment`,
			() => `key: ${phrase(2)}`,
			() => '',
			() => '""',
			() => '[a, b]',
			() => 'true',
			() => '42',
			() => '~',
			() => `*${phrase(1)}`,
			() => '"unclosed',
		])();
	const body = (size = 14) => some(size, line).join('\n');
	const spell = (name = pick(names)) => {
		const fields = [
			...maybe(
				0.95,
				`name: ${pick([name, name, name, name, name, `"${name}"`, 'other', 'Bad Name', ''])}`,
			),
			...maybe(0.95, `description: ${random() < 0.6 ? phrase() : scalar()}`),
			...maybe(0.1, `license: ${scalar()}`),
			...maybe(0.1, `compatibility: ${scalar()}`),
			...maybe(
				0.15,
				`allowed-tools: ${pick(['Bash Read', 'Bash, Read', '[Bash, Read]', scalar()])}`,
			),
			...maybe(0.1, `disable-model-invocation: ${pick(['true', 'false', 'yes', '1', '"true"'])}`),
			...maybe(
				0.15,
				`metadata:\n  author: ${phrase(1)}\n  version: ${pick(['1.0', '"1.0"', '2'])}`,
			),
			...maybe(0.05, `unknown: ${scalar()}`),
			...maybe(0.05, line()),
		];
		if (random() < 0.15) fields.reverse();
		const end = random() < 0.05 ? '\r\n' : '\n';
		return pick([
			() => `---\n${fields.join('\n')}\n---\n${body()}`,
			() => `---\n${fields.join('\n')}\n---\n\n${body()}\n`,
			() => `---\n${fields.join('\n')}\n---\n${body()}`.replaceAll('\n', end),
			() =>
				random() < 0.3
					? pick([
							body(),
							'',
							'---',
							'---\n---',
							`---\n${fields.join('\n')}`,
							`\n---\nname: ${name}\n---\n`,
							`\ufeff---\nname: ${name}\ndescription: x\n---\n`,
						])
					: `---\nname: ${name}\ndescription: ${phrase()}\n---\n${body()}`,
		])();
	};
	/** A spell nobody has to complain about. */
	const plain = (name) =>
		`---\nname: ${name}\ndescription: ${phrase().replaceAll(':', '')}\n---\n${body()}\n`;
	return { phrase, body, spell, plain, line };
}
