(** Contents of committed files, any number of them with one process. *)

(* Each answer is "<hash> <type> <size>", the content and a line break; or "<name> missing". *)
let[@tail_mod_cons] rec split blob at left =
  if left = 0 then []
  else
    let rec line_end at =
      if at >= Blob.length blob then Fault.other "Unexpected end"
      else if Blob.byte blob at = 10 then at
      else line_end (at + 1)
    in
    let stop = line_end at in
    match Text.split (Blob.text (Blob.sub blob at (stop - at))) " " with
    | [ _; "blob"; size ] when Text.is_digits size ->
        let size = int_of_float (Num.of_text size) in
        Some (Blob.sub blob (stop + 1) size) :: split blob (stop + size + 2) (left - 1)
    | [ _; _; size ] when Text.is_digits size ->
        None :: split blob (stop + int_of_float (Num.of_text size) + 2) (left - 1)
    | _ -> None :: split blob (stop + 1) (left - 1)

(** Reads objects by name, each name ending in a line break. *)
let read dir names =
  if names = [] then []
  else
    let out = Git.query ~input:(Text.concat "" names) dir [ "cat-file"; "--batch" ] in
    split out 0 (List.length names)
