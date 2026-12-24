(** Changes to the spell folders themselves, each recorded in the history. *)

(** Runs [body] alone on the repository, after making sure that it tracks nothing but spells. The
    Git directory comes with whether there is a repository in it. *)
let exclusively (context : Git.context) body =
  let dir = Git_dir.of_context context in
  Lock.with_ dir (fun () ->
      let has_repository = Git_dir.has_repository dir in
      if has_repository then Git_index.check_scope (Git_index.ask context dir);
      body dir has_repository)

let is_tracked dir spell = Git_index.below (Git_index.files dir) spell <> []
let log db spell kind = Option.iter (fun db -> ignore (Events.log db ~now:(Clock.now ()) spell kind)) db

let conflict path = Fault.raise_ Conflict path

(* {1 Writing} *)

let check_valid ~strict content =
  let report = Skill_md.validate ~strict content in
  if report.errors <> [] then
    Fault.raise_ Validation ("Invalid SKILL.md content: " ^ Text.concat "; " report.errors)

(** Replaces the SKILL.md of a spell and leaves sealing it to the caller. *)
let update ?(strict = false) (context : Git.context) path content =
  exclusively context (fun dir _ ->
      check_valid ~strict content;
      Spell.check_exists context.root path;
      Files.write_text (Spell.file (Paths.join context.root path)) content;
      Write_state.record dir path content)

type duplicate = { existing : string; similarity : float }

(** Other spells with a similar description. *)
let duplicates root path description =
  let wanted = Trigrams.of_text description in
  List.filter_map
    (fun (place : Spell.place) ->
      if place.path = path then None
      else
        match Skill_md.parse (Spell.content root place.path) with
        | Ok { frontmatter; _ } ->
            let similarity = Trigrams.similarity wanted (Trigrams.of_text frontmatter.description) in
            if similarity >= Defaults.routing_threshold then Some { existing = place.path; similarity } else None
        | Error _ -> None
        | exception error when Fault.is_own error -> None)
    (Spell.discover root)

type inscription = { spell : Spell.t; warnings : duplicate list; no_op : bool }

let is_committed dir has_repository path content =
  (not has_repository)
  ||
  match Write_state.committed dir [ path ] with
  | [ Some committed ] -> Text.trim (Blob.text committed) = Text.trim content
  | _ -> false

(** Creates a spell and seals it; [force] replaces one that exists. *)
let inscribe ?db ?now ?(strict = false) ?(force = false) ?(chapter = Defaults.chapter) (context : Git.context)
    ~name content =
  Exact.demand_time ?db now;
  exclusively context (fun dir has_repository ->
      check_valid ~strict content;
      let description =
        match Skill_md.parse content with
        | Ok { frontmatter; _ } when frontmatter.name = name -> frontmatter.description
        | _ ->
            Fault.raise_ Validation
              "Frontmatter name must match the spell name. Change the name or content and retry."
      in
      Safe_path.check_chapter chapter;
      Safe_path.check_name name;
      let path = chapter ^ "/" ^ name in
      let folder = Safe_path.inside context.root path in
      let kind = Files.kind folder in
      if kind <> Missing && not force then conflict path;
      let file = if kind = File then Spell.file folder else Safe_path.inside context.root (Spell.file path) in
      let is_same =
        kind = Directory && Files.exists file
        && Files.read_text file = content
        && is_committed dir has_repository path content
      in
      if is_same then { spell = Spell.get context path; warnings = []; no_op = true }
      else (
        if kind = File then Files.remove folder;
        Files.make_directories folder;
        Files.write_text file content;
        Write_state.record dir path content;
        let warnings = duplicates context.root path description in
        if Git.is_available () then ignore (Seal.run ?db ~message:("inscribe " ^ path) context [ path ]);
        let finish () =
          Option.iter
            (fun db ->
              ignore (Events.log db ~now:(Option.value now ~default:(Clock.now ())) path Events.Inscribe))
            db;
          { spell = Spell.get context path; warnings; no_op = false }
        in
        match db with Some db -> Db.transaction db finish | None -> finish ()))

(* {1 Moving and removing} *)

let checkpoint context dir has_repository paths message =
  if has_repository then Seal.checkpoint context dir paths message

