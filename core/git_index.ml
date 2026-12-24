(** Git's index, read without running Git: which files it tracks. *)

let number blob at =
  (Blob.byte blob at lsl 24) lor (Blob.byte blob (at + 1) lsl 16) lor (Blob.byte blob (at + 2) lsl 8)
  lor Blob.byte blob (at + 3)

let rec find_zero blob at =
  if at >= Blob.length blob then Fault.other "Unexpected end"
  else if Blob.byte blob at = 0 then at
  else find_zero blob (at + 1)

(* Entries start with 62 bytes of fixed size, or 64 with extended flags. *)
let entry_head blob at = if Blob.byte blob (at + 60) land 0x40 <> 0 then 64 else 62

(* Versions 2 and 3 pad entries to a multiple of eight bytes. *)
let read_plain blob count visit =
  let rec go left at =
    if left = 0 then at
    else
      let start = at + entry_head blob at in
      let stop = find_zero blob start in
      visit (Blob.sub blob start (stop - start));
      go (left - 1) (at + ((stop - at + 8) land lnot 7))
  in
  go count 12

(* Version 4 only stores how a name differs from the one before. *)
let read_compressed blob count visit =
  let rec shared at value =
    let byte = Blob.byte blob at in
    let value = (value lsl 7) lor (byte land 127) in
    if byte land 128 <> 0 then shared (at + 1) (value + 1) else (value, at + 1)
  in
  let rec go left at before =
    if left = 0 then at
    else
      let removed, start = shared (at + entry_head blob at) 0 in
      let stop = find_zero blob start in
      let kept = Blob.sub before 0 (Blob.length before - removed) in
      let name = Blob.join kept (Blob.sub blob start (stop - start)) in
      visit name;
      go (left - 1) (stop + 1) name
  in
  go count 12 (Blob.of_text "")

(* Lowercase extensions change what the entries mean: a split or a sparse index. *)
let rec has_only_hints blob at stop =
  at >= stop
  ||
  (* In JavaScript, the size of a damaged one can be negative. *)
  let size = number blob (at + 4) in
  Blob.byte blob at < 97 && size >= 0 && has_only_hints blob (at + 8 + size) stop

(** The names in an index file, in its order; [None] if only Git itself can tell. *)
let parse blob =
  let names = ref [] in
  let visit name = names := name :: !names in
  let size = Blob.length blob in
  if size < 32 || number blob 0 <> 0x44495243 then None
  else
    let count = number blob 8 in
    let stop =
      match number blob 4 with
      | 2 | 3 -> read_plain blob count visit
      | 4 -> read_compressed blob count visit
      | _ -> size
    in
    if stop + 20 <= size && has_only_hints blob stop (size - 20) then Some (List.rev !names) else None

(* The hashes of such a repository are longer, and the entries with them. *)
let uses_other_hash dir =
  match Files.read_text (Paths.join dir "config") with
  | config -> Text.contains (Text.lowercase config) "objectformat"
  | exception error when Fault.is_own error -> true

let is_set name = match Host.env name with Some value -> value <> "" | None -> false

let ask_git dir =
  List.filter (( <> ) "") (Text.split (Blob.text (Git.query dir [ "ls-files"; "-z" ])) "\000")

(** All tracked files. *)
let files dir =
  let path = Paths.join dir "index" in
  if is_set "GIT_INDEX_FILE" || uses_other_hash dir then ask_git dir
  else
    match Files.read_blob path with
    | exception error when Fault.is_own error -> if Fault.system error = "ENOENT" then [] else ask_git dir
    | blob -> (
        match parse blob with
        | Some names -> List.map Blob.text names
        | None -> ask_git dir
        | exception error when Fault.is_own error -> ask_git dir)

(** All tracked files, asked of Git itself: that also tells whether it can use the repository, before
    a write changes files whose old content only the history could bring back. *)
let ask context dir =
  List.filter (( <> ) "") (Text.split (Git.work context dir [ "ls-files"; "-z" ]) "\000")

(** The files among [files] below the folder [path]. *)
let below files path = List.filter (fun file -> Text.starts_with file (path ^ "/")) files

let is_valid file =
  let parts = Text.split file "/" in
  let parts = match parts with ".shelved" :: parts -> parts | parts -> parts in
  match parts with
  | chapter :: name :: (_ :: _ as rest) ->
      Safe_path.is_valid (chapter ^ "/" ^ name)
      && not (List.exists (function "" | "." | ".." -> true | _ -> false) rest)
  | _ -> false

(** Refuses a repository that tracks anything but spells. *)
let check_scope files =
  match List.find_opt (fun file -> not (is_valid file)) files with
  | None -> ()
  | Some file ->
      Fault.raise_ State
        ("Git tracks an unrelated path: " ^ file
       ^ ". Use --git-dir or GHOSTPAW_GRIMOIRE_GIT_DIR to select a repository dedicated to this \
          root; inspect history before migrating.")
