(** Path arithmetic of Node.js. *)

external is_absolute_ : Node.path -> string -> bool = "isAbsolute" [@@mel.send]
external join_ : Node.path -> string -> string -> string = "join" [@@mel.send]
external resolve_ : Node.path -> string -> string -> string = "resolve" [@@mel.send]
external relative_ : Node.path -> string -> string -> string = "relative" [@@mel.send]
external dirname_ : Node.path -> string -> string = "dirname" [@@mel.send]
external basename_ : Node.path -> string -> string = "basename" [@@mel.send]

let is_absolute path = is_absolute_ (Node.path ()) path
let join base path = join_ (Node.path ()) base path

(** [path] seen from [base]. *)
let resolve base path = resolve_ (Node.path ()) base path

let absolute path = resolve "" path
let relative from target = relative_ (Node.path ()) from target
let dirname path = dirname_ (Node.path ()) path
let basename path = basename_ (Node.path ()) path

(* {1 Separators} *)

external separator : Node.path -> string = "sep" [@@mel.get]

(** Whether paths are those of Windows. *)
let is_windows () = separator (Node.path ()) = "\\"

(** The names that a path consists of, one that {!relative} answers for instance. *)
let parts path = List.filter (( <> ) "") (Text.split path (separator (Node.path ())))

(** The path of something in a folder. *)
let child folder name =
  let separator = separator (Node.path ()) in
  if Text.ends_with folder separator then folder ^ name else folder ^ separator ^ name

let is_special : string -> bool = [%mel.raw {|name => /[\\:]|[. ]$/.test(name)|}]

(** Whether a name between slashes is one name here as well. On Windows, others may lead to another
    folder, drive or stream. *)
let is_one_name name = name = "." || name = ".." || (not (is_windows ())) || not (is_special name)