(* A spell that comes from another place of this library is no longer what its source offers. *)
let detach db path =
  Option.iter
    (fun db ->
      ignore (try Provenance.try_update db path Provenance.local with error when Fault.is_own error -> false))
    db

(* Gives the front matter of a moved spell its new name, and leaves the rest as it is written. *)
let rename_field content name =
  let rename line =
    let key =
      List.find_opt (Text.starts_with line) [ "name"; "\"name\""; "'name'" ]
    in
    match key with
    | None -> line
    | Some key ->
        let size = Text.length key in
        let rec colon at =
          if at >= Text.length line then None
          else match Text.code line at with 32 | 9 -> colon (at + 1) | 58 -> Some at | _ -> None
        in
        (match colon size with
        | None -> line
        | Some at ->
            let rest = Text.from line at in
            let ending = match Text.index rest "\r" with Some at -> Text.from rest at | None -> "" in
            Text.sub line 0 (at + 1) ^ " " ^ name ^ ending)
  in
  match Text.index (Text.from content 3) "\n---" with
  | None -> content
  | Some size ->
      let head = Text.sub content 0 (size + 3) in
      Text.concat "\n" (List.map rename (Text.split head "\n")) ^ Text.from content (size + 3)

(* Whether both paths lead to one folder, as [Ops/x] and [ops/x] do on some file systems. *)
let is_same_folder a b = a = b || (Files.exists b && Files.is_same a b)

let check_elsewhere root has_repository paths = if has_repository then Safe_path.check_elsewhere root paths

(* Makes room for a spell. *)
let clear ~force source target path =
  if Files.exists target then (
    if (not force) || is_same_folder source target then conflict path;
    Files.remove target)

let move ?db ?(force = false) (context : Git.context) source target =
  let root = context.root in
  exclusively context (fun dir has_repository ->
      Safe_path.check_files root [ source; target ];
      Spell.check_exists root source;
      let from = Safe_path.spell root source and into = Safe_path.spell ~strict:true root target in
      (* A file that cannot be read stops the move before anything makes room for it. *)
      let content = Files.read_text (Spell.file from) in
      check_elsewhere root has_repository [ source; target ];
      clear ~force from into target;
      Folder.move from into;
      let name = Safe_path.name target in
      let file = Spell.file into in
      if Result.is_ok (Skill_md.parse content) && Safe_path.name source <> name then
        Files.write_text file (rename_field content name);
      checkpoint context dir has_repository [ source; target ] ("move " ^ source ^ " -> " ^ target);
      detach db target;
      log db target Events.Move)

let shelved path = ".shelved/" ^ path

let shelve ?db (context : Git.context) path =
  let root = context.root in
  exclusively context (fun dir has_repository ->
      Safe_path.check_files root [ path ];
      Spell.check_exists root path;
      check_elsewhere root has_repository [ path ];
      Folder.move (Safe_path.spell root path) (Safe_path.inside root (shelved path));
      checkpoint context dir has_repository [ path; shelved path ] ("shelve " ^ path);
      log db path Events.Shelve;
      shelved path)

let unshelve ?db ?(force = false) (context : Git.context) path =
  let root = context.root in
  exclusively context (fun dir has_repository ->
      let target = Safe_path.spell ~strict:true root path in
      Safe_path.check_files root [ shelved path; path ];
      let source = Safe_path.inside root (shelved path) in
      if not (Files.exists source) then
        Fault.raise_ Not_found ("Shelved spell not found: " ^ shelved path);
      check_elsewhere root has_repository [ shelved path; path ];
      clear ~force source target path;
      Folder.move source target;
      checkpoint context dir has_repository [ path; shelved path ] ("unshelve " ^ path);
      detach db path;
      log db path Events.Unshelve;
      path)

let delete ?db (context : Git.context) path =
  let root = context.root in
  exclusively context (fun dir has_repository ->
      let folder = Safe_path.spell root path in
      Safe_path.check_files root [ path ];
      if Files.exists folder || not (has_repository && is_tracked dir path) then Spell.check_exists root path;
      check_elsewhere root has_repository [ path ];
      Files.remove folder;
      checkpoint context dir has_repository [ path ] ("delete " ^ path);
      Option.iter
        (fun db ->
          Db.run db "DELETE FROM spell_events WHERE spell = ?" [ Db.of_text path ];
          ignore (try Provenance.try_delete db path with error when Fault.is_own error -> false))
        db)
