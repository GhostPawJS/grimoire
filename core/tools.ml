(** The eleven tools: contract, metadata and handlers. *)

module S = Json_schema
open Tool

type context = {
  repository : Git.context;
  db : Db.t option;
  has_own_git_dir : bool;  (** the user named the Git directory, instead of having it found *)
}

type run =
  | At_once of (context -> Json.t -> Tool.t)
  | With_network of (context -> Json.t -> Tool.t Task.t)

type t = {
  name : string;
  description : string;
  when_to_use : string;
  when_not_to_use : string;
  read_only : bool;
  targets : string list;
  input_descriptions : (string * string) list;
  output_description : string;
  schema : S.t;
  run : run;
}

let side_effects tool = if tool.read_only then "none" else "writes_state"

(* {1 Shared} *)

let get = Json.get

(** A text of the input, empty if it is absent. *)
let to_text input name =
  let value = get input name in
  if Json.is_text value then Json.to_text value else ""

let is_set input name = Option.value (Codec.flag_field input name) ~default:false
let count_of count noun = string_of_int count ^ " " ^ noun ^ if count = 1 then "" else "s"
let found ?plural count noun =
  "Found " ^ string_of_int count ^ " "
  ^ (if count = 1 then noun else Option.value plural ~default:(noun ^ "s"))
  ^ "."

let missing_database summary recovery =
  failure ~kind:"system" ~code:"system_error" summary "No database connection available." ?recovery

let strict = S.boolean "Reject invalid YAML and unknown frontmatter."
let limit_schema = S.integer "Maximum results to return"

(* The first [limit] items, if the input has one. *)
let limited input items =
  match Codec.number_field input "limit" with Some limit -> Slice.first (Slice.whole limit) items | None -> items

(* Notes under both names of the field, each once. *)
let note_ids input first second =
  let seen = Tbl.create () in
  List.iter (fun id -> Tbl.set seen (Json.to_number id) ()) (Json.items (get input first) @ Json.items (get input second));
  Tbl.keys seen

(* Tells of a history beside the root that belongs to something else. *)
let shared_git_warning context =
  let { Git.root; git_dir } = context.repository in
  if context.has_own_git_dir then []
  else
    let destination = Paths.resolve root Git_dir.name in
    let legacy = Paths.resolve root ("../" ^ Git_dir.name) in
    let is_migrated () =
      let marker = Paths.join legacy "MIGRATED_TO" in
      Files.exists marker && Text.trim (Files.read_text marker) = destination
    in
    let is_ours = match git_dir with Some dir -> Paths.absolute dir = destination | None -> true in
    if is_ours && Files.exists legacy && Git_dir.resolve root None = destination && not (is_migrated ()) then
      [
        {
          code = "shared_git_dir";
          text =
            "Ignored parent Git history that does not belong to this root; using the root-local repository.";
        };
      ]
    else []

let history ?path context = History.entries_of ?path context.repository
let latest_hash = function (entry : History.entry) :: _ -> Some entry.hash | [] -> None
let latest_short entries = match latest_hash entries with Some hash -> Codec.short hash | None -> ""

(* What every write answers about a spell. *)
let write_data context ~verbose path =
  let spell = Spell.get context.repository path in
  [
    ("path", Json.text path);
    ("chapter", Json.text spell.place.chapter);
    ("name", Json.text spell.place.name);
    ("rank", Json.int spell.rank);
    ("tier", Codec.tier spell.rank);
    ("commit", Json.text (latest_short (history context ~path)));
    ("warnings", Codec.texts []);
  ]
  @ if verbose then [ ("spell", Codec.spell spell) ] else []

let error_messages issues =
  Text.concat "; "
    (List.filter_map
       (fun (issue : Validation.issue) -> if issue.severity = Error then Some issue.message else None)
       issues)

(* {1 search_grimoire} *)

let search_grimoire =
  let run context input =
    let query = to_text input "query" in
    let entries = Spell_index.build ?chapters:(Codec.texts_field input "chapters") context.repository in
    let hits = Spell_index.search entries query in
    let count = List.length hits in
    let unsealed =
      List.filter_map
        (fun ((entry : Spell_index.entry), _) -> if entry.rank = 0 then Some entry.place.path else None)
        hits
    in
    let next =
      if hits = [] then [ review_next "chapters" ]
      else
        List.map
          (fun ((entry : Spell_index.entry), _) -> inspect_next entry.place.path ~name:entry.place.name)
          (Slice.take 3 hits)
    in
    success (found count "spell")
      [ ("results", Json.list Codec.hit hits); ("count", Json.int count) ]
      ~entities:(List.map (fun (entry, _) -> ref_of_entry entry) (Slice.take 10 hits))
      ~next:(if unsealed = [] then next else hone_next unsealed :: next)
      ~warnings:
        (if hits = [] then [ { code = "empty_result"; text = "No spells matched query \"" ^ query ^ "\"." } ] else [])
  in
  {
    name = "search_grimoire";
    description = "Search spell names, descriptions, and bodies.";
    when_to_use = "Find spells by topic or partial name.";
    when_not_to_use = "Inspect known paths with inspect_grimoire_item.";
    read_only = true;
    targets = [ "spell" ];
    input_descriptions =
      [
        ("query", "Terms with stemming and fuzzy name/description matching.");
        ("chapters", "Optional list of chapters to restrict the search to.");
      ];
    output_description = "Matching spell metadata.";
    schema =
      S.object_
        [
          ("query", S.string "Search query");
          ("chapters", S.array (S.string "Chapter name") ~description:"Chapters to filter by");
        ]
        ~required:[ "query" ];
    run = At_once run;
  }

(* {1 review_grimoire} *)

let views =
  [ "check"; "chapters"; "health"; "resonance"; "notes"; "drafts"; "validation"; "provenance"; "index" ]

