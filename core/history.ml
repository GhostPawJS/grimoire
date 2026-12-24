(** What the commits say about each spell. *)

type entry = { hash : string; subject : string; date : string; files : string list }

(* {1 Moves} *)

(* The two paths of a text that starts with [move FROM -> TO], and what follows them. *)
let read_move text =
  if not (Text.starts_with text "move ") then None
  else
    let word at =
      let size = Text.length text in
      let rec stop at = if at < size && not (Text.is_blank (Text.sub text at 1)) then stop (at + 1) else at in
      let stop = stop at in
      if stop = at then None else Some (Text.sub text at (stop - at), stop)
    in
    match word 5 with
    | Some (from, stop) when Text.starts_with (Text.from text stop) " -> " -> (
        match word (stop + 4) with
        | Some (target, stop) -> Some (from, target, Text.from text stop)
        | None -> None)
    | _ -> None

(** The move that a commit with this subject recorded. *)
let move subject = match read_move subject with Some (from, target, "") -> Some (from, target) | _ -> None

(* {1 Ranks} *)

let spell_of file = match Text.split file "/" with a :: b :: _ -> a ^ "/" ^ b | _ -> file

(** How many commits changed each spell, under its present name; the most recent ones first. Moves
    and rollbacks do not count. *)
let count commits =
  let counts = Tbl.create () and aliases = Tbl.create () in
  let present path = Option.value (Tbl.find aliases path) ~default:path in
  let follow (change : History_log.change) =
    let target = Option.value change.second ~default:change.first in
    (match change.second with
    | Some second when Text.starts_with change.status "R" ->
        let source = spell_of change.first in
        let target = present (spell_of second) in
        if not (source = target && Tbl.mem aliases source) then (
          Tbl.set aliases source target;
          List.iter
            (fun path -> if Tbl.find aliases path = Some source then Tbl.set aliases path target)
            (Tbl.keys aliases))
    | _ -> ());
    present (spell_of target)
  in
  List.iter
    (fun (commit : History_log.commit) ->
      match read_move commit.subject with
      | Some (from, target, _) ->
          Tbl.set aliases from (present target);
          Tbl.set aliases target ""
      | None ->
          let touched = List.map follow commit.changes in
          if not (Text.contains (commit.subject ^ "\n" ^ commit.body) "Grimoire-Rollback:") then
            let seen = Tbl.create () in
            List.iter
              (fun path ->
                if (not (Tbl.mem seen path)) && (not (Text.starts_with path ".")) && Text.contains path "/" then (
                  Tbl.set seen path ();
                  Tbl.set counts path (1 + Option.value (Tbl.find counts path) ~default:0)))
              touched)
    commits;
  counts

let no_ranks : (string, int) Tbl.t = Tbl.create ()
let counted = ref ([], no_ranks)

(** The ranks of all spells of a repository; none if Git cannot tell. *)
let ranks dir =
  if not (Git.is_available ()) then no_ranks
  else
    match History_log.commits dir with
    | exception error when Fault.is_own error -> no_ranks
    | commits ->
        let known, counts = !counted in
        if known == commits then counts
        else
          let counts = count commits in
          counted := (commits, counts);
          counts

(** The same for a root; none if it is unclear where its history is. *)
let ranks_of context =
  if not (Git.is_available ()) then no_ranks
  else match Git_dir.of_context context with dir -> ranks dir | exception error when Fault.is_own error -> no_ranks

let rank ranks path = Option.value (Tbl.find ranks path) ~default:0

(* {1 Entries} *)

let entry (commit : History_log.commit) =
  {
    hash = commit.hash;
    subject = commit.subject;
    date = commit.date;
    files =
      List.map
        (fun (change : History_log.change) -> Option.value change.second ~default:change.first)
        commit.changes;
  }

let touches path entry = List.exists (fun file -> Text.starts_with file (path ^ "/")) entry.files

let commits dir =
  if not (Git.is_available ()) then []
  else match History_log.commits dir with commits -> commits | exception error when Fault.is_own error -> []

(** All commits, or those that a spell went through under any of its names; newest first. *)
let entries ?path dir =
  let commits = commits dir in
  match path with
  | None | Some "" -> List.map entry commits
  | Some path ->
      let rec follow path found = function
        | [] -> List.rev found
        | commit :: rest -> (
            let entry = entry commit in
            match move entry.subject with
            | Some (from, target) when target = path -> follow from (entry :: found) rest
            | _ -> follow path (if touches path entry then entry :: found else found) rest)
      in
      follow path [] commits

(** The same for a root; none if it is unclear where its history is. *)
let entries_of ?path context =
  match Git_dir.of_context context with dir -> entries ?path dir | exception error when Fault.is_own error -> []
