(** Where the history of a spell root is kept. *)

let name = ".grimoire-git"
let own root = Safe_path.inside root name

(* The work tree that the repository was made for, or else every committed file has to exist here. *)
let belongs_to legacy root =
  let configured =
    match Git.query legacy [ "config"; "--get"; "core.worktree" ] with
    | out -> Text.trim (Blob.text out)
    | exception error when Fault.is_own error -> ""
  in
  if configured <> "" then Paths.resolve legacy configured = Paths.absolute root
  else
    Blob.text (Git.query legacy [ "ls-tree"; "-r"; "--name-only"; "HEAD" ])
    |> Text.trim
    |> fun files ->
    Text.split files "\n"
    |> List.for_all (fun file ->
           file = ""
           ||
           match Safe_path.inside root file with
           | path -> Files.exists path
           | exception error when Fault.is_own error -> false)

let is_safe legacy root =
  match
    let belongs = belongs_to legacy root in
    if belongs then Git_index.check_scope (Git_index.files legacy);
    belongs
  with
  | belongs -> belongs
  | exception error when Fault.is_own error -> false

(* Releases before 0.5 kept the history beside the root. *)
let migrate legacy destination root =
  Lock.with_ legacy (fun () ->
      if (not (Files.exists destination)) && is_safe legacy root then (
        Folder.copy ~keep:(fun name _ -> name <> "grimoire.lock" && name <> "grimoire.lock.takeover") legacy destination;
        Files.write_text (Paths.join legacy "MIGRATED_TO") (destination ^ "\n")))

(** The Git directory of a root, moving a legacy one into the root first. *)
let resolve root = function
  | Some given -> (
      let explicit = Paths.absolute given in
      (* A store that was copied into this root leads to the copy, so that callers who name it and
         callers who do not keep writing to the same one. *)
      let destination = own root in
      match Files.read_text (Paths.join explicit "MIGRATED_TO") with
      | text when Text.trim text = destination -> destination
      | _ -> explicit
      | exception error when Fault.is_own error -> explicit)
  | None ->
      let destination = own root in
      let legacy = Paths.resolve root ("../" ^ name) in
      if (not (Files.exists destination)) && Files.kind legacy = Directory then
        migrate legacy destination root;
      destination

let of_context (context : Git.context) = resolve context.root context.git_dir

(** Whether there is a repository to work with. *)
let has_repository dir = Git.is_available () && Files.exists (Safe_path.inside dir "HEAD")

(** Creates an empty repository. *)
let create dir =
  ignore (Git.start [ "init"; "--bare"; "--quiet"; "--"; dir ]);
  Files.make_directories (Paths.join dir "info");
  Files.write_text (Paths.join dir "info/exclude") ("/" ^ name ^ "/\n")