let review_chapters context =
  let chapters = Spell.chapters context.repository.root and spells = Spell.list context.repository.root in
  let count chapter =
    List.length (List.filter (fun (spell : Spell.t) -> spell.place.chapter = chapter) spells)
  in
  let total = List.length spells in
  success
    ("Found " ^ count_of (List.length chapters) "chapter" ^ " with " ^ count_of total "spell" ^ ".")
    [
      ("chapters", Json.dictionary (List.map (fun chapter -> (chapter, Json.int (count chapter))) chapters));
      ("totalSpells", Json.int total);
    ]
    ~entities:(List.map ref_of_spell (Slice.take 10 spells))
    ~next:[ review_next "index" ]

let review_health db =
  match Health.latest db with
  | None ->
      success "No catalogue data available."
        [ ("snapshot", Json.null) ]
        ~warnings:[ { code = "empty_result"; text = "No catalogue snapshot. Run the catalogue first." } ]
        ~next:[ catalogue_next () ]
  | Some ((_, snapshot) as saved) ->
      success
        ("Catalogue snapshot from " ^ snapshot.computed_at ^ ": " ^ count_of snapshot.spells "spell" ^ ".")
        [ ("snapshot", Codec.snapshot saved) ]
        ~next:[ catalogue_next () ]

let review_resonance db input ~with_health =
  let now = Codec.number_field input "now" in
  let all =
    Events.all_resonance db ~half_life:Defaults.resonance_half_life ~now:(Option.value now ~default:(Clock.now ()))
  in
  if all <> [] then Option.iter Calendar.check now;
  let by_weight (_, (a : Events.resonance)) (_, (b : Events.resonance)) = compare b.weight a.weight in
  let shown = limited input (List.stable_sort by_weight all) in
  let count = List.length all in
  let snapshot = if with_health then [ ("snapshot", Codec.nullable Codec.snapshot (Health.latest db)) ] else [] in
  success
    ("Resonance data for " ^ count_of count "spell" ^ ".")
    ([ ("resonance", Codec.all_resonance shown); ("totalSpells", Json.int count) ] @ snapshot)
    ~entities:(List.map (fun (path, _) -> spell_ref path) (Slice.take 10 shown))
    ~next:(List.map (fun (path, _) -> inspect_next path) (Slice.take 1 shown))

let review_notes db input =
  let notes = Notes.pending db and counts = Notes.counts db in
  let shown = limited input notes and count = List.length notes in
  success
    (count_of count "pending note" ^ " across " ^ count_of (List.length counts) "source" ^ ".")
    [
      ("notes", Json.list Codec.note shown);
      ("pendingCount", Json.int count);
      ("countsBySource", Json.list Codec.note_count counts);
    ]
    ~entities:(List.map ref_of_note (Slice.take 10 shown))
    ~next:[ review_next "drafts" ]

let review_drafts db input =
  let drafts = Drafts.pending db in
  let shown = limited input drafts and count = List.length drafts in
  success
    (count_of count "pending draft" ^ ".")
    [ ("drafts", Json.list Codec.draft shown); ("totalDrafts", Json.int count) ]
    ~entities:(List.map ref_of_draft (Slice.take 10 shown))

let review_validation context input =
  let strict = is_set input "strict" in
  let results = Validation.all ~strict context.repository.root in
  let invalid = List.filter (fun (_, issues) -> not (Validation.is_valid issues)) results in
  if strict && invalid <> [] then
    Safe_path.invalid
      (Text.concat "; " (List.map (fun (path, issues) -> path ^ ": " ^ error_messages issues) invalid));
  let count = List.length invalid in
  success
    ("Validated " ^ count_of (List.length results) "spell" ^ "; " ^ string_of_int count ^ " with issues.")
    [ ("results", Json.list Codec.validation (limited input results)); ("invalidCount", Json.int count) ]
    ~entities:(List.map (fun (path, _) -> spell_ref path) (Slice.take 10 invalid))
    ~next:(List.map (fun (path, _) -> manage_next "repair" ~path) (Slice.take 1 invalid))

let review_provenance db input =
  let records = Provenance.all db in
  let shown = limited input records and count = List.length records in
  success (found count "provenance record")
    [ ("provenance", Json.list Codec.provenance shown); ("totalRecords", Json.int count) ]
    ~entities:(List.map ref_of_provenance (Slice.take 10 shown))
    ~next:(List.map (fun (record : Provenance.t) -> inspect_next record.spell) (Slice.take 1 shown))

let review_index context input =
  let entries = Spell_index.build context.repository in
  let shown = limited input entries and count = List.length entries in
  let formatted = ("formatted", Json.text (Spell_index.print (List.map Spell_index.summary entries))) in
  let unsealed =
    List.filter_map
      (fun (entry : Spell_index.entry) -> if entry.rank = 0 then Some entry.place.path else None)
      entries
  in
  success
    ("Grimoire index with " ^ count_of count "spell" ^ ".")
    (if to_text input "format" = "prompt" then [ formatted ]
     else [ ("entries", Json.list Codec.entry shown); formatted; ("totalEntries", Json.int count) ])
    ~entities:(List.map ref_of_entry (Slice.take 10 shown))
    ~next:
      ((if unsealed = [] then [] else [ hone_next unsealed ])
      @ List.map
          (fun (entry : Spell_index.entry) -> inspect_next entry.place.path ~name:entry.place.name)
          (Slice.take 1 shown))

