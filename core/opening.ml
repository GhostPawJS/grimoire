(** Where the command line and the MCP server find their state, and how they open it. *)

exception Refused of { code : string; message : string }

let refuse ?(code = "usage_error") message = raise (Refused { code; message })

type options = { db : string option; root : string option; git_dir : string option }

let anywhere = { db = None; root = None; git_dir = None }
let memory = ":memory:"

(** An environment variable; empty means unset. *)
let setting name = match Host.env name with Some "" | None -> None | found -> found

let first options = List.find_map Fun.id options
let home name = Paths.join (Host.home ()) (".ghostpaw/" ^ name)

let database options =
  Option.value (first [ options.db; setting "GHOSTPAW_GRIMOIRE_DB" ]) ~default:(home "grimoire.db")

let root options =
  let beside_database () =
    match setting "GHOSTPAW_GRIMOIRE_DB" with
    | Some path when path <> memory -> Paths.join (Paths.dirname (Paths.absolute path)) "grimoire"
    | _ -> home "grimoire"
  in
  Paths.absolute
    (match first [ options.root; setting "GHOSTPAW_GRIMOIRE_ROOT" ] with
    | Some root -> root
    | None -> beside_database ())

let given_git_dir options = first [ options.git_dir; setting "GHOSTPAW_GRIMOIRE_GIT_DIR" ]

(** Where the history would be, without moving a legacy one. *)
let git_dir options =
  match given_git_dir options with
  | Some dir -> Paths.absolute dir
  | None -> Paths.resolve (root options) Git_dir.name

(* {1 The default database} *)

let must_be_explicit () = Host.env "GHOSTPAW_GRIMOIRE_REQUIRE_EXPLICIT" = Some "1"
let is_default options = options.db = None && setting "GHOSTPAW_GRIMOIRE_DB" = None

(** Refuses the default database if the user wants it named. *)
let check_default options =
  if is_default options && must_be_explicit () then
    refuse
      "--db/GHOSTPAW_GRIMOIRE_DB required; --root/GHOSTPAW_GRIMOIRE_ROOT, \
       --git-dir/GHOSTPAW_GRIMOIRE_GIT_DIR."

let[@tail_mod_cons] rec before_separator = function
  | [] | "--" :: _ -> []
  | token :: rest -> token :: before_separator rest

(** Tells the user which database an implicit path led to. *)
let notice options argv =
  check_default options;
  let is_quiet =
    Host.env "GHOSTPAW_QUIET" = Some "1"
    || List.exists (fun token -> token = "-q" || token = "--quiet") (before_separator argv)
  in
  if is_default options && not is_quiet then
    Host.err ("using default db " ^ database options ^ "\n")

(* {1 Opening} *)

let make_folder path =
  let folder = Paths.dirname path in
  match Files.make_directories folder with
  | () -> ()
  | exception error when Fault.is_own error ->
      let reason =
        match Fault.system error with
        | "ENOTDIR" | "EEXIST" -> "a path component is not a directory"
        | "EACCES" | "EPERM" -> "permission denied"
        | "EROFS" -> "read-only file system"
        | "" -> "UNKNOWN"
        | code -> code
      in
      refuse ("Cannot create database directory " ^ folder ^ ": " ^ reason)

let closing db run =
  match run () with
  | value -> value
  | exception error ->
      (try Db.close db with error when Fault.is_own error -> ());
      Fault.rethrow error

let open_database path =
  if path <> memory then make_folder path;
  let db = Db.open_write path in
  closing db (fun () ->
      if path = memory then Db.exec db ("PRAGMA busy_timeout=" ^ Patience.timeout)
      else (
        Db.be_patient db;
        Patience.run (Db.exec db) (fun () -> Db.exec db "PRAGMA journal_mode=WAL"));
      Schema.ensure db;
      db)

let context options db dir : Tools.context =
  {
    repository = { root = root options; git_dir = Some dir };
    db = Some db;
    has_own_git_dir = given_git_dir options <> None;
  }

(** Uses a prepared database, creating what is missing of the root. *)
let on_database options db =
  let root = root options in
  let dir = Git_dir.resolve root (given_git_dir options) in
  Schema.prepare_root { root; git_dir = Some dir };
  context options db dir

(** Opens the state for any tool, creating what is missing. *)
let open_ options =
  let db = open_database (database options) in
  closing db (fun () -> on_database options db)

(** Looks at existing state as it is. *)
let view options db = context options db (git_dir options)

(** Opens existing state without changing anything. *)
let open_read options =
  let db = Db.open_read (database options) in
  closing db (fun () -> view options db)

let close (context : Tools.context) = Option.iter Db.close context.db
