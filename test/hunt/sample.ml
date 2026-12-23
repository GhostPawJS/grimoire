(** What the suites share: folders of their own, spells, and Git without anybody's configuration. *)

open Grimoire_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let day = 86_400_000.
let start = 1_750_000_000_000.

let () =
  List.iter
    (fun (name, value) -> Unix.putenv name value)
    [
      ("GIT_CONFIG_GLOBAL", "/dev/null"); ("GIT_CONFIG_NOSYSTEM", "1"); ("COPYFILE_DISABLE", "1"); ("GIT_AUTHOR_NAME", "hunt");
      ("GIT_AUTHOR_EMAIL", "hunt@example.invalid"); ("GIT_COMMITTER_NAME", "hunt");
      ("GIT_COMMITTER_EMAIL", "hunt@example.invalid");
    ]

let prefix = "grimoire-hunt-"

(* Not the removal of the engine, which is what some suites test. It takes nothing but a folder that
   [with_folder] made, and never follows a link. *)
let clean_up folder =
  if not (String.starts_with ~prefix (Filename.basename folder)) then invalid_arg folder;
  let rec remove path =
    match (Unix.lstat path).st_kind with
    | S_DIR ->
        Array.iter (fun name -> remove (Filename.concat path name)) (Sys.readdir path);
        Unix.rmdir path
    | _ -> Unix.unlink path
  in
  remove folder

(** A folder that is gone afterwards; its path contains no link. It lies some levels deep in one of
    its own, so that the [..] of hostile paths and links lead to nothing that belongs to others. *)
let with_folder run =
  let own = Unix.realpath (Filename.temp_dir prefix "") in
  Fun.protect ~finally:(fun () -> clean_up own) (fun () ->
      let folder = own ^ "/1/2/3/4/5/6" in
      Files.make_directories folder;
      run folder)

let with_root run =
  with_folder (fun folder ->
      let context = { Git.root = folder ^ "/root"; git_dir = None } in
      Schema.prepare_root context;
      run context)

let with_db run =
  let db = Db.open_write Opening.memory in
  Schema.ensure db;
  Fun.protect ~finally:(fun () -> Db.close db) (fun () -> run db)

let skill ?(description = "Verify the build before release") ?(body = "# Release\n\nRun the tests.") name =
  Printf.sprintf "---\nname: %s\ndescription: %s\n---\n%s\n" name description body

let inscribe ?db ?force ?(chapter = "general") context name content =
  (Keeper.inscribe ?db ?force ~chapter context ~name content).spell

(** Everything below a folder: links with their targets, files with their contents and modes. *)
let tree folder =
  let rec visit path =
    List.concat_map
      (fun (name, (kind : Files.kind)) ->
        let shown = if path = "" then name else path ^ "/" ^ name in
        let full = folder ^ "/" ^ shown in
        match kind with
        | Directory -> (shown ^ "/", "") :: visit shown
        | Link -> [ (shown, "-> " ^ Files.read_link full) ]
        | File -> [ (shown, (if Files.mode full land 0o100 <> 0 then "x " else "- ") ^ Files.read_blob full) ]
        | Other | Missing -> [ (shown, "?") ])
      (Files.entries (folder ^ "/" ^ path))
  in
  List.sort compare (visit "")

let refused run = match run () with _ -> "" | exception error -> Fault.message error

(** Runs a program and answers what it prints; it must succeed. *)
let shell program arguments =
  let channel = Unix.open_process_args_in program (Array.of_list (program :: arguments)) in
  let out = In_channel.input_all channel in
  if Unix.close_process_in channel <> WEXITED 0 then failwith (String.concat " " (program :: arguments));
  out

let git (context : Git.context) arguments =
  shell "git" ("--git-dir" :: Git_dir.of_context context :: "--work-tree" :: context.root :: arguments)