let review_grimoire =
  let run context input =
    let view = to_text input "view" in
    let shared = if view = "check" then [] else shared_git_warning context in
    let with_db review =
      match context.db with
      | Some db -> review db
      | None ->
          failure ~kind:"system" ~code:"invalid_state"
            ("The \"" ^ view ^ "\" view requires a database.")
            "Database is not available."
            ~warnings:[ { code = "degraded_no_db"; text = "No database configured." } ]
    in
    let result =
      match view with
      | "chapters" -> review_chapters context
      | "health" -> with_db review_health
      | "check" | "resonance" -> with_db (fun db -> review_resonance db input ~with_health:(view = "check"))
      | "notes" -> with_db (fun db -> review_notes db input)
      | "drafts" -> with_db (fun db -> review_drafts db input)
      | "validation" -> review_validation context input
      | "provenance" -> with_db (fun db -> review_provenance db input)
      | _ -> review_index context input
    in
    if is_ok result then { result with warnings = shared @ result.warnings } else result
  in
  {
    name = "review_grimoire";
    description =
      "Review check (resonance and saved catalogue), chapters, health, resonance, notes, drafts, validation, provenance, or index.";
    when_to_use = "Review grimoire state by view.";
    when_not_to_use = "Inspect one spell with inspect_grimoire_item.";
    read_only = true;
    targets = [ "spell"; "note"; "draft"; "provenance" ];
    input_descriptions =
      [
        ("view", "Which dashboard view to display.");
        ("limit", "Maximum number of items to return.");
        ("now", "Timestamp override for time-based calculations.");
      ];
    output_description = "View-specific data snapshot of the grimoire.";
    schema =
      S.object_
        [
          ("strict", strict);
          ("view", S.enum views "Review view");
          ("limit", limit_schema);
          ("now", S.integer "Timestamp override");
          ("format", S.enum [ "prompt" ] "Index output format");
        ]
        ~required:[ "view" ];
    run = At_once run;
  }

(* {1 inspect_grimoire_item} *)

let resonance_with_date (r : Events.resonance) =
  Json.record
    (Codec.resonance_fields r
    @ [ ("lastSealAtIso", Codec.nullable (fun time -> Json.text (Calendar.to_iso time)) r.last_seal) ])

let inspect_grimoire_item =
  let run context input =
    let path = to_text input "path" and db = context.db in
    let spell = Spell.get ?db context.repository path in
    let issues = Validation.spell ~strict:(is_set input "strict") context.repository.root path in
    let is_valid = Validation.is_valid issues in
    if is_set input "strict" && not is_valid then Safe_path.invalid (error_messages issues);
    let resonance =
      Option.map
        (fun db -> Events.resonance db ~half_life:Defaults.resonance_half_life ~now:(Clock.now ()) path)
        db
    in
    let provenance = Option.bind db (fun db -> Provenance.find db path) in
    let dir = Git_dir.of_context context.repository in
    let has_git = Files.exists dir && Git.is_available () in
    let commits = if has_git then History.entries ~path dir else [] in
    let has_git = has_git && (commits <> [] || Git.is_running ()) in
    let warn condition code text = if condition then [ { code; text } ] else [] in
    success
      ("Inspected spell `" ^ path ^ "` (" ^ tier_name spell.rank ^ ", rank " ^ string_of_int spell.rank ^ ").")
      ([
         ("spell", Codec.spell spell);
         ("tierInfo", Codec.tier_info spell.rank);
         ("validation", Codec.validation (path, issues));
       ]
      @ Codec.optional "resonance" resonance_with_date resonance
      @ Codec.optional "provenance" Codec.provenance provenance
      @ if commits = [] then [] else [ ("history", Json.list Codec.commit commits) ])
      ~entities:(ref_of_spell spell :: List.map ref_of_provenance (Option.to_list provenance))
      ~next:
        ((if spell.rank = 0 then [ hone_next [ path ] ] else [])
        @ (if is_valid then [] else [ manage_next "repair" ~path ])
        @ [ review_next "health" ])
      ~warnings:
        (shared_git_warning context
        @ warn (db = None) "degraded_no_db" "Database not available; resonance and provenance data omitted."
        @ warn (not has_git) "degraded_no_git" "Git directory not configured; history omitted.")
  in
  {
    name = "inspect_grimoire_item";
    description = "Inspect spell content, tier, resonance, validation, provenance, and history.";
    when_to_use = "Inspect one spell by path.";
    when_not_to_use = "Use review_grimoire for an overview.";
    read_only = true;
    targets = [ "spell" ];
    input_descriptions = [ ("path", "chapter/name") ];
    output_description = "Spell content, health, provenance, and history.";
    schema = S.object_ [ ("strict", strict); ("path", S.string "Spell path") ] ~required:[ "path" ];
    run = At_once run;
  }

(* {1 inscribe_spell} *)

let inscribe_spell =
  let run context input =
    let name = to_text input "name" and content = to_text input "content" in
    match Skill_md.parse content with
    | Ok { frontmatter; _ } when frontmatter.name <> name ->
        failure ~kind:"protocol" ~code:"invalid_input" "Spell name differs from frontmatter."
          "Frontmatter name must match name."
          ~recovery:"Change name or the frontmatter name so they match."
    | _ ->
        let { Keeper.spell; warnings; no_op } =
          Keeper.inscribe ?db:context.db ~strict:(is_set input "strict") ~force:(is_set input "force")
            ?chapter:(Codec.text_field input "chapter") context.repository ~name content
        in
        let { Spell.path; chapter; name } = spell.place in
        let similar (duplicate : Keeper.duplicate) =
          {
            code = "duplication_detected";
            text =
              "Similar spell exists at \"" ^ duplicate.existing ^ "\" ("
              ^ Num.to_string (Num.round (duplicate.similarity *. 100.))
              ^ "% similar).";
          }
        in
        let told = shared_git_warning context @ List.map similar warnings in
        let data =
          [
            ("path", Json.text path);
            ("chapter", Json.text chapter);
            ("name", Json.text name);
            ("rank", Json.int spell.rank);
            ("tier", Codec.tier spell.rank);
            ("commit", Json.text (latest_short (history context ~path)));
          ]
          @ (if is_set input "verbose" then [ ("spell", Codec.spell spell) ] else [])
          @ [ ("warnings", Json.list Codec.duplicate warnings) ]
        in
        let summary, body =
          if no_op then ("Spell `" ^ path ^ "` is unchanged.", No_op (Json.record data))
          else ("Inscribed spell `" ^ path ^ "`.", Success (Json.record data))
        in
        make summary body
          ~entities:[ ref_of_spell spell ]
          ~next:
            (inspect_next path ~name
            :: (if told = [] then []
                else [ search_next name ~message:"Search for potentially duplicate spells." ]))
          ~warnings:told
  in
  {
    name = "inscribe_spell";
    description = "Create a spell from SKILL.md content (YAML frontmatter and Markdown).";
    when_to_use = "Create a spell.";
    when_not_to_use = "Edit with update_spell, then seal with hone_spell.";
    read_only = false;
    targets = [ "spell" ];
    input_descriptions =
      [
        ("force", "Overwrite the target spell.");
        ("name", "Spell name in kebab-case.");
        ("content", "Full SKILL.md content.");
        ("chapter", "Chapter; defaults to general.");
      ];
    output_description = "Spell metadata and duplication warnings; verbose adds content.";
    schema =
      S.object_
        [
          ("strict", strict);
          ("name", S.segment "Spell name");
          ("content", S.string "Spell body content in markdown");
          ("chapter", S.segment "Chapter name");
          ("verbose", S.boolean "Include full spell.");
          ("force", S.boolean "Overwrite the target spell.");
        ]
        ~required:[ "name"; "content" ];
    run = At_once run;
  }

