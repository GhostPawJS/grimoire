open Grimoire_engine

type t = Tools.context
type error = Fault.code = Conflict | Invariant | Not_found | State | Validation

exception Error = Fault.Grimoire
exception Storage = Fault.Storage
exception System = Fault.System
exception Refused = Fault.Other

let given now = match now with Some now -> now | None -> Clock.now ()

(* The last moment that has a date; much larger numbers could not be read back. *)
let check_moment now =
  Calendar.check now;
  if now > 8.64e15 then Fault.raise_ Validation "now must be before the year 275761"

let is_open (library : t) = match library.db with Some db -> db.is_open | None -> false
let check_open library = if not (is_open library) then raise (Refused "database is not open")

let on (library : t) =
  check_open library;
  library.repository

let db (library : t) =
  check_open library;
  Option.get library.db

(* {1 Libraries} *)

(* An empty path would mean the current directory, and SQLite reads a path up to a null byte. *)
let check_path name path =
  if path = "" then raise (Refused (name ^ " must not be empty"));
  if String.contains path '\000' then raise (Refused (name ^ " must not contain null bytes"))

let open_ ?(db = Opening.memory) ?git_dir root =
  check_path "root" root;
  Option.iter (check_path "git_dir") git_dir;
  if db <> "" then check_path "db" db;
  match Opening.open_ { db = Some db; root = Some root; git_dir } with
  | library -> library
  | exception Opening.Refused { message; _ } -> raise (Refused message)

let close library = if is_open library then Opening.close library

let with_open ?db ?git_dir root run =
  let library = open_ ?db ?git_dir root in
  Fun.protect ~finally:(fun () -> close library) (fun () -> run library)

(* {1 JSON} *)

type json = Json.t =
  | Undefined
  | Null
  | Boolean of bool
  | Number of float
  | Text of string
  | List of json list
  | Record of (string * json) list

let json_of_string text =
  match Json.parse text with
  | value -> value
  | exception (Json.Syntax _ as error) -> raise (Refused (Fault.message error))

let json_to_string ?(pretty = false) value = if pretty then Json.print_pretty value else Json.print value

(* {1 Spells} *)

type frontmatter = Skill_md.frontmatter = {
  name : string;
  description : string;
  license : string option;
  compatibility : string option;
  allowed_tools : string option;
  disable_model_invocation : bool option;
  metadata : (string * json) list option;
}

type place = Spell.place = { chapter : string; name : string; path : string }
type files = Spell.files = { scripts : string list; references : string list; assets : string list }

type spell = Spell.t = {
  place : place;
  folder : string;
  body : string;
  body_lines : int;
  rank : int;
  files : files;
  frontmatter : frontmatter;
}

let tier_name = Tool.tier_name
let get library path = Spell.get ~db:(db library) (on library) path

let list ?chapters library =
  let context = on library in
  Spell.list_with (Spell.ranks context) ?chapters context.root

let chapters library = Spell.chapters (on library).root
let content library path = Spell.get_content ~db:(db library) (on library).root path

type hit = { path : string; description : string; rank : int; score : float }

let search library ?chapters query =
  List.map
    (fun ((entry : Spell_index.entry), score) ->
      { path = entry.place.path; description = entry.description; rank = entry.rank; score })
    (Spell_index.search (Spell_index.build ?chapters (on library)) query)

type duplicate = Keeper.duplicate = { existing : string; similarity : float }
type inscribed = Keeper.inscription = { spell : spell; warnings : duplicate list; no_op : bool }

let inscribe library ?now ?strict ?force ?chapter ~name content =
  check_open library;
  Option.iter check_moment now;
  Keeper.inscribe ~db:(db library) ?now ?strict ?force ?chapter (on library) ~name content

let update library ?strict path content = Keeper.update ?strict (on library) path content
let move library ?force source target = Keeper.move ~db:(db library) ?force (on library) source target
let shelve library path = ignore (Keeper.shelve ~db:(db library) (on library) path)
let unshelve library ?force path = ignore (Keeper.unshelve ~db:(db library) ?force (on library) path)
let delete library path = Keeper.delete ~db:(db library) (on library) path

type sealed = Seal.t = { commit : string; paths : string list; ranks : (string * int) list }

let seal library ?message paths = Seal.run ~db:(db library) ?message (on library) paths
let pending library = Seal.pending (on library)
let diff library path = Seal.diff (on library) path

type commit = History.entry = { hash : string; subject : string; date : string; files : string list }

let history ?path library = History.entries_of ?path (on library)
let rollback library path reference = Rollback.run (on library) path reference

type issue = { is_error : bool; code : string; message : string }

let issues ~strict (context : Git.context) ranks path =
  List.map
    (fun ({ severity; code; message } : Validation.issue) -> { is_error = severity = Error; code; message })
    (Validation.check ~strict context.root ranks path)

let validate library ?(strict = false) path =
  let context = on library in
  ignore (Safe_path.spell context.root path);
  issues ~strict context (Spell.ranks context) path

let validate_all library ?(strict = false) () =
  let context = on library in
  let ranks = Spell.ranks context in
  List.filter_map
    (fun (place : place) ->
      match issues ~strict context ranks place.path with [] -> None | issues -> Some (place.path, issues))
    (Spell.discover context.root)

type fix = Repair.fix = { code : string; description : string }

let repair library path = Repair.one (on library) path

(* {1 Evidence} *)

type note = Notes.t = {
  id : int;
  source : string;
  source_id : string option;
  content : string;
  domain : string option;
  status : string;
  distilled_by : string option;
  created : float;
}

let drop_note library ?now ?source_id ?domain ~source content =
  check_open library;
  let now = given now in
  check_moment now;
  Notes.drop (db library) ?source_id ?domain ~now ~source content

let pending_notes ?domain library = Notes.pending ?domain (db library)
let distill library id path = Notes.distill (db library) (float_of_int id) path

type resonance = Events.resonance = { weight : float; reads : int; last_seal : float option }

let resonance ?now library =
  Events.all_resonance (db library) ~half_life:Defaults.resonance_half_life ~now:(given now)

(* {1 Tools} *)

let tools = List.map (fun (tool : Tools.t) -> (tool.name, tool.description)) Tools.all

let find name =
  match Tools.find name with Some tool -> tool | None -> raise (Refused ("There is no tool " ^ name))

let tool_schema name = (find name).schema.json
let call library name input =
  check_open library;
  Tool.to_json (Http.run (Tools.start (find name) library input))
