(** Waiting for other processes. *)

(** How long, in milliseconds, a statement waits for a lock by SQLite's own means. *)
let timeout = "5000"

(* SQLite asks less and less often, up to ten times a second. Among steady writers, that can miss
   the free moment for the whole five seconds, so here it only ever gets to ask a few times. *)
let tries = 350
let set exec milliseconds = exec ("PRAGMA busy_timeout=" ^ milliseconds)

(** Does [work], one statement on the connection of [exec], again and again while another connection
    is in the way. *)
let run exec work =
  let rec attempt left =
    match work () with
    | result -> result
    | exception error when left > 0 && Fault.is_busy error ->
        Clock.pause ();
        attempt (left - 1)
    | exception error -> Fault.rethrow error
  in
  match
    set exec "15";
    attempt tries
  with
  | result ->
      set exec timeout;
      result
  | exception error ->
      set exec timeout;
      Fault.rethrow error
