(** HTTP through libcurl. *)

external get : string -> string array -> string option -> int * string * string = "grimoire_http"

(** A URL as [fetch] sends it: without blanks around it and line breaks in it, the characters that
    must not stand in a path or query escaped. libcurl takes it literally, up to a null byte. *)
let normalize url =
  let is_blank byte = byte <= ' ' in
  let rec first at = if at < String.length url && is_blank url.[at] then first (at + 1) else at in
  let rec last at = if at > 0 && is_blank url.[at - 1] then last (at - 1) else at in
  let start = first 0 in
  let url = String.sub url start (max 0 (last (String.length url) - start)) in
  let url = String.concat "" (String.split_on_char '\n' url) in
  let url = String.concat "" (String.split_on_char '\r' (String.concat "" (String.split_on_char '\t' url))) in
  let host = match Text.index url "://" with Some at -> at + 3 | None -> 0 in
  let clean = Buffer.create (String.length url) in
  let rec go at place =
    if at < String.length url then
      match (url.[at], place) with
      | '#', _ -> ()
      | '?', (`Host | `Path) -> Buffer.add_char clean '?'; go (at + 1) `Query
      | ('/' | '\\'), (`Host | `Path) when at >= host -> Buffer.add_char clean '/'; go (at + 1) `Path
      | byte, `Host -> Buffer.add_char clean byte; go (at + 1) place
      | byte, _ ->
          let is_escaped =
            match byte with
            | '\000' .. ' ' | '\127' .. '\255' | '"' | '<' | '>' -> true
            | '^' | '`' | '{' | '}' -> place = `Path
            | '\'' -> place = `Query
            | _ -> false
          in
          if is_escaped then Printf.bprintf clean "%%%02X" (Char.code byte) else Buffer.add_char clean byte;
          go (at + 1) place
  in
  go 0 `Host;
  Buffer.contents clean

let fetch (request : Task.request) : (Task.response, exn) result =
  let headers = List.map (fun (name, value) -> name ^ ": " ^ value) request.headers in
  match get (normalize (Unicode.well_formed request.url)) (Array.of_list headers) (Option.map Unicode.well_formed request.body) with
  | status, reason, body -> Ok { status; reason; body }
  | exception error -> Error error

let rec run = function
  | Task.Done value -> value
  | Fetch (request, rest) -> run (rest (fetch request))
