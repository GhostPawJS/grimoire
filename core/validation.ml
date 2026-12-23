(** What is wrong or missing in a spell. *)

type severity = Error | Warning
type issue = { severity : severity; code : string; message : string }

let error code message = { severity = Error; code; message }
let warning code message = { severity = Warning; code; message }

let headings body =
  List.filter
    (fun line ->
      let rec marks at = if at < Text.length line && Text.code line at = 35 then marks (at + 1) else at in
      let count = marks 0 in
      count >= 1 && count <= 6 && Text.indentation (Text.from line count) > 0)
    (Text.split body "\n")

(* Sections that a spell should have from a rank on. *)
let sections =
  [
    (3, [ "failure"; "recovery"; "error" ], "missing-failure-paths", "Journeyman+ spells should include failure/recovery paths");
    (6, [ "edge"; "caveat" ], "missing-edge-cases", "Expert+ spells should include edge cases");
    (10, [ "compiled"; "summary" ], "missing-compiled-summary", "Master spells should include a compiled summary");
  ]

(** What the tier of a rank asks for beyond a valid file. *)
let missing_sections body rank =
  if rank < 3 then []
  else
    let headings = List.map Text.lowercase (headings body) in
    let has word = List.exists (fun heading -> Text.contains heading word) headings in
    List.filter_map
      (fun (from, words, code, message) ->
        if rank >= from && not (List.exists has words) then Some (warning code message) else None)
      sections

let of_report severity message =
  let code =
    if Text.contains message "unknown frontmatter field" then "unknown-frontmatter-field" else "invalid-frontmatter"
  in
  { severity; code; message }

let has_skill_file root path =
  ignore (Safe_path.spell root path);
  Files.exists (Safe_path.inside root (Spell.file path))

let check_name path (parsed : (Skill_md.t, string) result) =
  let name = Safe_path.name path in
  (match parsed with
  | Ok { frontmatter; _ } when frontmatter.name <> name ->
      [
        error "name-mismatch"
          ("frontmatter name \"" ^ frontmatter.name ^ "\" does not match directory \"" ^ name ^ "\"");
      ]
  | _ -> [])
  @
  if Safe_path.is_segment name then []
  else [ error "invalid-name-format" ("directory name \"" ^ name ^ "\" does not match [a-z0-9]+(-[a-z0-9]+)*") ]

let check ~strict root ranks path =
  if not (has_skill_file root path) then [ error "missing-skill-md" "SKILL.md not found" ]
  else
    let content = Spell.content root path in
    let report = Skill_md.validate ~strict content and parsed = Skill_md.parse content in
    let is_long = Skill_md.body_lines content parsed > Defaults.oversize_lines in
    Slice.concat
      [
        List.map (of_report Error) report.errors;
        List.map (of_report Warning) report.warnings;
        check_name path parsed;
        (if is_long then [ warning "oversize" ("body exceeds " ^ string_of_int Defaults.oversize_lines ^ " lines") ] else []);
        (match parsed with
        | Ok { body; _ } -> missing_sections body (History.rank ranks path)
        | Error _ -> []);
      ]

let is_valid issues = not (List.exists (fun issue -> issue.severity = Error) issues)
let ranks root = Spell.ranks { root; git_dir = None }

(** The issues of one spell. *)
let spell ?(strict = false) root path =
  ignore (Safe_path.parse path);
  check ~strict root (ranks root) path

(** Every spell with its issues. *)
let all ?(strict = false) root =
  let ranks = ranks root in
  List.map (fun (place : Spell.place) -> (place.path, check ~strict root ranks place.path)) (Spell.discover root)
