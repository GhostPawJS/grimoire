(** Preparing a database and a spell root. *)

let parts =
  [ Events.install; Notes.install; Health.install; Drafts.install; Provenance.install; Registry.install ]

let c_count = Db.col 0 "count"

let is_installed db =
  Db.one db
    "SELECT count(*) AS count FROM sqlite_master WHERE name IN ('spell_events', 'idx_events_spell', \
     'idx_events_ts', 'spell_notes', 'idx_notes_status', 'grimoire_health', 'spell_drafts', \
     'idx_drafts_status', 'spell_provenance', 'scout_index', 'idx_scout_search')"
    [] (fun row -> Db.int row c_count)
  = Some 11

(** Creates whatever is missing, as part of the caller's transaction if there is one. *)
let ensure db =
  let install () = List.iter (fun install -> install db) parts in
  if not (is_installed db) then if Db.is_idle db then Db.transaction db install else install ()

(** Makes the folders and the repository of a root. *)
let prepare_root (context : Git.context) =
  Files.make_directories context.root;
  Files.make_directories (Safe_path.inside context.root Defaults.chapter);
  if Git.is_available () then
    let dir = Git_dir.of_context context in
    (* Without a commit, another process may still be creating the repository. *)
    if Git_refs.head dir = None && Git.is_running () then
      Lock.with_ dir (fun () ->
          if not (Files.exists (Safe_path.inside dir "HEAD")) then (
            Git_dir.create dir;
            Git.commit context dir "init" [ "--allow-empty" ]))

let prepare ?db context =
  Option.iter ensure db;
  prepare_root context
