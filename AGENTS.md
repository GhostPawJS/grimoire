# Grimoire

`@ghostpaw/grimoire` manages procedural knowledge with Git, SQLite, and a tool facade.

## Use

Install with `npm install @ghostpaw/grimoire` in a consuming project (Node 24).

```ts
import { DatabaseSync } from 'node:sqlite';
import { initGrimoireTables, write, read } from '@ghostpaw/grimoire';

const db = new DatabaseSync(':memory:');
initGrimoireTables(db);
write.dropNote(db, { source: 'practice', content: 'Verify the build before release.' });
const notes = read.pendingNotes(db);
db.close();
```

Callers supply the database; the library does not open file databases.
For file-backed SQLite connections, configure `PRAGMA journal_mode=WAL` and
`PRAGMA busy_timeout=5000` before passing the connection to Grimoire.

Tool definitions live in `core/tools.ml` and are exported through `tools` at the
package root. Use `tools.getGrimoireToolByName(name)` or `tools.grimoireTools`.
Call `tool.handler({ root, db }, input)`; some handlers return promises.
Results contain `ok`, `outcome`, `summary`, and `entities`, with optional
`warnings` and `next`. Success includes `data`; failures include `error` or
`clarification`. `tools.updateSpellTool` writes existing spell content;
`hone_spell` seals it. Write results are compact; `verbose: true` includes full spells.

`scout_skills` is the tool that can touch the network: search, remote adoption,
update checks, and applying remote updates. Local sources can remain offline.
Other tools operate on the local filesystem, Git, or the supplied database.
Git defaults to `<ROOT>/.grimoire-git`; CLI/MCP accept `GHOSTPAW_GRIMOIRE_GIT_DIR`.
The CLI also accepts `--git-dir`, which takes precedence over the environment.
Unsafe parent legacy history is ignored in favor of root-local history, with a warning.
Staging refuses symbolic links and non-regular files before adding any selected paths.
Tracked missing spell folders are pending deletions; repair untracks and checkpoints them.
Moves retain rank and history, and rollback checkpoints do not raise rank.
No-change hone still consumes supplied note IDs. Catalogue warns about note-cap expiry;
future projections do not persist health snapshots or note changes.
CLI exit codes are 0 success, 1 tool error, 2 input validation, 3 not found,
4 conflict, and 70 internal error. `completion` and `completions` generate shell completion.
The `network`, `scouting`, and `registry` namespaces also expose network APIs.

## Layout

The engine is written once in OCaml and built twice: natively for the binary
and with Melange for the npm package.

- `core/`: all behavior and no platform code. Spell files (`safe_path`, `frontmatter`, `skill_md`,
  `spell`, `keeper`, `validation`, `repair`), Git (`git`, `git_dir`, `git_index`, `git_refs`,
  `git_objects`, `history`, `history_log`, `seal`, `rollback`, `lock`), SQLite state (`schema`,
  `notes`, `drafts`, `events`, `provenance`, `health`, `catalogue`), the network (`task`, `tar`,
  `scouting`, `registry`), tools (`tool`, `tools`, `guides`) and surfaces (`cli`, `manual`, `mcp`,
  `skill`, `session`).
- `native/`, `js/`: the platform modules `core/` relies on (`Db`, `Files`, `Host`, `Http`, `Text`,
  `Json`, `Num`, `Clock`, ...), with the same names and interfaces on both sides. `native/` binds the
  SQLite in `vendor/sqlite/` and libcurl; `js/` binds Node and adds the JavaScript API in `js/entry/`.
- `lib/`: the public OCaml library `ghostpaw-grimoire` (module `Grimoire`), documented in
  `grimoire.mli`. The engine below it is `ghostpaw-grimoire.engine` and may change at any time.
- `bin/`: the native command line. `types/`: TypeScript declarations of the npm package.
- `src/demo/`: the browser demo; `docs/`: usage and entity documentation; `dist/`: package output.
- `native/unicode_data.ml` is generated from Node's Unicode tables by `scripts/unicode/generate.mjs`.
- `scripts/npm/`: npm bundle; `scripts/release/`: Linux and macOS binaries; `scripts/sea/`: Windows
  binary, smoke test, startup benchmark; `scripts/guard/`: size, API, consumer and startup guards.

Git always runs as a program with a list of arguments, never through a shell, and only in
`core/git.ml`, which removes the variables that a hook of another repository passes on. What can be read from the repository without it is: refs, the index and the cached
log. Core code never waits for the network: it returns a `Task`, which `Http.run` of either platform
carries out. Paths from callers, archives and front matter pass through `core/safe_path.ml` or
`core/tar.ml` before a file is touched.

## Contribute

Use Node 24 and opam with OCaml 5.4 (`opam install dune melange.6.0.1-54`, and hunt at the commit
named in `.github/actions/ocaml/action.yml`); the native build needs the headers of libcurl and zlib.
Run `npm run check` as the full contribution gate. `npm run check:deps` verifies zero runtime
dependencies. Keep runtime dependencies at zero.

Tests use `node:test` and `node:assert/strict` in `test/`. `npm run test:native` runs the
command-line tests against the native binary. `npm run test:hunt` runs the OCaml suites in
`test/hunt/` and `test/library/`: properties that compare the engine with plain reference versions,
a model of all writes, hostile archives, links and names, cost limits, several domains, and the
native binary under crashes and crowds. A failing property prints its seed; `HUNT_SEED` repeats it
and `HUNT_COUNT` runs more cases. `test/parity/` compares two builds, for example this one and a
published release, on the same random input. Both builds must print and store the same bytes.
Use existing helpers for isolated spell roots and in-memory databases. Tests that write or delete
stay inside folders they made, and no generated path or link may lead out of them.
Assert observable behavior; use a local server for network calls.
Do not weaken assertions, skip tests, or exclude code from coverage.

Changes must be non-breaking and additive. Preserve exported names, signatures,
synchronous behavior, tool names and input fields, CLI flags, and database schema.
Record changes under `Unreleased` in `CHANGELOG.md`.

Maintainers release with `npm run release:patch` or `npm run release:minor`;
these update the version, create a tag, and push it. Tag-triggered CI verifies
and publishes to npm with provenance. Leave review changes uncommitted.

Run `npm run surfaces` to regenerate SKILL.md, skills/, and directory manifests.
Update budgets and the API snapshot (`npm run budgets:update`) only on purpose, and say why in the
commit message.