(* {1 update_spell} *)

(* Replaces text that has to be there exactly once. *)
let replace_once content pair =
  let old = to_text pair "old" in
  let parts = if old = "" then [] else Text.split content old in
  match parts with
  | [ before; after ] -> before ^ to_text pair "with" ^ after
  | _ ->
      let count = if old = "" then Text.measure content + 1 else List.length parts - 1 in
      Safe_path.invalid
        ("--replace text matched " ^ string_of_int count ^ " times" ^ if count > 1 then "; make it unique" else "")

let append_section content section =
  let heading = to_text section "heading" in
  if Text.is_blank heading || Text.contains heading "\n" || Text.contains heading "\r" then
    Safe_path.invalid "Invalid section heading";
  let is_heading line = line = "## " ^ heading || line = "## " ^ heading ^ "\r" in
  if List.exists is_heading (Text.split content "\n") then
    Safe_path.invalid ("Section already exists: " ^ heading);
  Text.trim_end content ^ "\n\n## " ^ heading ^ "\n\n" ^ to_text section "body" ^ "\n"

let update_spell =
  let run context input =
    let path = to_text input "path" and content = Codec.text_field input "content" in
    let replacements = Json.items (get input "replace") and section = get input "appendSection" in
    let has name = not (Json.is_undefined (get input name)) in
    (match content with
    | Some _ when has "replace" || has "appendSection" ->
        Safe_path.invalid "content conflicts with replace or appendSection"
    | None when replacements = [] && not (has "appendSection") ->
        Safe_path.invalid "Provide content, replace, or appendSection"
    | _ -> ());
    let root = context.repository.root in
    Spell.check_exists root path;
    let before = match content with Some content -> content | None -> Spell.content root path in
    let replaced = List.fold_left replace_once before replacements in
    let after = if has "appendSection" then append_section replaced section else replaced in
    Keeper.update ~strict:(is_set input "strict") context.repository path after;
    success
      ("Updated spell `" ^ path ^ "`. Call hone_spell to seal and advance rank.")
      (Codec.merge
         (write_data context ~verbose:(is_set input "verbose") path)
         [ ("commit", Json.text "") ])
      ~next:
        [
          use_tool "hone_spell" "Seal the update to advance spell rank."
            ~input:[ ("paths", Codec.texts [ path ]) ];
          inspect_next path;
        ]
  in
  {
    name = "update_spell";
    description = "Write new content to an existing spell, leaving the change uncommitted.";
    when_to_use = "Edit existing content, then seal with hone_spell.";
    when_not_to_use = "Create with inscribe_spell; checkpoint with hone_spell.";
    read_only = false;
    targets = [ "spell" ];
    input_descriptions =
      [
        ("path", "chapter/name");
        ("content", "Full SKILL.md with YAML frontmatter and Markdown; inspect first.");
      ];
    output_description = "Uncommitted spell metadata; hone_spell seals edits.";
    schema =
      S.object_
        [
          ("strict", strict);
          ("path", S.string "Spell path");
          ("verbose", S.boolean "Include full spell.");
          ("content", S.string "Full SKILL.md");
          ( "replace",
            S.array
              (S.object_
                 [ ("old", S.string "Exact text"); ("with", S.string "Replacement") ]
                 ~required:[ "old"; "with" ]) );
          ( "appendSection",
            S.object_
              [ ("heading", S.string "Heading"); ("body", S.string "Markdown") ]
              ~required:[ "heading"; "body" ] );
        ]
        ~required:[ "path" ];
    run = At_once run;
  }

(* {1 hone_spell} *)

(* Marks notes as worked into a spell; answers those that were, and warnings about the others. *)
let distill db ids path =
  List.partition_map
    (fun id ->
      match Notes.distill db id path with
      | () -> Left id
      | exception error when Fault.is_own error ->
          Right
            {
              code = "invalid_state";
              text =
                "Note #" ^ Num.to_string id ^ " could not be distilled (not found or already distilled).";
            })
    ids

let seal_verbs = [ "inscribe"; "hone"; "move"; "repair"; "delete"; "shelve"; "unshelve"; "rollback" ]

let already_sealed context (sealed : Seal.t) ~distilled ~warnings =
  let last = List.find_opt (fun (entry : History.entry) -> entry.hash = sealed.commit) (history context) in
  let summary =
    match last with
    | None -> "nothing to seal"
    | Some { subject; hash; _ } ->
        let first = List.hd (Text.split subject " ") in
        "already sealed by " ^ (if List.mem first seal_verbs then first else "hone") ^ " " ^ Codec.short hash
  in
  make summary ~warnings
    (No_op
       (Json.record
          [
            ("commitHash", Json.text (match last with Some entry -> entry.hash | None -> ""));
            ("sealedPaths", Codec.texts []);
            ("ranks", Json.record []);
            ("tiers", Json.record []);
            ("distilledNoteIds", Json.list Json.number distilled);
          ]))

