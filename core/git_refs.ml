(** Which commit a repository is at, read without running Git. *)

let is_hash text =
  (Text.length text = 40 || Text.length text = 64)
  &&
  let rec check at =
    at = Text.length text
    ||
    let code = Text.code text at in
    ((code >= 48 && code <= 57) || (code >= 97 && code <= 102)) && check (at + 1)
  in
  check 0

let ask_git dir =
  match Git.query dir [ "rev-parse"; "--verify"; "HEAD" ] with
  | out -> Some (Text.trim (Blob.text out))
  | exception error when Fault.is_own error -> None

let packed dir name =
  match Files.read_text (Paths.join dir "packed-refs") with
  | exception error when Fault.is_own error -> None
  | text ->
      List.find_map
        (fun line ->
          match Text.split line " " with
          | [ hash; found ] when found = name && is_hash hash -> Some hash
          | _ -> None)
        (Text.split text "\n")

(** The commit at HEAD; [None] before the first one. *)
let head dir =
  match Text.trim (Files.read_text (Paths.join dir "HEAD")) with
  | exception error when Fault.is_own error -> None
  | text when is_hash text -> Some text
  | text when Text.starts_with text "ref: refs/heads/" && not (Text.contains text ".invalid") -> (
      let name = Text.from text 5 in
      match Text.trim (Files.read_text (Paths.join dir name)) with
      | hash when is_hash hash -> Some hash
      | _ -> ask_git dir
      | exception error when Fault.is_own error -> (
          match packed dir name with Some hash -> Some hash | None -> ask_git dir))
  | _ -> ask_git dir
