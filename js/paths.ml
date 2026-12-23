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
