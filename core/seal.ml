(** Committing the changes of spells. *)

type t = { commit : string; paths : string list; ranks : (string * int) list }

let nothing = { commit = ""; paths = []; ranks = [] }

(* {1 Staging} *)

(* Committing paths takes in every change of tracked files, so only new files need adding. *)
let needs_adding root tracked paths =
  let known = Tbl.create () in
  List.iter (fun file -> Tbl.set known file ()) tracked;
  let present = Safe_path.files root paths in
  List.exists (fun file -> not (Tbl.mem known file)) present
  || List.exists (fun path -> Git_index.below tracked path = []) paths

let add context dir arguments = ignore (Git.work context dir ("add" :: "-A" :: "--" :: arguments))

(** Commits exactly the selected paths, whatever is new, changed or gone there. *)
let checkpoint (context : Git.context) dir paths message =
  if needs_adding context.root (Git_index.files dir) paths then add context dir paths
  else Safe_path.check_files context.root paths;
  Git.commit context dir message ("--" :: paths)

(* {1 Pending changes} *)

type status = Created | Modified | Deleted

let status_of = function
  | "??" | "A " -> Some Created
  | "M " | " M" | "MM" -> Some Modified
  | "D " | " D" -> Some Deleted
  | _ -> None

let own_files = [ "--"; "."; ":!.grimoire-git" ]

(* Pairs of spell and value, grouped by spell in the order of their first appearance. *)
let group pairs =
  let groups = Tbl.create () in
  List.iter
    (fun (spell, value) ->
      Tbl.set groups spell (value :: Option.value (Tbl.find groups spell) ~default:[]))
    pairs;
  List.map (fun (spell, items) -> (spell, List.rev items)) (Tbl.bindings groups)

(** What changed since the last commit: status and file for each spell. *)
let changes (context : Git.context) ?path () =
  let read line =
    let file = Text.from line 3 in
    match (Text.split file "/", status_of (Text.sub line 0 2)) with
    | chapter :: name :: _, Some status ->
        let spell = chapter ^ "/" ^ name in
        if match path with Some path when path <> "" -> path <> spell | _ -> false then None
        else Some (spell, (status, file))
    | _ -> None
  in
  Option.iter (fun path -> ignore (Safe_path.spell context.root path)) path;
  if not (Git.is_available ()) then []
  else
    match Git.work context (Git_dir.of_context context) ("status" :: "--porcelain" :: "-uall" :: own_files) with
    | exception error when Fault.is_own error -> []
    | out -> group (List.filter_map (fun line -> if Text.length line > 3 then read line else None) (Text.split (Text.trim_end out) "\n"))

(** What Git shows as changed in a spell; nothing if it fails. *)
let diff (context : Git.context) path =
  ignore (Safe_path.spell context.root path);
  if not (Git.is_available ()) then ""
  else
    match Git.work context (Git_dir.of_context context) [ "diff"; "--"; path ^ "/" ] with
    | out -> Text.trim out
    | exception error when Fault.is_own error -> ""

(* The files in the records of [git status -z]. A renamed file has two: the second is its old name alone. *)
let rec changed_files = function
  | record :: old :: rest when Text.contains (Text.sub record 0 2) "R" -> Text.from record 3 :: old :: changed_files rest
  | record :: _ :: rest when Text.contains (Text.sub record 0 2) "C" -> Text.from record 3 :: changed_files rest
  | record :: rest -> if Text.length record > 3 then Text.from record 3 :: changed_files rest else changed_files rest
  | [] -> []

(** The spells with something to commit. *)
let pending context =
  let dir = Git_dir.of_context context in
  if not (Git_dir.has_repository dir) then []
  else
    let out =
      Git.work context dir (("status" :: "--porcelain" :: "-uall" :: "-z" :: own_files) @ [ ":!.shelved" ])
    in
    let spell file =
      match Text.split file "/" with
      | chapter :: name :: _ when Safe_path.is_valid (chapter ^ "/" ^ name) -> Some (chapter ^ "/" ^ name, ())
      | _ -> None
    in
    List.map fst (group (List.filter_map spell (changed_files (Text.split out "\000"))))

(* {1 Sealing} *)

