(** The file system, by the synchronous calls of [node:fs]. *)

type kind = Missing | File | Directory | Link | Other
type stats
type entry

type quiet = < throwIfNoEntry : bool > Js.t

external lstat : Node.fs -> string -> quiet -> stats option = "lstatSync" [@@mel.send] [@@mel.return undefined_to_opt]
external stat_quietly : Node.fs -> string -> quiet -> stats option = "statSync" [@@mel.send] [@@mel.return undefined_to_opt]
external stat : Node.fs -> string -> stats = "statSync" [@@mel.send]
external is_link : stats -> bool = "isSymbolicLink" [@@mel.send]
external is_directory : stats -> bool = "isDirectory" [@@mel.send]
external is_file : stats -> bool = "isFile" [@@mel.send]
external mode_of : stats -> int = "mode" [@@mel.get]
external size_of : stats -> int = "size" [@@mel.get]
external modified_of : stats -> float = "mtimeMs" [@@mel.get]
external stats_of_entry : entry -> stats = "%identity"
external name : entry -> string = "name" [@@mel.get]
external read_directory : Node.fs -> string -> < withFileTypes : bool > Js.t -> entry array = "readdirSync" [@@mel.send]
external read_text_ : Node.fs -> string -> string -> string = "readFileSync" [@@mel.send]
external read_blob_ : Node.fs -> string -> Blob.t = "readFileSync" [@@mel.send]
external write_text_ : Node.fs -> string -> string -> unit = "writeFileSync" [@@mel.send]
external write_blob_ : Node.fs -> string -> Blob.t -> < mode : int > Js.t -> unit = "writeFileSync" [@@mel.send]
external append_ : Node.fs -> string -> Blob.t -> unit = "appendFileSync" [@@mel.send]
external make_directories_ : Node.fs -> string -> < recursive : bool > Js.t -> unit = "mkdirSync" [@@mel.send]
external remove_ : Node.fs -> string -> < recursive : bool ; force : bool > Js.t -> unit = "rmSync" [@@mel.send]
external rename_ : Node.fs -> string -> string -> unit = "renameSync" [@@mel.send]
external copy_file_ : Node.fs -> string -> string -> unit = "copyFileSync" [@@mel.send]
external set_mode_ : Node.fs -> string -> int -> unit = "chmodSync" [@@mel.send]
external read_link_ : Node.fs -> string -> string = "readlinkSync" [@@mel.send]
external make_link_ : Node.fs -> string -> string -> unit = "symlinkSync" [@@mel.send]
external give_name_ : Node.fs -> string -> string -> unit = "linkSync" [@@mel.send]
external real_path_ : Node.fs -> string -> string = "realpathSync" [@@mel.send]
external make_temporary_ : Node.fs -> string -> string = "mkdtempSync" [@@mel.send]
external write_new : Node.fs -> string -> string -> < flag : string > Js.t -> unit = "writeFileSync" [@@mel.send]

let kind_of stats =
  if is_link stats then Link else if is_directory stats then Directory else if is_file stats then File else Other

let quiet : quiet = [%mel.obj { throwIfNoEntry = false }]

(** The kind of what is at the path itself, a link included. *)
let kind path = match lstat (Node.fs ()) path quiet with Some stats -> kind_of stats | None -> Missing

(** The kind of what the path leads to; missing as well when it cannot be told. *)
let target path =
  match stat_quietly (Node.fs ()) path quiet with Some stats -> kind_of stats | None | (exception _) -> Missing

let exists path = target path <> Missing

(** Names and kinds in a directory, sorted by their bytes. *)
let entries path =
  Array.to_list
    (Array.map
       (fun entry -> (name entry, kind_of (stats_of_entry entry)))
       (read_directory (Node.fs ()) path [%mel.obj { withFileTypes = true }]))

(** Permission bits, following links. *)
let mode path = mode_of (stat (Node.fs ()) path) land 0o7777

let size path = size_of (stat (Node.fs ()) path)

(** Milliseconds since the epoch. *)
let modified path = modified_of (stat (Node.fs ()) path)

let read_text path = read_text_ (Node.fs ()) path "utf8"
let read_blob path = read_blob_ (Node.fs ()) path
let write_text path text = write_text_ (Node.fs ()) path text
let write_blob ?(mode = 0o666) path blob = write_blob_ (Node.fs ()) path blob [%mel.obj { mode }]
let append path blob = append_ (Node.fs ()) path blob
let make_directories path = make_directories_ (Node.fs ()) path [%mel.obj { recursive = true }]

(** Removes whatever is there, links as such; nothing there is fine. *)
let remove path = remove_ (Node.fs ()) path [%mel.obj { recursive = true; force = true }]

let rename from target = rename_ (Node.fs ()) from target
let copy_file from target = copy_file_ (Node.fs ()) from target
let set_mode path mode = set_mode_ (Node.fs ()) path mode
let read_link path = read_link_ (Node.fs ()) path
let make_link target path = make_link_ (Node.fs ()) target path
let real_path path = real_path_ (Node.fs ()) path

(* The other one keeps the case of letters as given. *)
let real_name : Node.fs -> string -> string = [%mel.raw "(fs, path) => fs.realpathSync.native(path)"]

(** Whether two paths lead to the same place, also where the case of letters does not count. *)
let is_same path other = real_name (Node.fs ()) path = real_name (Node.fs ()) other

(** Creates a file that must not exist yet; [false] if it does. *)
let create_new path text =
  match write_new (Node.fs ()) path text [%mel.obj { flag = "wx" }] with
  | () -> true
  | exception error -> if Fault.system error = "EEXIST" then false else Fault.rethrow error

(** Gives a file another name, which must be free. *)
let give_name path other = give_name_ (Node.fs ()) path other

let temporary_directory : unit -> string = [%mel.raw "() => process.getBuiltinModule('node:os').tmpdir()"]

(** Creates a new private directory whose name starts with [prefix]. *)
let make_temporary prefix = make_temporary_ (Node.fs ()) (Paths.join (temporary_directory ()) prefix)
