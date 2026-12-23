(** The single JSON shape of every record, shared by the CLI, the MCP server and the npm package.
    Field order is part of the published contract. *)

let int = Json.int
let num = Json.number
let text = Json.text
let bool = Json.boolean
let texts = Json.list Json.text
let nullable encode = function Some value -> encode value | None -> Json.null
let optional name encode = function Some value -> [ (name, encode value) ] | None -> []

(** An object spread over another one: known fields keep their place, new ones follow. *)
let merge fields more = List.fold_left (fun fields (name, value) -> Json.assign fields name value) fields more

(* {1 Spells} *)

let frontmatter_fields (f : Skill_md.frontmatter) =
  [ ("name", text f.name); ("description", text f.description) ]
  @ optional "license" text f.license
  @ optional "compatibility" text f.compatibility
  @ optional "allowedTools" text f.allowed_tools
  @ optional "disableModelInvocation" bool f.disable_model_invocation
  @ optional "metadata" Json.dictionary f.metadata

let frontmatter f = Json.record (frontmatter_fields f)
let tier rank = text (Tier.name (Tier.of_rank rank))

let spell (s : Spell.t) =
  Json.record
    [
      ("name", text s.place.name);
      ("chapter", text s.place.chapter);
      ("path", text s.place.path);
      ("absolutePath", text s.folder);
      ("skillMdPath", text (Paths.join s.folder "SKILL.md"));
      ("description", text s.frontmatter.description);
      ("body", text s.body);
      ("bodyLines", int s.body_lines);
      ("rank", int s.rank);
      ("tier", tier s.rank);
      ( "files",
        Json.record
          [
            ("scripts", texts s.files.scripts);
            ("references", texts s.files.references);
            ("assets", texts s.files.assets);
          ] );
      ("frontmatter", frontmatter s.frontmatter);
    ]

let rendered (r : Spell.rendered) =
  Json.record
    ([ ("body", text r.text); ("tier", tier r.rank); ("rank", int r.rank) ]
    @ optional "allowedTools" text r.tools
    @ optional "compiledSummary" text r.summary)

let tier_info rank =
  Json.record [ ("tier", tier rank); ("rank", int rank); ("sealsToNextTier", int (Tier.seals_to_next rank)) ]

let duplicate (d : Keeper.duplicate) =
  Json.record [ ("existingPath", text d.existing); ("similarity", num d.similarity) ]

let entry_fields (e : Spell_index.entry) =
  [
    ("path", text e.place.path);
    ("chapter", text e.place.chapter);
    ("name", text e.place.name);
    ("tier", tier e.rank);
    ("rank", int e.rank);
    ("description", text e.description);
  ]

let entry e = Json.record (entry_fields e)
let hit (e, score) = Json.record (entry_fields e @ [ ("score", num score) ])

let issue (i : Validation.issue) =
  Json.record
    [
      ("severity", text (match i.severity with Error -> "error" | Warning -> "warning"));
      ("code", text i.code);
      ("message", text i.message);
    ]

let validation (path, issues) =
  Json.record
    [
      ("path", text path);
      ("valid", bool (Validation.is_valid issues));
      ("issues", Json.list issue issues);
    ]

let repair_fields (path, fixes) =
  [
    ("path", text path);
    ( "fixes",
      Json.list
        (fun (fix : Repair.fix) -> Json.record [ ("code", text fix.code); ("description", text fix.description) ])
        fixes );
  ]

let repair fixed = Json.record (repair_fields fixed)

(* {1 History} *)

let short hash = Text.first 8 hash

let commit (c : History.entry) =
  Json.record
    [
      ("hash", text c.hash);
      ("shortHash", text (short c.hash));
      ("subject", text c.subject);
      ("message", text c.subject);
      ("date", text c.date);
      ("files", texts c.files);
    ]

let ranks list = Json.dictionary (List.map (fun (path, rank) -> (path, int rank)) list)
let all_ranks table = ranks (List.map (fun path -> (path, History.rank table path)) (Tbl.keys table))

let sealed (s : Seal.t) =
  Json.record [ ("commitHash", text s.commit); ("sealedPaths", texts s.paths); ("ranks", ranks s.ranks) ]

let status_name = function Seal.Created -> "created" | Modified -> "modified" | Deleted -> "deleted"

let changes (path, files) =
  Json.record
    [
      ("spellPath", text path);
      ( "changes",
        Json.list
          (fun (status, file) -> Json.record [ ("status", text (status_name status)); ("filePath", text file) ])
          files );
    ]

(* {1 Events, notes and drafts} *)

let event (e : Events.t) =
  Json.record
    [
      ("id", int e.id);
      ("spell", text e.spell);
      ("event", text e.event);
      ("contextId", nullable text e.context);
      ("ts", num e.time);
    ]

let resonance_fields (r : Events.resonance) =
  [
    ("color", text (Events.color r.weight));
    ("weightedReads", num r.weight);
    ("readCount", int r.reads);
    ("lastSealTs", nullable num r.last_seal);
  ]

let resonance r = Json.record (resonance_fields r)
let all_resonance list = Json.dictionary (List.map (fun (path, value) -> (path, resonance value)) list)