let hone_spell =
  let run context input =
    let root = context.repository.root and given = Codec.texts_field input "paths" in
    let ids = note_ids input "note_ids" "noteIds" in
    Option.iter (fun db -> Notes.check_ids db ids) context.db;
    let candidates =
      match given with
      | Some paths -> paths
      | None -> List.map (fun (place : Spell.place) -> place.path) (Spell.discover root)
    in
    let edited = Write_state.direct_edits context.repository candidates in
    let paths = Option.value given ~default:[] in
    let sealed =
      Seal.run ?db:context.db ?message:(Codec.text_field input "message") context.repository paths
    in
    let edit_warnings =
      List.filter_map
        (fun path ->
          if List.mem path edited then
            Some { code = "invalid_state"; text = path ^ ": direct edit detected, not via update" }
          else None)
        sealed.paths
    in
    let distilled, note_warnings =
      match (ids, context.db) with
      | [], _ -> ([], [])
      | _, None ->
          ( [],
            [
              {
                code = "degraded_no_db";
                text = {js|note_ids provided but no database available — notes were not distilled.|js};
              };
            ] )
      | _, Some db ->
          distill db ids (match sealed.paths @ paths with path :: _ -> path | [] -> "")
    in
    let warnings = shared_git_warning context @ edit_warnings @ note_warnings in
    if sealed.paths = [] then already_sealed context sealed ~distilled ~warnings
    else
      let ranked = List.map (fun path -> (path, Option.value (List.assoc_opt path sealed.ranks) ~default:0)) sealed.paths in
      let present, deleted = List.partition (fun path -> Files.exists (Spell.file (Paths.join root path))) sealed.paths in
      let verbose = is_set input "verbose" in
      success
        ("Sealed "
        ^ string_of_int (List.length sealed.paths)
        ^ " spell(s) in commit " ^ Codec.short sealed.commit ^ "."
        ^ (if deleted = [] then "" else " Deleted: " ^ Text.concat ", " deleted ^ ".")
        ^
        if distilled = [] then ""
        else " Distilled " ^ string_of_int (List.length distilled) ^ " note(s).")
        [
          ("spells", Json.list (fun path -> Json.record (write_data context ~verbose path)) present);
          ("commitHash", Json.text sealed.commit);
          ("sealedPaths", Codec.texts sealed.paths);
          ("ranks", Codec.ranks sealed.ranks);
          ("tiers", Json.dictionary (List.map (fun (path, rank) -> (path, Codec.tier_info rank)) ranked));
          ("distilledNoteIds", Json.list Json.number distilled);
        ]
        ~entities:(List.map (fun (path, rank) -> spell_ref path ~tier:(tier_name rank)) ranked)
        ~next:
          (List.filter_map
             (fun (path, rank) -> if Tier.seals_to_next rank <= 1 then Some (inspect_next path) else None)
             ranked
          @ [ review_next "health" ])
        ~warnings
  in
  {
    name = "hone_spell";
    description = "Seal pending spell changes into a git commit, advancing spell ranks.";
    when_to_use = "Checkpoint edits from update_spell; note_ids records absorbed notes.";
    when_not_to_use = "No edits or absorbed notes.";
    read_only = false;
    targets = [ "spell" ];
    input_descriptions =
      [
        ("paths", "Spell paths; omitted seals all pending changes.");
        ("message", "Commit message.");
        ("note_ids", "IDs of notes absorbed into this seal.");
      ];
    output_description = "Commit, sealed paths, ranks, tiers, and distilled note IDs.";
    schema =
      S.object_
        [
          ("paths", S.array (S.string "Spell path") ~description:"Spell paths to seal");
          ("verbose", S.boolean "Include full spells.");
          ("message", S.string "Commit message");
          ("note_ids", S.array (S.integer "Note ID") ~description:"Note IDs to distill after sealing");
          ("noteIds", S.array (S.integer "Note ID") ~description:"Alias of note_ids");
        ]
        ~required:[];
    run = At_once run;
  }

(* {1 manage_spell} *)

