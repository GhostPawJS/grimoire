(** One writer at a time for a Git directory, across processes and releases. *)

(* Who holds which: several threads of one program may work on the same directory. *)
let held : (int * string) list Atomic.t = Atomic.make []

let rec note change =
  let before = Atomic.get held in
  if not (Atomic.compare_and_set held before (change before)) then note change

let is_mine directory = List.mem (Host.thread (), directory) (Atomic.get held)

(** Where a file can be prepared beside [path] without meeting that of another writer. *)
let draft path = Text.concat "." [ path; Num.show (Host.process_id ()); Num.show (Host.thread ()) ]

(* Files alone are touched here. What has no code of the system comes from a signal handler of the
   program around the library, even a [Failure], and must not leave a lock behind. *)
let is_of_system error = Fault.system error <> ""

let stale_after = 60_000.
let patience = 10_000.

let is_old path =
  match Files.modified path with
  | time -> Clock.now () -. time > stale_after
  | exception error when Fault.is_own error -> false

(** Whether the lock was left behind: its process is gone, or it is older than any real one. *)
let is_abandoned path =
  match
    let lock = Json.parse (Files.read_text path) in
    let id = Json.get lock "pid" and time = Json.get lock "timestamp" in
    if Json.is_number id && Json.is_number time then Some (Json.to_int id, Json.to_number time) else None
  with
  | Some (id, time) -> Clock.now () -. time > stale_after || not (Host.is_running id)
  (* Its writer may still be filling it in. *)
  | None -> is_old path
  | exception error when Fault.is_own error -> is_old path

let content () =
  Json.print
    (Json.record [ ("pid", Json.int (Host.process_id ())); ("timestamp", Json.number (Clock.now ())) ])

(* The lock appears with its content, so that one whose writer is killed can always be told from one
   that is still being written. *)
let create path ~ours =
  let draft = draft path in
  (not (Files.exists path))
  && (
    ours := content ();
    Files.write_text draft !ours;
    match Files.give_name draft path with
    | () ->
        Files.remove draft;
        true
    | exception error ->
        Files.remove draft;
        if not (is_of_system error) then Fault.rethrow error;
        (* Some file systems give no second names. *)
        Fault.system error <> "EEXIST" && Files.create_new path !ours)

(* By now the file may be another writer's: when a signal handler has interrupted this before. *)
let remove path ~ours =
  match Files.read_text path with
  | text -> if text = ours then Files.remove path
  | exception error -> if not (is_of_system error) then Fault.rethrow error

(* Whatever a signal handler raises meanwhile has to wait. *)
let rec finish ?(tries = 100) release =
  try release ()
  with error ->
    if tries > 0 && not (is_of_system error) then finish ~tries:(tries - 1) release;
    Fault.rethrow error

(** Removes an abandoned lock. Of several processes that notice one, the first removes it; the rest
    must not take away the lock that comes next, so this needs a lock of its own. *)
let take_away path =
  let guard = path ^ ".takeover" in
  if Files.create_new guard "" then (
    if is_abandoned path then Files.remove path;
    Files.remove guard)
  else if is_old guard then Files.remove guard

let acquire path ~ours =
  let start = Clock.now () in
  let rec attempt delay =
    if not (create path ~ours) then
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

let is_held git_dir = is_mine (Paths.absolute git_dir)

(** Runs [body] with the lock; calls inside each other share it. *)
let with_ git_dir body =
  let directory = Paths.absolute git_dir in
  if is_mine directory then body ()
  else (
    Files.make_directories directory;
    let path = Paths.join directory "grimoire.lock" in
    let ours = ref "" and entry = (Host.thread (), directory) in
    let release () =
      note (List.filter (( <> ) entry));
      if !ours <> "" then remove path ~ours:!ours
    in
    match
      acquire path ~ours;
      note (List.cons entry);
      let value = body () in
      finish release;
      value
    with
    | value -> value
    | exception error ->
        finish release;
        Fault.rethrow error)