let note (n : Notes.t) =
  Json.record
    [
      ("id", int n.id);
      ("source", text n.source);
      ("sourceId", nullable text n.source_id);
      ("content", text n.content);
      ("domain", nullable text n.domain);
      ("status", text n.status);
      ("distilledBy", nullable text n.distilled_by);
      ("createdAt", num n.created);
    ]

let note_count (c : Notes.count) =
  Json.record [ ("source", text c.source); ("domain", nullable text c.domain); ("count", int c.count) ]

let draft (d : Drafts.t) =
  Json.record
    [
      ("id", int d.id);
      ("title", text d.title);
      ("rationale", text d.rationale);
      ("noteIds", d.notes);
      ("chapter", text d.chapter);
      ("status", text d.status);
      ("createdAt", num d.created);
    ]

(* {1 Health} *)

let snapshot ?(warnings = []) (id, (s : Health.snapshot)) =
  Json.record
    ((if warnings = [] then [] else [ ("warnings", Json.list Fun.id warnings) ])
    @ [
        ("id", int id);
        ("computedAt", text s.computed_at);
        ("totalSpells", int s.spells);
        ("chapterDistribution", s.chapters);
        ("rankDistribution", s.ranks);
        ("staleSpells", s.stale);
        ("dormantSpells", s.dormant);
        ("oversizedSpells", s.oversized);
        ("pendingNotes", int s.pending_notes);
        ("notesRouted", int s.routed_notes);
        ("orphanClusters", s.clusters);
        ("draftsQueued", int s.drafts);
        ("chapterBalance", s.balance);
        ("spellHealth", s.health);
        ("sealVelocity", s.velocity);
      ])

let readiness (r : Health.readiness) =
  Json.record
    [
      ("ready", bool r.ready);
      ("reason", text r.reason);
      ("lastCatalogueAt", nullable text r.last);
      ("newNotesSince", int r.notes);
      ("newEventsSince", int r.events);
    ]

(* {1 Provenance, scouting and registries} *)

let provenance (p : Provenance.t) =
  Json.record
    [
      ("spellPath", text p.spell);
      ("sourceType", text p.source.kind);
      ("sourceUrl", nullable text p.source.url);
      ("sourceRepo", nullable text p.source.repo);
      ("sourcePath", nullable text p.source.path);
      ("sourceCommit", nullable text p.source.commit);
      ("sourceVersion", nullable text p.source.version);
      ("importedAt", text p.imported);
      ("updatedAt", nullable text p.updated);
    ]

let skill (s : Scouting.skill) =
  Json.record
    [
      ("name", text s.name);
      ("description", text s.description);
      ("localPath", text s.folder);
      ("repoPath", text s.inner_path);
      ("valid", bool (Skill_md.is_valid s.report));
      ("errors", texts s.report.errors);
      ("warnings", texts s.report.warnings);
    ]

let adoption (a : Scouting.adoption) =
  Json.record
    ([ ("spell", spell a.spell); ("warnings", Json.list duplicate a.warnings) ]
    @ optional "provenance" provenance a.provenance)

let refusal (r : Scouting.refusal) =
  Json.record
    ([ ("path", text r.folder); ("error", text r.error) ]
    @ if r.is_seal then [ ("code", text "seal_failed") ] else [])

let update_check (c : Scouting.check) =
  Json.record
    ([ ("spellPath", text c.provenance.spell); ("provenance", provenance c.provenance) ]
    @ optional "latestCommit" Fun.id c.latest
    @ [ ("hasLocalEvolution", bool (c.rank > 1)); ("localRank", int c.rank) ])

let reconciliation path (r : Scouting.reconciliation) =
  Json.record
    [
      ("spellPath", text path);
      ("originalContent", text r.original);
      ("currentContent", text r.current);
      ("upstreamContent", text r.upstream);
      ("localRank", int r.rank);
      ("sealHistory", Json.list commit r.history);
    ]

let registry_result (r : Registry.result) =
  let path = optional "sourcePath" text r.path in
  let named =
    [
      ("source", text (Registry.source_name r.source));
      ("slug", text r.slug);
      ("name", text r.name);
      ("description", text r.description);
      ("sourceRepo", text r.repo);
    ]
  in
  Json.record
    (match r.source with
    | Agentskillhub -> named @ (("fetchUrl", text r.url) :: optional "adoptionCount" Fun.id r.adoptions) @ path
    | Github -> named @ path @ [ ("fetchUrl", text r.url) ])

let registry_entry (k : Registry.known) =
  let e = k.entry in
  Json.record
    [
      ("id", int k.id);
      ("source", text e.source);
      ("slug", text e.slug);
      ("name", text e.name);
      ("description", nullable text e.description);
      ("adoptionCount", nullable num e.adoptions);
      ("sourceRepo", nullable text e.repo);
      ("sourcePath", nullable text e.path);
      ("fetchUrl", nullable text e.url);
      ("lastSeen", text k.last_seen);
    ]

(* {1 Inputs} *)

(** [None] for absent, undefined and null fields. *)
let field json name decode =
  let value = Json.get json name in
  if Json.is_nullish value then None else Some (decode value)

let text_field json name = field json name Json.to_text
let number_field json name = field json name Json.to_number
let flag_field json name = field json name Json.is_truthy
let texts_field json name = field json name (fun value -> List.map Json.to_text (Json.items value))
