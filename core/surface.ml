(** The tools as the command line and the MCP server offer them. *)

(** The published tools, with schemas that say nothing twice. *)
let tools =
  List.map (fun (tool : Tools.t) -> { tool with schema = Json_schema.compact tool.schema }) Tools.all

let find name = List.find (fun (tool : Tools.t) -> tool.name = name) tools

(* {1 Commands} *)

type command = {
  tool : Tools.t;
  path : string list;
  about : string;
  fixed : (string * string) option;  (** an input field that the command itself decides *)
  positionals : string list;
}

let commands =
  let plain name path positionals =
    let tool = find name in
    { tool; path; about = tool.description; fixed = None; positionals }
  in
  let act name noun action ?(verb = action) about positionals =
    { tool = find name; path = [ noun; verb ]; about; fixed = Some ("action", action); positionals }
  in
  let spell = act "manage_spell" "spell" and draft = act "manage_draft" "draft" in
  let scout = act "scout_skills" "scout" in
  let review = plain "review_grimoire" [ "review" ] [ "view" ] in
  [
    plain "search_grimoire" [ "search" ] [ "query" ];
    review;
    { review with path = [ "check" ]; fixed = Some ("view", "check"); positionals = [] };
    plain "inspect_grimoire_item" [ "inspect" ] [ "path" ];
    plain "inscribe_spell" [ "spell"; "inscribe" ] [ "name" ];
    plain "update_spell" [ "spell"; "update" ] [ "path" ];
    plain "hone_spell" [ "spell"; "hone" ] [ "paths" ];
    spell "shelve" "Archive a spell and checkpoint the move." [ "path" ];
    spell "unshelve" "Restore an archived spell." [ "path" ];
    spell "move" "Move a spell to another chapter or name." [ "path"; "target" ];
    spell "delete" "Delete a spell and its events." [ "path" ];
    spell "repair" "Repair a spell and checkpoint fixes." [ "path" ];
    spell "repair_all" ~verb:"repair-all" "Repair all discovered spells." [];
    spell "rollback" "Restore a spell from an inspect history hash." [ "path"; "ref" ];
    plain "drop_note" [ "note"; "drop" ] [ "content" ];
    draft "submit" "Propose a spell backed by existing notes." [ "title" ];
    draft "approve" "Approve a pending draft." [ "draftId" ];
    draft "dismiss" "Dismiss a pending draft." [ "draftId" ];
    plain "run_catalogue" [ "catalogue"; "run" ] [];
    scout "adopt" "Import skills from a skill directory, parent directory, or remote source." [ "source" ];
    scout "search" "Search external skill registries." [ "query" ];
    scout "check_updates" ~verb:"check-updates" "Check adopted skills for upstream updates." [];
    scout "apply_update" ~verb:"apply-update" "Apply or reconcile an upstream update." [ "path" ];
  ]

let path_name command = Text.concat " " command.path
let is_update command = command.tool.name = "update_spell"
let is_hone command = command.tool.name = "hone_spell"

(** The saved state may be looked at without creating any. *)
let is_read_only (tool : Tools.t) input =
  tool.name = "review_grimoire" && Json.to_text (Json.get input "view") = "check"

(* {1 Values} *)

let is_digit code = code >= 48 && code <= 57

let is_whole text =
  let digits = if Text.starts_with text "+" || Text.starts_with text "-" then Text.from text 1 else text in
  digits <> "" && List.for_all (fun at -> is_digit (Text.code digits at)) (List.init (Text.length digits) Fun.id)

(* 2026-10-28, alone or with a time. *)
let is_date text =
  let fits at letter = if letter = 45 then Text.code text at = 45 else is_digit (Text.code text at) in
  Text.length text >= 10
  && List.for_all (fun at -> fits at (if at = 4 || at = 7 then 45 else 48)) (List.init 10 Fun.id)
  && (Text.length text = 10
     || Text.code text 10 = 84
        && not (List.exists (Text.contains text) ("\n" :: "\r" :: Text.unicode_breaks)))