let manage_spell =
  let run context input =
    let path = to_text input "path" and force = is_set input "force" in
    let { repository; db; _ } = context in
    let describe path =
      if path = "" then None
      else match write_data context ~verbose:(is_set input "verbose") path with
      | data -> Some data
      | exception error when Fault.is_own error -> None
    in
    (* What is known of a spell before it is deleted or shelved. *)
    let before = describe path in
    let answer summary ?(subject = path) ?entities ?next data =
      let known = match describe subject with None -> before | known -> known in
      if subject <> "" then ignore (Safe_path.spell repository.root subject);
      let commit = latest_short (history context ~path:subject) in
      success summary ?entities ?next
        (Codec.merge (Option.value known ~default:[]) (data @ [ ("commit", Json.text commit) ]))
    in
    let action = to_text input "action" in
    let act fields = ("action", Json.text action) :: fields in
    let done_ verb = verb ^ " spell `" ^ path ^ "`." in
    match action with
    | "shelve" ->
        let shelved = Keeper.shelve ?db repository path in
        answer (done_ "Shelved")
          (act [ ("shelvedPath", Json.text shelved) ])
          ~entities:[ spell_ref shelved ]
          ~next:[ review_next "chapters" ]
    | "unshelve" ->
        let restored = Keeper.unshelve ?db ~force repository path in
        answer (done_ "Unshelved") ~subject:restored
          (act [ ("restoredPath", Json.text restored) ])
          ~entities:[ spell_ref restored ]
          ~next:[ inspect_next restored ]
    | "move" ->
        let target = to_text input "target" in
        Keeper.move ?db ~force repository path target;
        answer (done_ "Moved") ~subject:target
          (act [ ("from", Json.text path); ("to", Json.text target) ])
          ~entities:[ spell_ref target ]
          ~next:[ inspect_next target ]
    | "delete" ->
        Keeper.delete ?db repository path;
        answer (done_ "Deleted")
          (act [ ("path", Json.text path) ])
          ~next:[ search_next path ~message:"Search for remaining spells." ]
    | "repair" ->
        let fixes = Repair.one repository path in
        answer
          (if fixes = [] then "Spell `" ^ path ^ "` needs no repairs."
           else "Repaired spell `" ^ path ^ "` with " ^ string_of_int (List.length fixes) ^ " fix(es).")
          (act (Codec.repair_fields (path, fixes)))
          ~entities:[ spell_ref path ]
          ~next:[ inspect_next path ]
    | "repair_all" ->
        let results = Repair.all repository in
        let fixed = List.filter (fun (_, fixes) -> fixes <> []) results in
        let spell (path, _) = Json.record (Option.value (describe path) ~default:[ ("path", Json.text path) ]) in
        answer
          (if fixed = [] then {js|All spells are healthy — no repairs needed.|js}
           else "Repaired " ^ string_of_int (List.length fixed) ^ " spell(s).")
          (act [ ("results", Json.list Codec.repair results); ("spells", Json.list spell results) ])
          ~entities:(List.map (fun (path, _) -> spell_ref path) fixed)
          ~next:[ review_next "validation" ]
    | _ ->
        let reference = to_text input "ref" in
        if not (Rollback.run repository path reference) then
          Fault.raise_ Not_found
            ("Rollback failed for `" ^ path ^ "` to ref " ^ reference
           ^ ". Use inspect_grimoire_item or inspect <path> to find a hash in seal history.");
        answer
          ("Rolled back spell `" ^ path ^ "` to seal " ^ Codec.short reference ^ ".")
          (act [ ("path", Json.text path); ("restoredRef", Json.text reference) ])
          ~entities:[ spell_ref path ]
          ~next:[ inspect_next path ]
  in
  {
    name = "manage_spell";
    description = "Archive, restore, move, delete, repair, or roll back spells.";
    when_to_use = "Manage spell files and history.";
    when_not_to_use = "Create with inscribe_spell; seal with hone_spell.";
    read_only = false;
    targets = [ "spell" ];
    input_descriptions =
      [
        ("force", "Overwrite the target spell.");
        ("action", "Management action.");
        ("path", "Required except repair_all.");
        ("target", "Target path for move action.");
        ("ref", "Rollback hash from inspect_grimoire_item history.");
      ];
    output_description = "Action result and affected paths.";
    schema =
      S.object_
        [
          ( "action",
            S.enum
              [ "shelve"; "unshelve"; "move"; "delete"; "repair"; "repair_all"; "rollback" ]
              "Management action." );
          ("verbose", S.boolean "Include full spell if available.");
          ("force", S.boolean "Overwrite the target spell.");
          ("path", S.string "Required except repair_all.");
          ("target", S.string "Required move target.");
          ("ref", S.string "Required rollback hash; find via inspect_grimoire_item.");
        ]
        ~required:[ "action" ] ~description:"Manage a spell. Use action to select the operation.";
    run = At_once run;
  }

(* {1 drop_note} *)

let drop_note =
  let run context input =
    match context.db with
    | None ->
        missing_database "Cannot drop notes without a database."
          (Some "Initialize grimoire with a database to use note features.")
    | Some db ->
        let id =
          Notes.drop db ?domain:(Codec.text_field input "domain") ~now:(Clock.now ())
            ~source:(to_text input "source") (to_text input "content")
        in
        success
          ("Dropped note #" ^ string_of_int id ^ ".")
          [ ("noteId", Json.int id) ]
          ~next:((if Notes.count_pending db >= 10 then [ catalogue_next () ] else []) @ [ review_next "notes" ])
  in
  {
    name = "drop_note";
    description = "Record an observation for later cataloguing.";
    when_to_use = "Capture evidence about a spell topic.";
    when_not_to_use = "Write spells with inscribe_spell or update_spell.";
    read_only = false;
    targets = [ "note" ];
    input_descriptions =
      [
        ("content", "Observation or evidence.");
        ("source", "Note author or source.");
        ("domain", "Topic domain for routing.");
      ];
    output_description = "The ID of the newly created note.";
    schema =
      S.object_
        [
          ("content", S.string "Note content");
          ("source", S.string "Source identifier");
          ("domain", S.string "Topic domain");
        ]
        ~required:[ "content"; "source" ];
    run = At_once run;
  }

(* {1 manage_draft} *)

let submit_draft db input =
  let ids = note_ids input "noteIds" "note_ids" in
  Notes.check_ids db ids;
  let title = to_text input "title" in
  let id =
    Drafts.submit db ~now:(Clock.now ()) ~title ~rationale:(to_text input "rationale")
      ~notes:(Json.list Json.number ids) ~chapter:(to_text input "chapter")
  in
  success
    ("Submitted draft #" ^ string_of_int id ^ " \"" ^ title ^ "\".")
    [ ("action", Json.text "submit"); ("draftId", Json.int id) ]
    ~next:[ review_next "drafts" ]

