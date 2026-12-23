(** HTTP through libcurl. *)

external get : string -> string array -> string option -> int * string * string = "grimoire_http"

let fetch (request : Task.request) : (Task.response, exn) result =
  let headers = List.map (fun (name, value) -> name ^ ": " ^ value) request.headers in
  match get request.url (Array.of_list headers) (Option.map Unicode.well_formed request.body) with
  | status, reason, body -> Ok { status; reason; body }
  | exception error -> Error error

let rec run = function
  | Task.Done value -> value
  | Fetch (request, rest) -> run (rest (fetch request))
