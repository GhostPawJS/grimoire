(** Path arithmetic of Node.js on POSIX systems, without looking at the file system. *)

let normalize path =
  let absolute = String.starts_with ~prefix:"/" path in
  let add parts = function
    | "" | "." -> parts
    | ".." -> (
        match parts with
        | [] when absolute -> []
        | [] | ".." :: _ -> ".." :: parts
        | _ :: rest -> rest)
    | part -> part :: parts
  in
  let joined = String.concat "/" (List.rev (List.fold_left add [] (String.split_on_char '/' path))) in
  if absolute then "/" ^ joined else if joined = "" then "." else joined

let is_absolute path = String.starts_with ~prefix:"/" path

(** The bytes that the system's current directory is made of. *)
external current : unit -> string = "grimoire_cwd"

let absolute path = normalize (if is_absolute path then path else current () ^ "/" ^ path)

(** [Node's join], which keeps a trailing slash. *)
let join base path =
  let whole = if base = "" then path else if path = "" then base else base ^ "/" ^ path in
  let clean = normalize whole in
  if clean <> "/" && String.ends_with ~suffix:"/" whole then clean ^ "/" else clean

(** [path] seen from [base]. *)
let resolve base path = if is_absolute path then normalize path else absolute (base ^ "/" ^ path)

let dirname path =
  let rec trim at = if at > 1 && path.[at - 1] = '/' then trim (at - 1) else at in
  let size = trim (String.length path) in
  match String.rindex_from_opt path (size - 1) '/' with
  | None | (exception Invalid_argument _) -> "."
  | Some 0 -> "/"
  | Some at -> String.sub path 0 (trim at)

let basename path =
  match List.rev (List.filter (( <> ) "") (String.split_on_char '/' path)) with
  | last :: _ -> last
  | [] -> ""

(** The way from one path to another. *)
let relative from target =
  let parts path = List.filter (( <> ) "") (String.split_on_char '/' (absolute path)) in
  let rec apart = function
    | a :: from, b :: target when String.equal a b -> apart (from, target)
    | rest -> rest
  in
  let up, down = apart (parts from, parts target) in
  String.concat "/" (List.map (fun _ -> "..") up @ down)

(* {1 Separators} *)

(** Whether paths are those of Windows. *)
let is_windows () = false

(** The names that a path consists of, one that {!relative} answers for instance. *)
let parts path = List.filter (( <> ) "") (String.split_on_char '/' path)

(** The path of something in a folder. *)
let child folder name = if String.ends_with ~suffix:"/" folder then folder ^ name else folder ^ "/" ^ name

(** Whether a name between slashes is one name here as well. On Windows, others may lead to another
    folder, drive or stream. *)
let is_one_name (_ : string) = true
