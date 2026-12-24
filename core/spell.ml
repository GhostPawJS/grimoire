(** One spell: a folder [<chapter>/<name>] with a SKILL.md. *)

type place = { chapter : string; name : string; path : string }

let place path =
  let chapter, name = Safe_path.parse path in
  { chapter; name; path }

type files = { scripts : string list; references : string list; assets : string list }

type t = {
  place : place;
  folder : string;
  body : string;
  body_lines : int;
  rank : int;
  files : files;
  frontmatter : Skill_md.frontmatter;
}

let file folder = folder ^ "/SKILL.md"

(* {1 Finding} *)

(** All spells below the root, by the bytes of their paths. *)
let discover root =
  if not (Files.exists root) then []
  else
    let root = Safe_path.real_root root in
    let folders path =
      List.filter_map
        (fun (name, kind) ->
          if kind = Files.Directory && not (Text.starts_with name ".") then Some name else None)
        (Files.entries path)
    in
    Slice.concat_map
      (fun chapter ->
        List.filter_map
          (fun name ->
            let path = chapter ^ "/" ^ name in
            if not (Safe_path.is_valid path) then None
            else
              match Files.kind (file (root ^ "/" ^ path)) with
              | File | Directory -> Some { chapter; name; path }
              | Missing | Link | Other -> None
              | exception error when Fault.is_own error -> None)
          (folders (root ^ "/" ^ chapter)))
      (folders root)

let check_exists root path =
  if Files.target (Safe_path.spell root path) <> Directory then
    Fault.raise_ Not_found ("Spell directory not found: " ^ path);
  if not (Files.exists (Safe_path.inside root (file path))) then
    Fault.raise_ Not_found ("SKILL.md not found in spell: " ^ path)

(* {1 Reading} *)

let read_files folder =
  let within name =
    let path = Paths.child folder name in
    match Files.kind path with
    | Missing | Link -> []
    | Directory | File | Other ->
        List.filter_map
          (fun (name, kind) -> if kind = Files.File then Some (Paths.child path name) else None)
          (Files.entries path)
  in
  { scripts = within "scripts"; references = within "references"; assets = within "assets" }

let folder root place = Paths.join root place.path
let content root path = Files.read_text (file (Paths.join root path))

let of_skill_md root place ~rank (parsed : Skill_md.t) =
  let folder = folder root place in
  {
    place;
    folder;
    body = parsed.body;
    body_lines = Skill_md.count_lines parsed.body;
    rank;
    files = read_files folder;
    frontmatter = parsed.frontmatter;
  }

let log_read db ?context path = Option.iter (fun db -> ignore (Events.log db ?context ~now:(Clock.now ()) path Events.Read)) db

(** The raw SKILL.md. *)
let get_content ?db root path =
  check_exists root path;
  let content = content root path in
  log_read db path;
  content

let read_parsed root path =
  check_exists root path;
  match Skill_md.parse (content root path) with
  | Ok parsed -> parsed
  | Error error ->
      Fault.raise_ Not_found ("Failed to parse SKILL.md for spell: " ^ path ^ {js| — |js} ^ error)

let ranks = History.ranks_of

let get ?db (context : Git.context) path =
  let parsed = read_parsed context.root path in
  let rank = History.rank (ranks context) path in
  log_read db path;
  of_skill_md context.root (place path) ~rank parsed

(** All spells with valid front matter, or those of some chapters. *)
let list_with ranks ?chapters root =
  let is_wanted place = match chapters with Some chapters -> List.mem place.chapter chapters | None -> true in
  List.filter_map
    (fun place ->
      match Skill_md.parse (content root place.path) with
      | Ok parsed -> Some (of_skill_md root place ~rank:(History.rank ranks place.path) parsed)
      | Error _ -> None)
    (List.filter is_wanted (discover root))

(** The same with the ranks from the history in its usual place. *)
let list ?chapters root = list_with (ranks { root; git_dir = None }) ?chapters root

let chapters root = List.sort_uniq compare (List.map (fun place -> place.chapter) (discover root))

(* {1 Rendering} *)

type rendered = { text : string; rank : int; tools : string option; summary : string option }

(* The lines of a text, each with the offset where it starts. *)
let lines_at text =
  List.rev
    (fst
       (List.fold_left
          (fun (found, at) line -> ((at, line) :: found, at + Text.length line + 1))
          ([], 0) (Text.split text "\n")))

(* The text of a second-level heading; it may stand on a later line than its marks. *)
let rec heading = function
  | (_, line) :: rest when Text.starts_with line "##" -> (
      match Text.trim (Text.from line 2) with
      | "" when rest <> [] -> Some (below rest)
      | text when Text.indentation (Text.from line 2) > 0 -> Some (text, rest)
      | _ -> None)
  | _ -> None

and below = function
  | (_, line) :: rest when Text.is_blank line -> below rest
  | (_, line) :: rest -> (Text.trim line, rest)
  | [] -> ("", [])

(** What stands below the heading "Compiled" or "Summary". *)
let compiled_summary body =
  let rec start = function
    | [] -> None
    | _ :: rest as lines -> (
        match heading lines with Some (("Compiled" | "Summary"), rest) -> Some rest | _ -> start rest)
  in
  let rec stop = function
    | [] -> Text.length body
    | (at, _) :: rest as lines -> if heading lines <> None then at else stop rest
  in
  match start (lines_at body) with
  | None | Some [] -> None
  | Some ((from, _) :: _ as rest) ->
      let text = Text.trim (Text.sub body from (stop rest - from)) in
      if text = "" then None else Some text

(** The procedure as its reader gets it. Higher tiers unlock tools and the summary. *)
let render ?db ?context (repository : Git.context) path =
  let parsed = read_parsed repository.root path in
  let rank = History.rank (ranks repository) path in
  log_read db ?context path;
  {
    text = parsed.body;
    rank;
    tools = (match parsed.frontmatter.allowed_tools with Some "" -> None | tools when rank >= 6 -> tools | _ -> None);
    summary = (if rank >= 10 then compiled_summary parsed.body else None);
  }