let last_time = 8.64e15

let parse_time raw =
  let text = Text.trim raw in
  let time = if is_whole text then Num.of_text text else if is_date text then Clock.parse text else nan in
  if Num.is_integer time && abs_float time <= last_time then Json.number time
  else Opening.refuse "Expected epoch milliseconds, ISO 8601 date-time, or YYYY-MM-DD for now"

let parse_note raw =
  if Text.is_blank raw then
    Opening.refuse ~code:"invalid_input"
      "Note content must not be empty. Supply non-empty evidence and --source; see ghostpaw-grimoire \
       note drop --help."
  else Json.text raw

(** How the command line reads a field that is more than its type says. *)
let parser (tool : Tools.t) key =
  match (tool.name, key) with
  | _, "now" -> Some parse_time
  | "drop_note", "content" -> Some parse_note
  | _ -> None

let takes_file (tool : Tools.t) key =
  key = "content" && (tool.name = "inscribe_spell" || tool.name = "update_spell")

(* {1 Grammar} *)

let argument command ~positional (name, (schema : Json_schema.t)) : Args.argument =
  let is_array = Json_schema.kinds schema = [ "array" ] in
  let item = match schema.items with Some items when is_array -> items | _ -> schema in
  let kind : Args.kind =
    match Json_schema.kind_name item with "integer" -> Integer | "boolean" -> Boolean | _ -> String
  in
  let shown = if positional then Json_schema.kind_name item else Json_schema.kind_name schema in
  let is_required = List.mem name command.tool.schema.required in
  let note =
    if positional || not is_required then ""
    else if List.mem name command.positionals then " (required unless given positionally)"
    else " (required)"
  in
  {
    name = (if positional then name else Args.kebab name);
    kind;
    shown;
    repeated = is_array;
    description = Json_schema.description schema ^ note;
    enum = List.map Json.to_text (Json_schema.choices schema);
    file = takes_file command.tool name;
    parse = parser command.tool name;
  }

(** The flags of [spell update] that build its edits. *)
let edit_flags : Args.argument list =
  let flag ?(repeated = false) ?(file = true) name description : Args.argument =
    let shown = if repeated then "array" else "string" in
    { name; kind = String; shown; repeated; description; enum = []; file; parse = None }
  in
  [
    flag "replace" "Exact text; repeat with --with." ~repeated:true;
    flag "with" "Replacement text." ~repeated:true;
    flag "append-section" "New section heading." ~file:false;
    flag "body" "Section body.";
  ]

let is_edit_flag flag = List.exists (fun (edit : Args.argument) -> flag = "--" ^ edit.name) edit_flags

let hone_all : Args.argument =
  {
    name = "all";
    kind = Boolean;
    shown = "boolean";
    repeated = false;
    description = "Seal every pending edit; bare hone warns and will require --all in a future minor.";
    enum = [];
    file = false;
    parse = None;
  }

let bin = "ghostpaw-grimoire"

let spec command : Args.spec =
  let properties = command.tool.schema.properties in
  let is_offered (name, _) =
    (match command.fixed with Some (fixed, _) -> name <> fixed | None -> true)
    && not (is_update command && (name = "replace" || name = "appendSection"))
  in
  {
    command = bin ^ " " ^ path_name command;
    about = command.tool.description;
    positionals =
      List.map
        (fun name -> argument command ~positional:true (name, List.assoc name properties))
        command.positionals;
    flags =
      (List.map (argument command ~positional:false) (List.filter is_offered properties)
      @ if is_update command then edit_flags else if is_hone command then [ hone_all ] else []);
    required = command.tool.schema.required;
  }

(** What the first positional can be, if that is a fixed choice. *)
let choices command =
  match command.positionals with
  | [] -> []
  | name :: _ -> List.map Json.to_text (Json_schema.choices (List.assoc name command.tool.schema.properties))
