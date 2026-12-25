# Changelog

All notable changes are documented here using [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- An OCaml library, `ghostpaw-grimoire`, with the module `Grimoire`.

### Changed

- The engine is written in OCaml. The npm package is transpiled from it and keeps its API, types, `node:sqlite` storage and zero runtime dependencies. Commands, output, MCP replies, history and stored data are unchanged.
- The Linux and macOS binaries are native executables of 5 to 11 MB with SQLite built in. Linux binaries are static and also run on Alpine and other musl systems. The Windows binary still embeds Node.js.
- Most operations need fewer Git processes, reads usually none. The log of a repository is kept in `grimoire-log` inside the Git directory and only extended. Commands that work with spells take 55 to 98% less CPU time, and libraries with long histories gain most.
- Archives are unpacked by the package itself instead of the program `tar`. Special files and entries that lead out of the archive, also through a link, are refused, as are damaged and incomplete archives. Links are never followed.
- Git variables that name a repository or a part of it, such as `GIT_DIR`, `GIT_INDEX_FILE`, `GIT_OBJECT_DIRECTORY` and `GIT_NAMESPACE`, are not passed on to Git. Use `--git-dir` or `GHOSTPAW_GRIMOIRE_GIT_DIR` to choose the history. If a history is incomplete without one of them, writes are refused before they change anything. Variables that configure Git, such as `GIT_CONFIG_GLOBAL`, work as before; a relative path in them now starts at the current directory.
- Building from source needs opam with OCaml 5.4, dune and Melange.

### Fixed

- Histories whose log exceeds 1 MiB no longer lose all ranks or make writes fail.
- Commit messages that contain `COMMIT:` or `FILES:` no longer confuse ranks and history.
- Commands work when they are started from a folder inside the spell root. Only moving, shelving, unshelving, deleting or rolling back a spell is still refused from inside its own folder. The error now names that folder, where 0.7.4 reported an unrelated path. The same writes are refused when the current directory was deleted or cannot be read; 0.7.4 changed the folders then, but recorded nothing in the history.
- Rolling back a spell that has files with non-ASCII names restores it instead of deleting it and failing.
- A chapter named like a member of JavaScript objects, such as `constructor`, no longer breaks the catalogue and chapter counts, and such a tool action is a validation error.
- Moving a spell onto itself under another case with `--force` no longer deletes it on case-insensitive file systems.
- Several processes no longer remove each other's lock after a crash, a program killed while it takes the lock does not block others for a minute, and a Git process that outlives its killed program is waited for.
- A registry entry with an impossibly large adoption count no longer makes the local index unreadable.
- Writes refuse a time or count that could not be read back, before they change anything. `now: 1.7e18` made all notes or events unreadable.
- `submitDraft` without `noteIds` fails with a validation error instead of one of SQLite.
- Moving a spell whose `SKILL.md` cannot be read fails before anything is moved, and before `--force` removes the spell at the target.
- Sealing all changes works again after a move or shelve was killed just before its commit. It failed every time with "pathspec did not match".
- Commands work inside the hooks and aliases of another repository. They took over its index and objects, so they failed, put their files into its next commit or broke it, or lost what they had sealed when a push was refused.
- With a `git` that cannot run, for example because its configuration is broken, writes to a library that has a history are refused before they change anything. 0.7.4 made the changes and recorded nothing. A library without a history still works without one.
- `install.sh` says which option lacks its value instead of ending silently.
- The Docker image contains `git`; without it, spells had neither history nor rank there.
- Several processes that write to the database at once wait for each other instead of failing early with "database is locked".

## [0.7.4] - 2026-11-18

### Fixed

- Preserve CLI command output in quiet mode while suppressing the default database notice.
- Show required flags such as `note drop --source` in command usage and identify flags that can be supplied positionally.

## [0.7.3] - 2026-11-11

- Announce built-in default database use on stderr in CLI/MCP, with quiet suppression and opt-in `GHOSTPAW_GRIMOIRE_REQUIRE_EXPLICIT=1` refusal before writes.
- Add CLI `spell hone --all`; warn with pending paths before bare hone, refuse it in strict mode, and reject `--all` with paths.
- Document database selection, the strict mode and `--all` in the CLI help, skill and cheat sheet.
- Reduce bundle sizes (CLI 181 KB to 168 KB minified) by sharing spell, scouting, database-mapping and CLI logic; command behavior is unchanged.
- Fix the CLI `check` alias waiting for stdin before opening existing, missing, or unmigrated databases.
- Suppress ignored-parent Git warnings when a Git directory is explicitly configured.
- Support dash-leading CLI values with `--flag=value`, the `--` separator, and `@file` replacement text.
- Add read-only `check` / `review check` and facade/MCP check view combining resonance with the saved catalogue without initialization or migrations.

## [0.7.2] - 2026-11-10

### Changed

- Document writable database roots for sandboxed agent harnesses in the README and generated agent skill.

- Derive the default spell root and root-local Git history from a file-backed GHOSTPAW_GRIMOIRE_DB; document explicit state precedence.

### Added

- `-q` short alias for `--quiet`.

## [0.7.1] - 2026-11-05

### Changed

- `spell inscribe` and `spell move` refuse to overwrite an existing spell unless `--force` (tool: `force: true`) is passed. Before, the target was overwritten silently.
- MCP `tools/list` payload shrinks from 10,714 to 7,311 bytes (2,336 to 1,602 cl100k tokens) with all 11 tools and every input field kept.
- The `decompose-oversized-spells` guide first looks for a better abstraction that makes the spell smaller; splitting is the last resort.
- Remove landing page sources and the automated site deployment workflow; retain the demo build tooling. Demo fonts can be supplied through `DOCS_FONT_DIR`.
- Update the website for 0.7.0, including the pinned installer, release metadata, and opt-in strict frontmatter validation.

### Added

- `spell update --replace <old> --with <new>` (repeatable; each old text must match exactly once) and `--append-section <heading> --body <text|@file>`; tool inputs `replace` and `appendSection`.
- Write results carry `commitHash` or `rollbackHash`.
- `spell hone` warns `direct edit detected, not via update` for spells edited on disk, and still seals them.
- `inspect --compact` omits the spell body.

### Fixed

- `inspect` and other git-backed reads honor `GHOSTPAW_GRIMOIRE_GIT_DIR` instead of warning `degraded_no_git`.
- Re-inscribing identical content no longer raises the rank.
- `spell hone` with nothing to seal returns `already sealed by inscribe <hash>` with that hash instead of an empty `commitHash`.
- A `--db` path whose parent cannot be created reports `Cannot create database directory <dir>: <reason>` and exits 2.

## [0.7.0] - 2026-11-04

### Added

- Opt-in strict frontmatter validation in library options, validating CLI commands (`--strict`), and matching MCP tools. Invalid YAML values and unknown fields become errors with field/value details; default warnings remain unchanged.

## [0.6.1] - 2026-10-29

### Fixed

- Clean up temporary guard roots on exit, tarball directories on setup errors, and test roots on setup failures.
- Update only the frontmatter name line when moving spells, preserving all other bytes; forced replacements retain the source history and rank.
- Roll back revisions across moves using the historical spell path while retaining the current name.
- Return success for hone commits containing manually deleted spells.
- Reject malformed opening frontmatter delimiters, including literal leading `@` passed with the documented `@@` escape.

## [0.6.0] - 2026-10-28

### Added

- Contextual Bash and Zsh completion for command groups, verbs, and flags, registered for both the package binary and `grimoire`; `completion` aliases `completions`.
- Search warnings when GitHub requires authentication, with `GITHUB_TOKEN` support and registry results retained.

### Changed

- Git staging validates the complete selected file set and directory components before adding anything; symbolic links and non-regular files are refused.
- Unsafe parent legacy history is ignored with one warning in favor of root-local history. Inscribe and adoption check repository scope before writing; batch scope failures return one error.
- CLI input validation uses exit 2, missing entities use exit 3, conflicts use exit 4, and internal errors use exit 70. Recovery hints no longer repeat conflict messages, and history-hash hints appear only for rollback errors.
- No-change hone consumes supplied note IDs and returns the distilled IDs. Catalogue reports note-cap expiry counts; future projections leave persisted health and notes unchanged.

### Fixed

- Hand-deleted tracked spells no longer block other writes. Scoped hone leaves unrelated deletions pending; explicit or unscoped hone and delete record selected deletions. Repair and repair-all untrack missing spell folders and commit the repair.
- Forced inscribe checkpoints identical on-disk content when it is absent from Git history.
- Moves preserve rank and follow renamed spell history; rollback checkpoints do not raise rank. Existing move targets require `force: true`.
- Registry search results carry `sourceRepo` and an adoptable `fetchUrl`: the skill folder is looked up in the repository tree (one request per repository) and returned as a GitHub tree URL, with a `path_unresolved` warning when it cannot be found. GitHub code-search results also point at their skill folder. `scout adopt` of a GitHub tree URL imports only that folder.
- Verb help accepts trailing positional values, including `review index -h` and `--help`.
- Usage documentation and bundled honing guidance describe note consumption, projections, root-local history, and shared CLI exit codes.
- Tests cover note text, draft rationales and hone messages that begin with `@`; they are stored literally.
- The release workflow waits up to 15 minutes for the npm registry and the binary upload up to 30 minutes for the GitHub Release.

## [0.5.1] - 2026-10-28

### Changed

- CLI values are literal unless the argument is documented as accepting files. Only spell `--content` (`spell inscribe`, `spell update`, `inscribe_spell`, `update_spell`) reads `@path` files and `@-` stdin, and `@@text` there passes a literal `@text`. Note text, sources, titles, rationales, hone messages, queries and every other flag or positional are no longer read from a file when they start with `@`; pass long input through a final `-` JSON stdin instead. Help marks file-capable flags.

## [0.5.0] - 2026-10-28

### Added

- Weighted multi-term spell search across names, descriptions, and bodies, common suffix stemming, fuzzy metadata matches, and result scores.
- CLI `--root` and `--git-dir`, `GHOSTPAW_GRIMOIRE_GIT_DIR` for CLI/MCP, inspect history short hashes and subjects, and shared legacy Git warnings.
- Synchronous per-repository Git locks, per-root history with conservative copy migration, and scoped commits that preserve unrelated staged work.
- `noteIds`/`note_ids` aliases, positional hone paths, `@-` text stdin, final `-` JSON stdin after a name, and epoch/ISO/date parsing for `--now`.
- Bundled `skill --list`, `skill <guide>`, and `skill --help`, schema-validated tool examples, and a CLI cheat sheet.
- Installer `--target` selection and binary-first installation and MCP documentation, with session-only, `~/.profile`, and pinned-version install lines.

### Changed

- New roots use `<ROOT>/.grimoire-git` rather than the parent directory. Safe legacy history is copied; shared or uncertain repositories stay in place with a warning.
- Write tool results are compact by default; `verbose: true` includes full spell content. `review index --format prompt` returns only the formatted block in data.
- No-change hone and identical forced inscribe return `no_op`, without empty commits or seal events; hone leaves notes and resonance unchanged.
- Version output identifies the binary name, version, and binary/npm/library execution mode; `--version --short` prints the bare semver and `--version --json` prints `{name, version, variant, target}`. Bare command groups show their subcommands.
- An explicit `--git-dir` that points at a legacy repository already copied into `<ROOT>/.grimoire-git` follows the copy, so explicit and default callers share one history.
- Catalogue dormancy has a 14-day grace period after the first seal; pending notes expire after 90 days and are capped at 50, oldest first. Health fields are documented as honing pressure.
- Empty notes, missing draft evidence, nonexistent note IDs, mismatched frontmatter names, missing hone paths, and unknown rollback refs return recoverable validation or not-found errors.
- Delete, repair, and rollback checkpoint their changes when Git is configured; lifecycle commit failures are surfaced instead of deferred.

### Fixed

- Rank counts distinct commits per spell instead of files touched; rank-zero spells remain visible in search and the index with honing hints.
- Frontmatter parses folded/literal block scalars with chomping and indented scalar continuations, including nested keys; unsupported lines produce validation warnings.
- CLI/MCP contexts carry the resolved Git directory. Every commit uses the configured identity or the Grimoire fallback; sealing errors reach callers.
- SQLite busy timeout is configured before WAL or schema statements, with retry for WAL setup contention.
- Registry search guards enveloped and malformed response shapes; direct skill directories can be adopted.
- Deleting spells purges their events. Tool input validation rejects malformed inputs before side effects, with recovery guidance.
- Tool-count, search, state, installation, and output documentation reflects current behavior.


## [0.4.3] - 2026-10-27

### Security

- Git is invoked without a shell; spell names, chapters and paths are validated and must stay inside the root.
- Repository cloning validates URLs and refs, disables interactive prompts, and restricts external protocols. Staged symbolic links are skipped during adoption.

### Fixed

- Creating, moving, or restoring a spell into an occupied path returns a conflict and preserves existing content.

### Added

- Optional `force` for inscribe, move, and unshelve, including schema-derived `--force` flags, to replace an existing destination.
- Exported `GrimoireConflictError` with tool error code `conflict` and CLI exit status 4.

## [0.4.2] - 2026-10-27

### Fixed

- Flag values that start with dashes, such as a SKILL.md beginning with `---` front matter passed to `--content`, are no longer rejected as a missing value. Only a following `--name` token counts as the next flag.
- The catalogue summary uses singular nouns for a count of one (`1 spell`, `1 orphan cluster`).

## [0.4.1] - 2026-10-27

### Fixed

- Creating a new spell root no longer prints git's `init.defaultBranch` hints to stderr on machines where that setting is unset.

## [0.4.0] - 2026-10-27

### Added

- 22 schema-derived CLI commands: search, review, inspect; spell inscribe, update, hone, shelve, unshelve, move, delete, repair, repair-all, rollback; note drop; draft submit, approve, dismiss; catalogue run; scout adopt, search, check-updates, apply-update.
- Standalone binary builds for linux-x64, linux-arm64, darwin-arm64, darwin-x64 and windows-x64 with SHA256SUMS and build attestations. Binaries are unsigned; macOS uses ad-hoc signatures.
- Checksum-verifying install.sh and install.ps1 refuse mismatches. Release install checks run on ubuntu-24.04, macos-15 and windows-2025 using offline note commands and temporary spell roots and databases.
- Schema-derived help, bash/zsh/fish completions, JSON stdin, file values, global flags and exit codes 0/1/2/3/4/70.
- Optional additive `SurfaceTool.cli` metadata.

### Changed

- CLI and binary entry points share Grimoire context wiring. Legacy forms retain their behavior and MCP metadata stays unchanged. Spell roots use GHOSTPAW_GRIMOIRE_ROOT; initialization may run Git. Remote scouting needs network access.

## [0.3.0] - 2026-10-24

### Added

- MCP stdio server and CLI backed by the existing tool registry.
- Agent Skill documentation, directory manifests, Dockerfile, and MCP Bundle packaging.
- Size, public API, consumer, startup, and ratchet guards.

### Fixed

- Sealing works when git has no user identity configured; spells inscribed on such machines are ranked and found by search again.

## [0.2.15] - 2026-10-24

### Added

- Contributor and usage guidance, including SQLite settings and network tool scope.
- Tests for package tool exports, registry dispatch, demo health and indexing, and registry requests with fake responses.
- CI check for zero runtime dependencies.

### Fixed

- Export updateSpellTool through the package tools namespace.
- Include update_spell in the tool list in the integration guide.

## [0.2.14] - 2026-04-06

### Fixed

- Publish releases using GitHub OIDC trusted publishing and correct the release workflow configuration.

## [0.2.13] - 2026-03-31

### Changed

- Fold note distillation into hone_spell with note_ids, replacing distill_note.

## [0.2.12] - 2026-03-31

### Added

- Spell update and note distillation tools.

## [0.2.11] - 2026-03-31

### Added

- Catalogue readiness reporting through the read namespace.

## [0.2.10] - 2026-03-30

### Fixed

- Initialize Git with an empty commit to support history on new repositories.

## [0.2.9] - 2026-03-30

### Fixed

- Respect custom Git directories in spell reads, rendering, and adoption.

## [0.2.8] - 2026-03-30

### Fixed

- Capture Git error output instead of leaking it to stderr.

## [0.2.7] - 2026-03-30

### Fixed

- Respect custom Git directories when inscribing spells.

## [0.2.6] - 2026-03-30

### Fixed

- Isolate test roots from parent Git directories.

## [0.2.5] - 2026-03-30

### Fixed

- Respect custom Git directories when building indexes.

## [0.2.4] - 2026-03-30

### Added

- Content rendering context IDs for correlated resonance tracking.

## [0.2.3] - 2026-03-30

### Fixed

- Flatten discriminated tool input schemas for compatibility.

## [0.2.2] - 2026-03-30

### Fixed

- Add object types to union tool input schemas for compatibility.

## [0.2.1] - 2026-03-28

### Added

- Package README and discovery metadata.

## [0.2.0] - 2026-03-27

### Added

- Initial procedural knowledge library, tool facade, documentation, and browser demo. Early setup and demo improvements are grouped here.

[Unreleased]: https://github.com/GhostPawJS/grimoire/compare/v0.7.4...HEAD
[0.7.4]: https://github.com/GhostPawJS/grimoire/compare/v0.7.3...v0.7.4
[0.7.3]: https://github.com/GhostPawJS/grimoire/compare/v0.7.2...v0.7.3
[0.7.2]: https://github.com/GhostPawJS/grimoire/compare/v0.7.1...v0.7.2
[0.7.1]: https://github.com/GhostPawJS/grimoire/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/GhostPawJS/grimoire/compare/v0.6.1...v0.7.0
[0.6.0]: https://github.com/GhostPawJS/grimoire/compare/v0.5.1...v0.6.0
[0.5.1]: https://github.com/GhostPawJS/grimoire/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/GhostPawJS/grimoire/compare/v0.4.3...v0.5.0
[0.4.3]: https://github.com/GhostPawJS/grimoire/compare/v0.4.2...v0.4.3
[0.4.2]: https://github.com/GhostPawJS/grimoire/compare/v0.4.1...v0.4.2
[0.4.1]: https://github.com/GhostPawJS/grimoire/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/GhostPawJS/grimoire/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/GhostPawJS/grimoire/compare/v0.2.15...v0.3.0
[0.2.15]: https://github.com/GhostPawJS/grimoire/compare/v0.2.14...v0.2.15
[0.2.1]: https://github.com/GhostPawJS/grimoire/compare/v0.2.0...v0.2.1
[0.2.2]: https://github.com/GhostPawJS/grimoire/compare/v0.2.1...v0.2.2
[0.2.3]: https://github.com/GhostPawJS/grimoire/compare/v0.2.2...v0.2.3
[0.2.4]: https://github.com/GhostPawJS/grimoire/compare/v0.2.3...v0.2.4
[0.2.5]: https://github.com/GhostPawJS/grimoire/compare/v0.2.4...v0.2.5
[0.2.6]: https://github.com/GhostPawJS/grimoire/compare/v0.2.5...v0.2.6
[0.2.7]: https://github.com/GhostPawJS/grimoire/compare/v0.2.6...v0.2.7
[0.2.8]: https://github.com/GhostPawJS/grimoire/compare/v0.2.7...v0.2.8
[0.2.9]: https://github.com/GhostPawJS/grimoire/compare/v0.2.8...v0.2.9
[0.2.10]: https://github.com/GhostPawJS/grimoire/compare/v0.2.9...v0.2.10
[0.2.11]: https://github.com/GhostPawJS/grimoire/compare/v0.2.10...v0.2.11
[0.2.12]: https://github.com/GhostPawJS/grimoire/compare/v0.2.11...v0.2.12
[0.2.13]: https://github.com/GhostPawJS/grimoire/compare/v0.2.12...v0.2.13
[0.2.14]: https://github.com/GhostPawJS/grimoire/compare/v0.2.13...v0.2.14
[0.2.0]: https://github.com/GhostPawJS/grimoire/releases/tag/v0.2.0
