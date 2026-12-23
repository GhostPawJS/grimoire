(** Paths that stay inside the spell root: no traversal, no symbolic links. *)

let invalid message = Fault.raise_ Fault.Validation message
let segment_pattern = "^[a-z0-9]+(-[a-z0-9]+)*$"

(** Lowercase words of ASCII letters and digits, joined by single hyphens. *)
let is_segment value =
  let size = Text.length value in
  let rec word at ~started =
    if at = size then started
    else
      match Char.unsafe_chr (Text.code value at land 255) with
      | _ when Text.code value at > 127 -> false
      | 'a' .. 'z' | '0' .. '9' -> word (at + 1) ~started:true
      | '-' -> started && word (at + 1) ~started:false
      | _ -> false
  in
  word 0 ~started:false

let check_segment value field =
  if Text.length value > 64 || not (is_segment value) then
    invalid (field ^ " must match " ^ segment_pattern ^ " and be at most 64 characters")

let check_name name = check_segment name "name"
let check_chapter chapter = check_segment chapter "chapter"

(* What releases before the strict names accepted. *)
let is_legacy_segment value =
  let size = Text.length value in
  let rec valid at =
    at = size
    || (match Text.code value at with
       | 45 | 46 | 95 -> at > 0
       | code -> (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122))
       && valid (at + 1)
  in
  size > 0 && size <= 128 && valid 0

(** Chapter and name of a spell path. *)
let parse ?(strict = false) path =
  match Text.split path "/" with
  | [ chapter; name ] when is_legacy_segment chapter && is_legacy_segment name ->
      if strict then (
        check_chapter chapter;
        check_name name);
      (chapter, name)
  | _ -> invalid "path must be exactly <chapter>/<name>, with valid directory segments"

let is_valid path =
  match Text.split path "/" with
  | [ chapter; name ] -> is_legacy_segment chapter && is_legacy_segment name
  | _ -> false

let name path = snd (parse path)

(** The root itself with links resolved; as given while it does not exist. *)
let real_root root =
  let root = Paths.absolute root in
  match Files.real_path root with
  | real -> real
  | exception error -> if Fault.system error = "ENOENT" then root else Fault.rethrow error

(** The names that lead from one folder down to [target], or [None] if it is somewhere else. *)
let way_down folder target =
  let way = Paths.relative folder target in
  match Paths.parts way with
  | ".." :: _ -> None
  | _ when Paths.is_absolute way -> None
  | parts -> Some parts

(** Resolves [path] below [root] and refuses links and special files on the way. *)
let inside root path =
  let base = real_root root in
  let target = Paths.resolve base path in
  let rec walk current = function
    | [] -> ()
    | part :: rest -> (
        let current = Paths.child current part in
        match Files.kind current with
        | Files.Missing -> ()
        | Link -> invalid ("path " ^ current ^ " resolves through a symbolic link")
        | Directory -> walk current rest
        | File when rest = [] -> ()
        | File | Other -> invalid ("path " ^ current ^ " must be a regular file or directory"))
  in
  match way_down base target with
  | None -> invalid ("path " ^ target ^ " must stay inside the root")
  | Some parts ->
      walk base parts;
      target

let spell ?strict root path =
  ignore (parse ?strict path);
  inside root path

(** The files below the paths, themselves relative to the root. Refuses anything but regular files
    and directories, before Git gets to see them. *)
let files root paths =
  let rec visit found shown absolute = function
    | Files.Missing -> found
    | File -> shown :: found
    | Directory ->
        List.fold_left
          (fun found (name, kind) -> visit found (shown ^ "/" ^ name) (Paths.child absolute name) kind)
          found (Files.entries absolute)
    | Link -> invalid ("path " ^ absolute ^ " resolves through a symbolic link")
    | Other -> invalid ("path " ^ absolute ^ " must be a regular file or directory")
  in
  List.fold_left
    (fun found path ->
      let absolute = inside root path in
      visit found path absolute (Files.kind absolute))
    [] paths

let check_files root paths = ignore (files root paths)
