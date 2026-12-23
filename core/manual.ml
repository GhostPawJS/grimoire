(** Prose for the generated agent skill ([SKILL.md]). *)

let instructions =
  {js|Grimoire manages local procedural knowledge as spells, notes, and drafts. Search before creating a spell. Inspect before updating, then hone to seal revisions. Preserve provenance and use scouting only when external acquisition is intended.|js}

let name = "grimoire"

let description =
  {js|Store, search, and maintain procedural knowledge as local spells with notes and revision history. Use when maintaining procedures or capturing practical knowledge.|js}

let license = "MIT"
let compatibility = {js|Release binary needs no runtime installation. MCP stdio or ghostpaw-grimoire CLI.|js}

let about =
  instructions
  ^ {js|

## Running inside sandboxed agent harnesses

Inside a Codex CLI `--sandbox workspace-write` session, the database and its
parent directory must be inside a writable root, including SQLite's `-wal` and
`-shm` side files. A default DB under `~/.ghostpaw` outside those roots can fail
with `SQLITE_CANTOPEN` or `EPERM` (often exit 70; directory creation failures
may exit 2), even when normal shell permissions allow access. Put the DB inside the workspace with `--db ./state/grimoire.db`,
or set `GHOSTPAW_GRIMOIRE_DB="$PWD/state/grimoire.db"` for CLI/MCP use.

To use an external DB directory, add it when starting the OpenAI Codex CLI
(replace `<dir-with-db>` with its absolute path):

```sh
codex exec --sandbox workspace-write --add-dir <dir-with-db> "Run the GhostPaw CLI"
```

Alternatively, set `sandbox_workspace_write.writable_roots` in
`~/.codex/config.toml` before starting the session:

```toml
[sandbox_workspace_write]
writable_roots = ["/absolute/dir-with-db"]
```

The spell root and Git directory must also be inside writable roots. Select
`--root ./state/spells` (or `GHOSTPAW_GRIMOIRE_ROOT`) as well as `--db`;
`--db` alone does not relocate the spell root. Git defaults to
`<root>/.grimoire-git`; keep it there or select a writable directory with
`--git-dir ./state/spell-history` / `GHOSTPAW_GRIMOIRE_GIT_DIR`. Add each
external directory with another `--add-dir` or writable_roots entry. Avoid a
protected workspace `.git` directory; use the dedicated spell history directory.
|js}

let installation =
  {js|## Install

Install the release binary; the installer verifies SHA256SUMS. Add ~/.local/bin to PATH.

```sh
curl -fsSL https://raw.githubusercontent.com/GhostPawJS/grimoire/main/install.sh | sh
export PATH="$HOME/.local/bin:$PATH"
```

On Windows, use install.ps1 from the same repository; it also verifies SHA256SUMS.|js}

let cheat_sheet =
  {js|## CLI cheat sheet

Default DB opens print "using default db <absolute path>" on stderr; suppress with -q/--quiet or GHOSTPAW_QUIET=1.
GHOSTPAW_GRIMOIRE_REQUIRE_EXPLICIT=1 refuses default DB opens and bare spell hone (exit 2, no writes). Set --db or GHOSTPAW_GRIMOIRE_DB; --root/--git-dir and GHOSTPAW_GRIMOIRE_ROOT/GHOSTPAW_GRIMOIRE_GIT_DIR select spell storage separately.
Hone paths or --all (every pending edit). Bare hone warns and lists paths; bare hone will require --all in a future minor. --all with paths exits 2. --paths and --note-ids/--note_ids are accepted.
State: DB = --db / GHOSTPAW_GRIMOIRE_DB / ~/.ghostpaw/grimoire.db; root = --root / GHOSTPAW_GRIMOIRE_ROOT / <DB parent>/grimoire when GHOSTPAW_GRIMOIRE_DB names a file / ~/.ghostpaw/grimoire.
Git history lives at <ROOT>/.grimoire-git; precedence: --git-dir / GHOSTPAW_GRIMOIRE_GIT_DIR / <ROOT>/.grimoire-git. Empty env values are unset; :memory: does not select a filesystem root. --db overrides the DB file only, not the environment-derived root.
A spell is <chapter>/<name>/SKILL.md with optional scripts/, references/, and assets/. Copy the folder to export it.
Rank counts distinct commits per spell: Uncheckpointed 0, Apprentice 1–2, Journeyman 3–5, Expert 6–9, Master 10+.
Search uses multiple terms across names, descriptions, and bodies with stemming and fuzzy metadata matching.
Inscribe conflicts when the destination exists; --force replaces it. Identical content and no-change hone return no_op.
Hone accepts positional paths and --paths. Both --note-ids and --note_ids work for hone and draft submit.
Inspect shows rollback hashes in history. Updates require hone to checkpoint changes.
Spell --content accepts @file, @- for stdin and @@ for a literal leading @; every other value is literal. A final - reads JSON stdin (including spell inscribe <name> -).
--now accepts epoch milliseconds, ISO 8601 date-time, and YYYY-MM-DD. Inspect history and catalogue dates are ISO.
Write results are compact; --verbose includes full spell content. review index --format prompt returns only the formatted block in data.
Output: --json, --compact. Quiet mode preserves results and errors. Exit codes: 0 success/no_op, 1 tool error, 2 usage, 3 not found/clarification, 4 conflict, 70 internal error.
Catalogue health fields measure honing pressure; recently sealed spells may score zero. Dormancy has a 14-day grace period after the first seal.

```sh
ghostpaw-grimoire search 'post image VPS'
ghostpaw-grimoire search 'set up a recurring reminder'
ghostpaw-grimoire review index
ghostpaw-grimoire review index --format prompt
ghostpaw-grimoire inspect ops/verify-release
ghostpaw-grimoire spell inscribe verify-release --content @SKILL.md --chapter ops
ghostpaw-grimoire spell inscribe verify-release --force --content @SKILL.md --chapter ops
ghostpaw-grimoire spell inscribe verify-release -
ghostpaw-grimoire spell update ops/verify-release --content @-
ghostpaw-grimoire spell hone ops/verify-release --message 'Add recovery' --note-ids 3
ghostpaw-grimoire spell hone --paths ops/verify-release --note_ids 3
ghostpaw-grimoire note drop 'Checksum mismatch' --source failure --domain ops
ghostpaw-grimoire review notes
ghostpaw-grimoire catalogue run --now 2026-10-28
ghostpaw-grimoire draft submit 'Release checks' --rationale 'Capture evidence' --note-ids 3 --chapter ops
ghostpaw-grimoire draft approve 1
ghostpaw-grimoire spell shelve ops/verify-release
ghostpaw-grimoire spell unshelve ops/verify-release
ghostpaw-grimoire spell move ops/verify-release ops/verify-checksum
ghostpaw-grimoire spell rollback ops/verify-release deadbeef
ghostpaw-grimoire spell repair ops/verify-release
ghostpaw-grimoire spell repair-all
ghostpaw-grimoire spell delete ops/verify-release
ghostpaw-grimoire scout adopt ./skills --chapter imported
ghostpaw-grimoire skill --list
ghostpaw-grimoire skill search-and-retrieve-spells
ghostpaw-grimoire tools
ghostpaw-grimoire describe hone_spell
```|js}

let principles = [ {js|Search before writing. Preserve provenance. Seal changes after review.|js} ]
