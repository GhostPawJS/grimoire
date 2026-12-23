(** Work that needs the network, as data: core code says what to request and how to go on, and
    {!Http.run} of each platform does the waiting. *)

type request = {
  url : string;
  headers : (string * string) list;
  body : string option;  (** a POST request if present, else GET *)
}

type response = { status : int; reason : string; body : Blob.t }

type 'a t =
  | Done of 'a
  | Fetch of request * ((response, exn) result -> 'a t)
      (** The rest may raise, like any other code; {!catch} sees that too. *)

let rec bind task next =
  match task with
  | Done value -> next value
  | Fetch (request, rest) -> Fetch (request, fun outcome -> bind (rest outcome) next)

let ( let* ) = bind
let map task f = bind task (fun value -> Done (f value))

(* Handles whatever [start] raises, at once or after a response. *)
let rec intercept start handle =
  match start () with
  | Done _ as ended -> ended
  | Fetch (request, rest) -> Fetch (request, fun outcome -> intercept (fun () -> rest outcome) handle)
  | exception error -> handle error

(** Answers an error of [start] with [handle], but none that a caller's signal handler raised. *)
let catch start handle =
  intercept start (fun error -> if Fault.is_own error then handle error else Fault.rethrow error)

(** Runs [finally] once the work has ended, one way or another. *)
let protect ~finally start =
  let ended =
    intercept
      (fun () -> map (start ()) Result.ok)
      (fun error -> Done (Error error))
  in
  bind ended (fun result ->
      finally ();
      match result with Ok value -> Done value | Error error -> Fault.rethrow error)

let fetch ?(headers = []) ?body url =
  Fetch ({ url; headers; body }, function Ok response -> Done response | Error error -> Fault.rethrow error)

let is_ok response = response.status >= 200 && response.status <= 299
let json response = Json.parse (Blob.text response.body)

(** Runs [step] on each item in turn. *)
let each items step =
  (* What needs no request must not deepen the stack. *)
  let rec go found = function
    | [] -> Done (List.rev found)
    | item :: rest -> (
        match step item with
        | Done value -> go (value :: found) rest
        | task -> bind task (fun value -> go (value :: found) rest))
  in
  go [] items
