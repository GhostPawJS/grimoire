(** Restoring a spell from an earlier commit, as a new one. *)

let is_reference text =
  let size = Text.length text in
  let rec check at =
    at = size
    ||
    let code = Text.code text at in
    ((code >= 48 && code <= 57) || (code >= 97 && code <= 102)) && check (at + 1)
  in
  size >= 4 && size <= 40 && check 0

(* The full hash of a reference that leads to a commit. *)
let resolve dir reference commits =
  if List.exists (fun (commit : History_log.commit) -> commit.hash = reference) commits then reference
  else
    match Text.split (Text.trim (Blob.text (Git.query dir [ "rev-parse"; reference; reference ^ "^{commit}" ]))) "\n" with
    | hash :: _ -> hash
    | [] -> reference

(* What the spell was called in the commit [hash]. *)
let name_in commits path hash =
  let rec follow path = function
    | [] -> path
    | (commit : History_log.commit) :: _ when commit.hash = hash -> path
    | commit :: rest -> (
        match History.move commit.subject with
        | Some (from, target) when target = path -> follow from rest
        | _ -> follow path rest)
  in
  follow path commits

type file = { mode : string; hash : string; name : string }

(* "<mode> <type> <hash>\t<name>" *)
let read_file line =
  match Text.index line "\t" with
  | None -> None
  | Some at -> (
      match Text.split (Text.sub line 0 at) " " with
      | [ mode; _; hash ] -> Some { mode; hash; name = Text.from line (at + 1) }
      | _ -> None)

let is_plain file =
  (file.mode = "100644" || file.mode = "100755")
  && List.for_all
       (function "" | "." | ".." -> false | name -> Paths.is_one_name name)
       (Text.split file.name "/")

(* The files of the spell with their contents, or [None] if some cannot be restored. *)
let read_files dir hash path =
  let out = Blob.text (Git.query dir [ "ls-tree"; "-r"; "-z"; hash; "--"; path ^ "/" ]) in
  let files = List.filter_map read_file (Text.split out "\000") in
  if files = [] || not (List.for_all is_plain files) then None
  else
    let contents = Git_objects.read dir (List.map (fun file -> file.hash ^ "\n") files) in
    if List.exists Option.is_none contents then None
    else
      let inner file = Text.from file.name (Text.length path + 1) in
      Some (List.map2 (fun file content -> (inner file, file.mode = "100755", Option.get content)) files contents)

let write folder name ~is_renamed (file, is_program, content) =
  let target = folder ^ "/" ^ file in
  Files.make_directories (Paths.dirname target);
  let content =
    if file = "SKILL.md" && is_renamed then
      match Skill_md.parse (Blob.text content) with
      | Ok { frontmatter; body } -> Blob.of_text (Skill_md.print { frontmatter with name } body)
      | Error _ -> content
    else content
  in
  Files.write_blob ~mode:(if is_program then 0o755 else 0o644) target content

let restore (context : Git.context) dir path reference =
  let commits = History.commits dir in
  let hash = resolve dir reference commits in
  let before = name_in commits path hash in
  match read_files dir hash before with
  | None -> false
  | Some files ->
      Safe_path.check_files context.root [ path ];
      let folder = Paths.join context.root path in
      Files.remove folder;
      List.iter (write folder (Safe_path.name path) ~is_renamed:(before <> path)) files;
      true

(** Whether the spell could be restored from the commit. *)
let run (context : Git.context) path reference =
  let dir = Git_dir.of_context context in
  Lock.with_ dir (fun () ->
      is_reference reference
      && (ignore (Safe_path.spell context.root path);
          Git_dir.has_repository dir)
      && (Git_index.check_scope (Git_index.ask context dir);
          Safe_path.check_elsewhere context.root [ path ];
          match restore context dir path reference with
          | restored -> restored
          | exception error when Fault.is_own error -> false)
      && (let message = "rollback " ^ path ^ " to " ^ reference ^ "\n\nGrimoire-Rollback: " ^ reference in
          ignore (Seal.run ~message context [ path ]);
          true))