(* A name as Git quotes it when it is not plain ASCII. *)
let unquote name =
  if not (Text.starts_with name "\"") then name
  else
    let size = Text.length name - 1 in
    let digit at = Text.code name at - 48 in
    let rec bytes found at =
      if at >= size then List.rev found
      else if Text.code name at <> 92 then bytes (Text.code name at :: found) (at + 1)
      else
        match Text.sub name (at + 1) 1 with
        | "a" -> bytes (7 :: found) (at + 2)
        | "b" -> bytes (8 :: found) (at + 2)
        | "t" -> bytes (9 :: found) (at + 2)
        | "n" -> bytes (10 :: found) (at + 2)
        | "v" -> bytes (11 :: found) (at + 2)
        | "f" -> bytes (12 :: found) (at + 2)
        | "r" -> bytes (13 :: found) (at + 2)
        | "0" | "1" | "2" | "3" ->
            bytes (((digit (at + 1) * 64) + (digit (at + 2) * 8) + digit (at + 3)) :: found) (at + 4)
        | _ -> bytes (Text.code name (at + 1) :: found) (at + 2)
    in
    Blob.text (Blob.of_bytes (Array.of_list (bytes [] 1)))

let has_skill_file root path = Files.exists (Safe_path.inside root (path ^ "/SKILL.md"))

let check_exists (context : Git.context) dir path =
  ignore (Safe_path.parse path);
  if
    (not (has_skill_file context.root path))
    && ((not (Git_dir.has_repository dir)) || Git_index.below (Git_index.files dir) path = [])
  then Fault.raise_ Not_found ("Spell not found: " ^ path)

(* Nothing to commit: the answer is the last commit of any of the paths. *)
let unchanged dir paths =
  let is_last commit =
    paths = [] || List.exists (fun path -> History.touches path (History.entry commit)) paths
  in
  match List.find_opt is_last (History.commits dir) with
  | Some commit -> { nothing with commit = commit.hash }
  | None -> nothing

let changed_among paths files =
  List.filter (fun path -> List.exists (fun file -> Text.starts_with file (path ^ "/")) files) paths

(* Commits the paths and answers those that had a change. *)
let commit (context : Git.context) dir paths message =
  let scoped = List.map (fun path -> path ^ "/") paths in
  let tracked = Git_index.files dir in
  (* A write that was stopped may have staged that a spell is gone. Git has nothing to add then. *)
  let is_there path = Git_index.below tracked path <> [] || Files.exists (Paths.join context.root path) in
  let there = List.filter is_there paths in
  let add () = if there <> [] then add context dir (List.map (fun path -> path ^ "/") there) in
  let adding = needs_adding context.root tracked there in
  if adding then add ();
  match Git.commit context dir message ("--" :: scoped) with
  | () -> (
      match History.commits dir with
      | latest :: _ -> changed_among paths (List.map unquote (History.entry latest).files)
      | [] -> paths)
  | exception error when Fault.is_own error ->
      (* Git also refuses when there is nothing to commit. *)
      if not adding then add ();
      let staged = Git.work context dir ("diff" :: "--cached" :: "--name-only" :: "-z" :: "--" :: scoped) in
      if changed_among paths (Text.split staged "\000") = [] then [] else Fault.rethrow error

(** Commits the changes of the given spells, or of all, and logs an event for each. *)
let run ?db ?message context paths =
  let dir = Git_dir.of_context context in
  List.iter (check_exists context dir) paths;
  if not (Git_dir.has_repository dir) then nothing
  else
    match
      Lock.with_ dir (fun () ->
          List.iter (check_exists context dir) paths;
          let selected = if paths = [] then pending context else paths in
          Git_index.check_scope (Git_index.files dir);
          let sealed =
            if selected = [] then []
            else commit context dir selected (Option.value message ~default:"seal")
          in
          if sealed = [] then unchanged dir paths
          else
            let ranks = History.ranks dir in
            let now = Clock.now () in
            Option.iter
              (fun db -> List.iter (fun spell -> ignore (Events.log db ~now spell Events.Seal)) sealed)
              db;
            {
              commit = Option.value (Git_refs.head dir) ~default:"";
              paths = sealed;
              ranks = List.map (fun path -> (path, History.rank ranks path)) sealed;
            })
    with
    | sealed -> sealed
    | exception error -> (
        match Fault.code error with
        | Some (Not_found | State | Validation) -> Fault.rethrow error
        | _ when not (Fault.is_own error) -> Fault.rethrow error
        | _ ->
            Fault.raise_ State
              ("Could not seal spell changes: " ^ Fault.message error
             ^ ". Inspect pending changes and resolve the Git error before retrying."))