let manage_draft =
  let run context input =
    let id = get input "draftId" and action = to_text input "action" in
    let settled verb next =
      success
        (verb ^ " draft #" ^ Json.display id ^ ".")
        [ ("action", Json.text action); ("draftId", id) ]
        ~next:[ next ]
    in
    match (context.db, action) with
    | None, _ ->
        missing_database "Cannot manage drafts without a database."
          (Some "Initialize grimoire with a database to use draft features.")
    | Some db, "submit" -> submit_draft db input
    | Some db, "approve" ->
        Drafts.approve db (Json.to_number id);
        settled "Approved" (use_tool "inscribe_spell" "Inscribe the approved draft as a new spell.")
    | Some db, _ ->
        Drafts.dismiss db (Json.to_number id);
        settled "Dismissed" (review_next "notes")
  in
  {
    name = "manage_draft";
    description = "Submit, approve, or dismiss spell drafts.";
    when_to_use = "Propose, approve, or dismiss drafts backed by notes.";
    when_not_to_use = "Create directly with inscribe_spell.";
    read_only = false;
    targets = [ "draft" ];
    input_descriptions =
      [
        ("action", "Draft action: submit, approve, or dismiss.");
        ("title", "Draft title (submit only).");
        ("rationale", "Why this draft should become a spell (submit only).");
        ("noteIds", "IDs of notes backing this draft (submit only).");
        ("chapter", "Chapter for the potential spell (submit only).");
        ("draftId", "ID of the draft (approve/dismiss only).");
      ];
    output_description = "The result of the draft action.";
    schema =
      S.object_
        [
          ("action", S.enum [ "submit"; "approve"; "dismiss" ] "Draft action to perform: submit, approve, or dismiss.");
          ("title", S.string {js|Draft title — required for submit.|js});
          ("rationale", S.string "Required submission rationale.");
          ( "noteIds",
            S.array (S.integer "Note ID")
              ~description:{js|Note IDs backing this draft — required for submit.|js} );
          ("note_ids", S.array (S.integer "Note ID") ~description:"Alias of noteIds");
          ("chapter", S.string {js|Chapter for the potential spell — required for submit.|js});
          ("draftId", S.integer {js|Draft ID — required for approve and dismiss.|js});
        ]
        ~required:[ "action" ] ~description:"Manage draft spells: submit, approve, or dismiss.";
    run = At_once run;
  }

(* {1 run_catalogue} *)

let catalogue_warning = function
  | Catalogue.Notes_expired count ->
      { code = "notes_expired"; text = string_of_int count ^ " pending notes expired above the note cap." }
  | Projected ->
      { code = "projected"; text = "Future health projection; stored health and notes were preserved." }

let run_catalogue =
  let run context input =
    match context.db with
    | None ->
        missing_database "Cannot run catalogue without a database."
          (Some "Initialize grimoire with a database to use catalogue.")
    | Some db ->
        let now = Codec.number_field input "now" in
        Option.iter Calendar.check now;
        let options = Catalogue.defaults (Option.value now ~default:(Clock.now ())) in
        let warnings, id, snapshot = Catalogue.run context.repository db options in
        let warnings = List.map catalogue_warning warnings in
        let dormant = List.map Json.to_text (Slice.take 3 (Json.items snapshot.dormant)) in
        let clusters = Json.items snapshot.clusters in
        let term =
          match clusters with
          | first :: _ -> ( match Json.items (get first "suggestedTerms") with term :: _ -> [ Json.to_text term ] | [] -> [])
          | [] -> []
        in
        make
          ("Catalogue complete: " ^ count_of snapshot.spells "spell" ^ ", "
          ^ count_of snapshot.routed_notes "note"
          ^ " routed, "
          ^ count_of (List.length clusters) "orphan cluster"
          ^ ".")
          (Success (Codec.snapshot ~warnings:(List.map warning_json warnings) (id, snapshot)))
          ~entities:(List.map (fun path -> spell_ref path) dormant)
          ~next:
            (List.map (fun path -> manage_next "shelve" ~path) dormant
            @ List.map
                (fun term ->
                  use_tool "inscribe_spell"
                    ("Consider inscribing a spell for \"" ^ term ^ "\".")
                    ~input:[ ("name", Json.text term) ])
                term
            @ [ review_next "health" ])
          ~warnings
  in
  {
    name = "run_catalogue";
    description = "Maintain health, route notes, cluster orphans, and score honing pressure.";
    when_to_use = "After accumulating notes or for periodic maintenance.";
    when_not_to_use = "Read health with review_grimoire.";
    read_only = false;
    targets = [ "spell"; "note"; "cluster" ];
    input_descriptions = [ ("now", "Staleness timestamp in epoch milliseconds.") ];
    output_description = "Health snapshot, note routes, orphan clusters, chapter balance, and honing pressure.";
    schema = S.object_ [ ("now", S.integer "Timestamp override (ms)") ] ~required:[];
    run = At_once run;
  }

(* {1 scout_skills} *)

open Task

let adopt context db input =
  let* imported, errors =
    Scouting.scout ~db ~strict:(is_set input "strict") ?chapter:(Codec.text_field input "chapter")
      context.repository (to_text input "source")
  in
  let refusals = ("errors", Json.list Codec.refusal errors) in
  if List.exists (fun (error : Scouting.refusal) -> error.is_seal) errors then
    Done
      (failure ~kind:"domain" ~code:"invalid_state" "Some adopted spells could not be sealed."
         (Text.concat "; " (List.map (fun (error : Scouting.refusal) -> error.error) errors))
         ~recovery:"Inspect pending changes and resolve the Git or lock error before retrying adoption."
         ~details:
           (Json.record
              [
                ( "imported",
                  Json.list (fun (item : Scouting.adoption) -> Json.text item.spell.place.path) imported );
                refusals;
              ]))
  else
    let spells = List.map (fun (item : Scouting.adoption) -> item.spell) imported in
    Done
      (success
         ("Adopted " ^ string_of_int (List.length imported) ^ " spell(s), skipped 0.")
         [ ("imported", Json.list Codec.adoption imported); ("skipped", Codec.texts []); refusals ]
         ~entities:(List.map ref_of_spell spells)
         ~next:
           (List.map
              (fun (spell : Spell.t) -> inspect_next spell.place.path ~name:spell.place.name)
              (Slice.take 3 spells))
         ~warnings:
           (shared_git_warning context
           @ List.map
               (fun (error : Scouting.refusal) ->
                 { code = "empty_result"; text = "Failed to adopt \"" ^ error.folder ^ "\": " ^ error.error })
               errors))

