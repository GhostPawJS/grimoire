(** Putting right what keeps a spell from working. *)

type fix = { code : string; description : string }

let missing = { code = "tracked-missing"; description = "Untracked missing spell" }

let no_frontmatter name =
  {
    Skill_md.name;
    description = "Auto-generated frontmatter for " ^ name;
    license = None;
    compatibility = None;
    allowed_tools = None;
    disable_model_invocation = None;
    metadata = None;
  }

let fix_files root path =
  Spell.check_exists root path;
  let name = Safe_path.name path and folder = Paths.join root path in
  let file = Spell.file folder in
  let content = Files.read_text file in
  let has_frontmatter = Text.contains content "---" in
  let complete = if has_frontmatter then content else Skill_md.print (no_frontmatter name) content in
  if not has_frontmatter then Files.write_text file complete;
  let renamed =
    match Skill_md.parse complete with
    | Ok { frontmatter; body } when frontmatter.name <> name ->
        Files.write_text file (Skill_md.print { frontmatter with name } body);
        [
          {
            code = "name-mismatch";
            description = "Corrected frontmatter name from \"" ^ frontmatter.name ^ "\" to \"" ^ name ^ "\"";
          };
        ]
    | _ -> []
  in
  let nested = Paths.join folder ".git" in
  let has_nested = Files.exists nested in
  if has_nested then Files.remove nested;
  (if has_frontmatter then [] else [ { code = "missing-frontmatter"; description = "Injected missing frontmatter" } ])
  @ renamed
  @ if has_nested then [ { code = "nested-git"; description = "Removed nested .git directory" } ] else []

(* [tracked]: what Git tracked when the run began. No repair changes that for another spell. *)
let repair (context : Git.context) dir tracked path =
  let folder = Safe_path.spell context.root path in
  Safe_path.check_files context.root [ path ];
  if (not (Files.exists folder)) && Git_index.below tracked path <> [] then (
    Git.commit context dir ("repair missing " ^ path) [ "--"; path ];
    [ missing ])
  else
    let fixes = fix_files context.root path in
    if fixes <> [] then ignore (Seal.run ~message:("repair " ^ path) context [ path ]);
    fixes

let one context path =
  Keeper.exclusively context (fun dir has_repository ->
      repair context dir (if has_repository then Git_index.files dir else []) path)

(** Repairs every spell that is there or tracked; answers each path with its fixes. *)
let all (context : Git.context) =
  Keeper.exclusively context (fun dir has_repository ->
      let paths = Tbl.create () in
      List.iter (fun (place : Spell.place) -> Tbl.set paths place.path ()) (Spell.discover context.root);
      let tracked = if has_repository then Git_index.files dir else [] in
      List.iter
        (fun file -> if not (Text.starts_with file ".") then Tbl.set paths (History.spell_of file) ())
        tracked;
      let by_spell = Tbl.create () in
      List.iter
        (fun file ->
          let spell = History.spell_of file in
          Tbl.set by_spell spell (file :: Option.value (Tbl.find by_spell spell) ~default:[]))
        tracked;
      let paths = Tbl.keys paths in
      Safe_path.check_files context.root paths;
      List.map
        (fun path ->
          (path, repair context dir (Option.value (Tbl.find by_spell path) ~default:[]) path))
        paths)
