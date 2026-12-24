(** Spells and what Git knows about them: files, history, validation and the overview. *)

let get = Json.get
let path_record path = Json.record [ ("path", Json.text path) ]

(* {1 SKILL.md} *)

let countBodyLines content = Skill_md.body_lines content (Skill_md.parse content)
let normalizeFrontmatter raw = Codec.frontmatter (Skill_md.normalize (Json.fields raw))
let parseFrontmatterYaml block = Json.dictionary (Frontmatter.parse block)

let parseSkillMd content =
  Json.record
    (match Skill_md.parse (Given.text content) with
    | Ok { frontmatter; body } ->
        [ ("ok", Json.boolean true); ("frontmatter", Codec.frontmatter frontmatter); ("body", Json.text body) ]
    | Error error -> [ ("ok", Json.boolean false); ("error", Json.text error) ])

(* Written as given: only what is [undefined] is left out. *)
let serializeSkillMd frontmatter body =
  if Json.is_nullish frontmatter then Given.wrong_type "frontmatter must be an object";
  let shown value = if Json.is_undefined value then None else Some (Json.display value) in
  let field name = shown (get frontmatter name) in
  let disabled = get frontmatter "disableModelInvocation" and metadata = get frontmatter "metadata" in
  Skill_md.print
    {
      name = Json.display (get frontmatter "name");
      description = Json.display (get frontmatter "description");
      license = field "license";
      compatibility = field "compatibility";
      allowed_tools = field "allowedTools";
      disable_model_invocation = (if Json.is_undefined disabled then None else Some (Json.is_truthy disabled));
      metadata = (if Json.is_undefined metadata then None else Some (Json.fields metadata));
    }
    (if Json.is_nullish body then "" else Json.to_text body)

let validateSkillMd content options =
  let report = Skill_md.validate ~strict:(Given.strict options = Some true) (Given.text content) in
  Json.record
    [
      ("valid", Json.boolean (Skill_md.is_valid report));
      ("errors", Codec.texts report.errors);
      ("warnings", Codec.texts report.warnings);
    ]

(* {1 Reading} *)

let getContent root path db = Spell.get_content ?db:(Given.db db) root (Given.text path)

let getSpell root path db git_dir =
  let git_dir = if Json.is_undefined git_dir then None else Some (Json.to_text git_dir) in
  Codec.spell (Spell.get ?db:(Given.db db) { root; git_dir } (Given.text path))

(* As with [includes], a text stands for every chapter whose name is part of it. *)
let chapters root options =
  match get options "chapters" with
  | text when Json.is_text text && Json.is_truthy text -> Some (List.filter (Text.contains (Json.to_text text)) (Spell.chapters root))
  | value when not (Json.is_truthy value) -> None
  | _ -> Given.texts options "chapters"

let listSpells root options = Json.list Codec.spell (Spell.list ?chapters:(chapters root options) root)
let listChapters root = Codec.texts (Spell.chapters root)

let renderContent root path db options =
  let context = Codec.field options "contextId" Json.display in
  Codec.rendered (Spell.render ?db:(Given.db db) ?context (Given.at root options) (Given.text path))

let buildIndex root options =
  Json.list Codec.entry (Spell_index.build ?chapters:(chapters root options) (Given.at root options))

let formatIndex entries =
  let summary json =
    let text name = Json.display (get json name) in
    (text "path", text "tier", text "description")
  in
  Spell_index.print (List.map summary (Json.items entries))

(* {1 Writing} *)

let inscribe root db input =
  let result =
    Keeper.inscribe ?db:(Given.db db) ?now:(Given.now input) ?strict:(Given.strict input) ~force:(get input "force" == Json.boolean true)
      ?chapter:(Codec.field input "chapter" Given.text) (Given.to_change root input)
      ~name:(Given.text (get input "name"))
      (Given.text (get input "content"))
  in
  Json.record
    ([ ("spell", Codec.spell result.spell); ("warnings", Json.list Codec.duplicate result.warnings) ]
    @ if result.no_op then [ ("noOp", Json.boolean true) ] else [])

let updateSpell root path content options =
  Keeper.update ?strict:(Given.strict options) (Given.to_change root options) (Given.text path) (Given.text content)
let deleteSpell root path db options = Keeper.delete ?db:(Given.db db) (Given.to_change root options) (Given.text path)

let moveSpell root source target db options =
  let source = Given.text source and target = Given.text target in
  Keeper.move ?db:(Given.db db) ?force:(Given.force options) (Given.to_change root options) source target;
  Json.record [ ("from", Json.text source); ("to", Json.text target) ]

let shelve root path db options =
  path_record (Keeper.shelve ?db:(Given.db db) (Given.to_change root options) (Given.text path))

let unshelve root path db options =
  path_record (Keeper.unshelve ?db:(Given.db db) ?force:(Given.force options) (Given.to_change root options) (Given.text path))

let repair root path options =
  let path = Given.text path in
  Codec.repair (path, Repair.one (Given.to_change root options) path)
let repairAll root options = Json.list Codec.repair (Repair.all (Given.to_change root options))

(* {1 History} *)

let isGitAvailable () = Git.is_available () && Git.is_running ()
let tier rank = Tier.name (Tier.of_rank rank)
let tierInfo rank = Codec.tier_info rank
let allRanks context = Codec.all_ranks (Spell.ranks (Given.context context))

let rank context path =
  let context = Given.context context and path = Given.text path in
  ignore (Safe_path.spell context.root path);
  History.rank (Spell.ranks context) path

let history context path =
  let context = Given.context context and path = Given.path path in
  Option.iter (fun path -> ignore (Safe_path.spell context.root path)) path;
  Json.list Codec.commit (History.entries_of ?path context)

let pendingChanges context path =
  Json.list Codec.changes (Seal.changes (Given.context context) ?path:(Given.path path) ())
let diff context path = Seal.diff (Given.context context) (Given.text path)

let seal context db paths message =
  let paths = if Json.is_nullish paths || Json.is_array paths then Json.items paths else [ Json.null ] in
  let message = if Json.is_nullish message then None else Some (Json.to_text message) in
  Codec.sealed (Seal.run ?db:(Given.db db) ?message (Given.context_to_change context) (List.map Given.text paths))

let rollback context path reference =
  let path = Given.text path in
  let is_restored = Rollback.run (Given.context_to_change context) path (Json.display reference) in
  Json.record
    (("success", Json.boolean is_restored)
    :: (if is_restored then [ ("restoredRef", reference) ] else []))

(* {1 Validation} *)

let checkTierRequirements body tier =
  let rank = match tier with "Journeyman" -> 3 | "Expert" -> 6 | "Master" -> 10 | _ -> 0 in
  Json.list Codec.issue (Validation.missing_sections body rank)

let validate root path options =
  let path = Given.text path in
  Codec.validation (path, Validation.spell ?strict:(Given.strict options) root path)
let validateAll root options = Json.list Codec.validation (Validation.all ?strict:(Given.strict options) root)

let init root db options = Schema.prepare ?db:(Given.db db) (Given.to_change root options)