let search_registries input =
  let query = to_text input "query" and told = ref [] in
  let warn ({ code; message } : Registry.warning) = told := { code; text = message } :: !told in
  let* results = Registry.search query ~warn in
  let suggest (result : Registry.result) =
    use_tool "scout_skills"
      ("Adopt \"" ^ result.name ^ "\" from " ^ result.repo ^ ".")
      ~input:[ ("action", Json.text "adopt"); ("source", Json.text result.url) ]
  in
  Done
    (success
       (found (List.length results) "skill")
       [ ("results", Json.list Codec.registry_result results) ]
       ~next:(List.map suggest (Slice.take 3 results))
       ~warnings:
         (List.rev !told
         @
         if results = [] then [ { code = "empty_result"; text = "No skills found for \"" ^ query ^ "\"." } ] else []))

let check_updates context db =
  let* checks = Scouting.check_updates context.repository db in
  let paths = List.map (fun (check : Scouting.check) -> check.provenance.spell) checks in
  Done
    (success
       (found (List.length checks) "update available" ~plural:"updates available")
       [ ("checks", Json.list Codec.update_check checks) ]
       ~entities:(List.map (fun path -> spell_ref path) paths)
       ~next:
         (List.map
            (fun path ->
              use_tool "scout_skills"
                ("Apply update for \"" ^ path ^ "\".")
                ~input:[ ("action", Json.text "apply_update"); ("path", Json.text path) ])
            paths))

let apply_update context db input =
  let path = to_text input "path" in
  let* update = Scouting.apply_update ~strict:(is_set input "strict") context.repository db path in
  let data applied rest = [ ("applied", Json.boolean applied); ("path", Json.text path); rest ] in
  Done
    (match update with
    | Applied rank ->
        success
          ("Applied update to `" ^ path ^ "`, new rank: " ^ string_of_int rank ^ ".")
          (data true ("newRank", Json.int rank))
          ~entities:[ spell_ref path ]
          ~next:[ inspect_next path ]
    | Reconcile versions ->
        success
          ("Update for `" ^ path ^ "` requires manual reconciliation.")
          (data false ("reconciliation", Codec.reconciliation path versions))
          ~entities:[ spell_ref path ])

let scout_skills =
  let run context input =
    let with_db what run =
      match context.db with
      | Some db -> run db
      | None -> Done (missing_database ("Cannot " ^ what ^ " without a database.") None)
    in
    match to_text input "action" with
    | "adopt" -> with_db "adopt spells" (fun db -> adopt context db input)
    | "search" -> search_registries input
    | "check_updates" -> with_db "check updates" (check_updates context)
    | _ -> with_db "apply updates" (fun db -> apply_update context db input)
  in
  {
    name = "scout_skills";
    description = "Scout, search, adopt, and update spells from external sources.";
    when_to_use = "Find, import, or update external skills.";
    when_not_to_use = "Write locally with inscribe_spell or hone_spell.";
    read_only = false;
    targets = [ "spell"; "provenance" ];
    input_descriptions =
      [
        ("action", "Import, search, check, or apply updates.");
        ("source", "Adopt source.");
        ("chapter", "Adoption chapter.");
        ("query", "Search query (search only).");
        ("path", "Spell path to update (apply_update only).");
      ];
    output_description = "Imported spells, matches, or update results.";
    schema =
      S.object_
        [
          ("strict", S.boolean "Reject invalid YAML and unknown frontmatter during import or update.");
          ("action", S.enum [ "adopt"; "search"; "check_updates"; "apply_update" ] "Scout action.");
          ("source", S.string "Required adopt source.");
          ("chapter", S.segment "Adoption chapter.");
          ("query", S.string {js|Search query — required for search.|js});
          ("path", S.string {js|Spell path — required for apply_update.|js});
        ]
        ~required:[ "action" ] ~description:"Scout, search, adopt, and update spells from external sources.";
    run = With_network run;
  }

(* {1 Running} *)

let all =
  [
    search_grimoire;
    review_grimoire;
    inspect_grimoire_item;
    inscribe_spell;
    update_spell;
    hone_spell;
    manage_spell;
    drop_note;
    manage_draft;
    run_catalogue;
    scout_skills;
  ]

let find name = List.find_opt (fun tool -> tool.name = name) all

let writes_spells name input =
  match name with
  | "inscribe_spell" | "update_spell" | "hone_spell" | "manage_spell" -> true
  | "scout_skills" -> List.mem (to_text input "action") [ "adopt"; "apply_update" ]
  | _ -> false

(** The data of a write with the commit it made or, if it made none, the one to go back to. *)
let add_hash context before data =
  let fields = Json.fields data in
  let hash =
    match latest_hash (history context) with
    | Some latest when Some latest <> before -> [ ("commitHash", Json.text latest) ]
    | _ ->
        let is_text name = Json.is_text (get data name) in
        let path =
          Option.map (to_text data) (List.find_opt is_text [ "to"; "restoredPath"; "path"; "shelvedPath" ])
        in
        Codec.optional "rollbackHash" Json.text (latest_hash (history context ?path))
  in
  Json.record (Codec.merge fields hash)

(** The result of a call with a valid input, at once unless the tool needs the network. Every error
    becomes a failure. *)
let run tool context input =
  let finish =
    if writes_spells tool.name input then (
      let before = latest_hash (history context) in
      fun (result : Tool.t) ->
        match result.body with
        | Success data -> { result with body = Success (add_hash context before data) }
        | No_op data -> { result with body = No_op (add_hash context before data) }
        | Failure _ -> result)
    else Fun.id
  in
  let start () =
    match tool.run with
    | At_once run -> Done (run context input)
    | With_network run -> run context input
  in
  map (catch start (fun error -> Done (of_exn error))) finish

let check tool input = invalid_input tool.schema input

(** Checks the input, then runs the tool. *)
let start tool context input =
  match check tool input with Some failure -> Done failure | None -> run tool context input
