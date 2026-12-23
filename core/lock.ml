(** One writer at a time for a Git directory, across processes and releases. *)

let held : (string, unit) Tbl.t = Tbl.create ()
let stale_after = 60_000.
let patience = 10_000.

(** Whether the lock was left behind: its process is gone, or it is older than any real one. *)
let is_abandoned path =
  match
    let lock = Json.parse (Files.read_text path) in
    let id = Json.get lock "pid" and time = Json.get lock "timestamp" in
    if Json.is_number id && Json.is_number time then Some (Json.to_int id, Json.to_number time) else None
  with
  | Some (id, time) -> Clock.now () -. time > stale_after || not (Host.is_running id)
  | None | (exception _) -> (
      (* Its writer may still be filling it in. *)
      match Files.modified path with
      | time -> Clock.now () -. time > stale_after
      | exception _ -> false)

let content () =
  Json.print
    (Json.record [ ("pid", Json.int (Host.process_id ())); ("timestamp", Json.number (Clock.now ())) ])

(** Removes an abandoned lock. Of several processes that notice one, the first removes it; the rest
    must not take away the lock that comes next, so this needs a lock of its own. *)
let take_away path =
  let guard = path ^ ".takeover" in
  if Files.create_new guard "" then (
    if is_abandoned path then Files.remove path;
    Files.remove guard)
  else if match Files.modified guard with time -> Clock.now () -. time > stale_after | exception _ -> false
  then Files.remove guard

let acquire path =
  let start = Clock.now () in
  let rec attempt delay =
    if not (Files.create_new path (content ())) then
      let abandoned = is_abandoned path in
      if abandoned then take_away path;
      if abandoned && not (Files.exists path) then attempt delay
      else (
        if Clock.now () -. start >= patience then
          Fault.raise_ State
            ("Timed out waiting for Git lock " ^ path ^ ". Retry after the active writer finishes.");
        for _ = 1 to delay do
          Clock.pause ()
        done;
        attempt (min (2 * delay) 50))
  in
  attempt 1

let is_held git_dir = Tbl.mem held (Paths.absolute git_dir)

(** Runs [body] with the lock; calls inside each other share it. *)
let with_ git_dir body =
  let directory = Paths.absolute git_dir in
  if Tbl.mem held directory then body ()
  else (
    Files.make_directories directory;
    let path = Paths.join directory "grimoire.lock" in
    acquire path;
    Tbl.set held directory ();
    let release () =
      Tbl.remove held directory;
      Files.remove path
    in
    match body () with
    | value ->
        release ();
        value
    | exception error ->
        release ();
        Fault.rethrow error)
