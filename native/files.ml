(** The file system. Failures raise {!Fault.System} with the wording of Node.js. *)

type kind = Missing | File | Directory | Link | Other

(* The stubs raise errors that this module registers. *)
let _ : exn -> string = Fault.message

external status : string -> follow:bool -> int = "grimoire_file_status"
external real_path : string -> string = "grimoire_realpath"

(** Whether two paths lead to the same place, also where the case of letters does not count. *)
let is_same path other = String.equal (real_path path) (real_path other)

external scan : string -> (string * int) array = "grimoire_scan"
external read : string -> string = "grimoire_read_file"
external write_with : string -> string -> int -> unit = "grimoire_write_file"
external mkdir : string -> int -> string = "grimoire_mkdir"
external remove_file : string -> unit = "grimoire_unlink"
external remove_directory : string -> unit = "grimoire_rmdir"
external rename : string -> string -> unit = "grimoire_rename"
external copy_file : string -> string -> unit = "grimoire_copy_file"
external read_link : string -> string = "grimoire_readlink"
external make_link : string -> string -> unit = "grimoire_symlink"
external set_mode : string -> int -> unit = "grimoire_chmod"

(** Permission bits, following links. *)
external mode : string -> int = "grimoire_file_mode"

(** Milliseconds since the epoch. *)
external modified : string -> float = "grimoire_modified"

external size : string -> int = "grimoire_file_size"
external append : string -> Blob.t -> unit = "grimoire_append"
external temporary : string -> string = "grimoire_mkdtemp"

(** Creates a file that must not exist yet; [false] if it does. *)
external create_new : string -> string -> bool = "grimoire_create_new"

(** Gives a file another name, which must be free. *)
external give_name : string -> string -> unit = "grimoire_link"

let kinds = [| Missing; File; Directory; Link; Other |]

(** The kind of what is at the path itself, a link included. *)
let kind path = kinds.(status path ~follow:false)

(** The kind of what the path leads to; missing as well when it cannot be told. *)
let target path =
  match status path ~follow:true with kind -> kinds.(kind) | exception error when Fault.is_own error -> Missing

let exists path = target path <> Missing

(** Names and kinds in a directory, sorted by their bytes. *)
let entries path =
  let found = scan path in
  Array.sort (fun (a, _) (b, _) -> String.compare a b) found;
  Array.to_list (Array.map (fun (name, kind) -> (Unicode.of_bytes name, kinds.(kind))) found)

let read_blob path : Blob.t = read path
let read_text path = Unicode.of_bytes (read path)
let write_blob ?(mode = 0o666) path (blob : Blob.t) = write_with path blob mode
let write_text path text = write_with path (Unicode.well_formed text) 0o666

let rec make_directories path =
  match mkdir path 0o777 with
  | "" -> ()
  | "ENOENT" when Paths.dirname path <> path ->
      make_directories (Paths.dirname path);
      make_directories path
  | code ->
      if target path <> Directory then
        raise
          (Fault.System
             ( code,
               code ^ ": "
               ^ (match code with
                 | "EEXIST" -> "file already exists"
                 | "ENOTDIR" -> "not a directory"
                 | "EACCES" -> "permission denied"
                 | "EROFS" -> "read-only file system"
                 | "ENOSPC" -> "no space left on device"
                 | _ -> "operation failed")
               ^ ", mkdir '" ^ path ^ "'" ))

(** Removes whatever is there, links as such; nothing there is fine. *)
let rec remove path =
  match kind path with
  | Missing -> ()
  | Directory ->
      Array.iter (fun (name, _) -> remove (path ^ "/" ^ name)) (scan path);
      remove_directory path
  | File | Link | Other -> ( try remove_file path with Fault.System ("ENOENT", _) -> ())

let temporary_directory () =
  let named name = match Sys.getenv_opt name with Some "" | None -> None | found -> found in
  let path = List.find_map named [ "TMPDIR"; "TMP"; "TEMP" ] in
  let path = Option.value path ~default:"/tmp" in
  let size = String.length path in
  if size > 1 && path.[size - 1] = '/' then String.sub path 0 (size - 1) else path

(** Creates a new private directory whose name starts with [prefix]. *)
let make_temporary prefix = temporary (temporary_directory () ^ "/" ^ prefix ^ "XXXXXX")
