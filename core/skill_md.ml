(** SKILL.md files: front matter and a body in Markdown. *)

type frontmatter = {
  name : string;
  description : string;
  license : string option;
  compatibility : string option;
  allowed_tools : string option;
  disable_model_invocation : bool option;
  metadata : (string * Json.t) list option;
}

type t = { frontmatter : frontmatter; body : string }

let nothing =
  {
    name = "";
    description = "";
    license = None;
    compatibility = None;
    allowed_tools = None;
    disable_model_invocation = None;
    metadata = None;
  }

(** The known fields of raw front matter. Some have two spellings, of which the later one counts. *)
let normalize fields =
  let required value = if Json.is_nullish value then "" else Json.display value in
  let optional convert value = if Json.is_undefined value then None else Some (convert value) in
  let texts value =
    if Json.is_container value then Some (List.filter (fun (_, value) -> Json.is_text value) (Json.fields value))
    else None
  in
  let add found (key, value) =
    match key with
    | "name" -> { found with name = required value }
    | "description" -> { found with description = required value }
    | "license" -> { found with license = optional Json.display value }
    | "compatibility" -> { found with compatibility = optional Json.display value }
    | "allowedTools" | "allowed-tools" -> { found with allowed_tools = optional Json.display value }
    | "disableModelInvocation" | "disable-model-invocation" ->
        { found with disable_model_invocation = optional Json.is_truthy value }
    | "metadata" -> { found with metadata = texts value }
    | _ -> found
  in
  List.fold_left add nothing fields

(* Where the closing delimiter starts, with the line break before it. *)
let closing content = Text.index_from content 3 "\n---"

let parse content =
  if not (content = "---" || Text.starts_with content "---\n" || Text.starts_with content "---\r\n") then
    Error "Missing opening frontmatter delimiter (---)"
  else
    match closing content with
    | None -> Error "Missing closing frontmatter delimiter (---)"
    | Some stop ->
        let block = Text.sub content 3 (stop - 3) in
        let block =
          if Text.starts_with block "\r\n" then Text.from block 2
          else if Text.starts_with block "\n" then Text.from block 1
          else block
        in
        if Text.is_blank block then Error "Empty frontmatter block"
        else
          let start = stop + 4 in
          let has_break = start < Text.length content && Text.code content start = 10 in
          let body = Text.from content (if has_break then start + 1 else start) in
          Ok { frontmatter = normalize (Frontmatter.parse block); body }

let count_lines text = List.length (Text.split text "\n")

(** Lines of the body, or of everything if there is no front matter. *)
let body_lines content = function Ok { body; _ } -> count_lines body | Error _ -> count_lines content

let print frontmatter body =
  let field name = function Some value -> [ name ^ ": " ^ value ] | None -> [] in
  let metadata =
    match frontmatter.metadata with
    | None -> []
    | Some fields -> "metadata:" :: List.map (fun (key, value) -> "  " ^ key ^ ": " ^ Json.display value) fields
  in
  Text.concat "\n"
    ([ "---"; "name: " ^ frontmatter.name; "description: " ^ frontmatter.description ]
    @ field "license" frontmatter.license
    @ field "compatibility" frontmatter.compatibility
    @ field "allowed-tools" frontmatter.allowed_tools
    @ field "disable-model-invocation" (Option.map string_of_bool frontmatter.disable_model_invocation)
    @ metadata @ [ "---"; ""; body ])

(* {1 Validation} *)

type report = { errors : string list; warnings : string list }

let known_fields =
  [
    "name";
    "description";
    "license";
    "compatibility";
    "allowedTools";
    "allowed-tools";
    "disableModelInvocation";
    "disable-model-invocation";
    "metadata";
  ]

(* The block without the blank lines that it starts with. *)
let without_blank_start block =
  let rec last_blank at start =
    match Text.index (Text.from block start) "\n" with
    | Some size when Text.is_blank (Text.sub block start size) -> last_blank (start + size + 1) (start + size + 1)
    | _ -> at
  in
  Text.from block (last_blank 0 0)

let unknown_fields ~strict block =
  let check line =
    if Frontmatter.is_comment line || Text.starts_with line "  " || Text.starts_with line "\t" then None
    else
      match Text.index line ":" with
      | None -> None
      | Some colon ->
          let key = Text.trim (Text.sub line 0 colon) in
          if List.mem key known_fields then None
          else
            let value = if strict then ": " ^ Text.trim (Text.from line (colon + 1)) else "" in
            Some ("unknown frontmatter field: " ^ key ^ value)
  in
  List.filter_map check (Text.split block "\n")

(** What is wrong with a file; [strict] makes errors of unknown fields and syntax. *)
let validate ~strict content =
  match parse content with
  | Error error -> { errors = [ error ]; warnings = [] }
  | Ok { frontmatter; body } ->
      let is_long text limit = Text.length text > limit && Text.measure text > limit in
      let demand condition message = if condition then [] else [ message ] in
      let name = frontmatter.name and description = frontmatter.description in
      let errors =
        Slice.concat
          [
            (if name = "" then [ "name is required" ]
             else
               demand (not (is_long name 64)) "name must be at most 64 characters"
               @ demand (Safe_path.is_segment name) "name must match /^[a-z0-9]+(-[a-z0-9]+)*$/");
            (if description = "" then [ "description is required" ]
             else demand (not (is_long description 1024)) "description must be at most 1024 characters");
            demand (not (Text.is_blank body)) "body must have at least one non-empty line";
            demand
              (match frontmatter.compatibility with Some text -> not (is_long text 500) | None -> true)
              "compatibility must be at most 500 characters";
          ]
      in
      let block = Text.sub content 3 (Option.get (closing content) - 3) in
      let odd =
        Frontmatter.warnings ~details:strict (without_blank_start block) @ unknown_fields ~strict block
      in
      let long = if count_lines body > Defaults.oversize_lines then [ "body exceeds 500 lines" ] else [] in
      if strict then { errors = errors @ odd; warnings = long } else { errors; warnings = long @ odd }

let is_valid report = report.errors = []
