(** The state behind a long-lived server: opened by the first call that needs it. *)

type t = {
  options : Opening.options;
  own : Db.t option;  (** a connection of the caller, who also closes it *)
  mutable writer : Tools.context option;
  mutable reader : Tools.context option;  (** for looking at existing state without creating any *)
  mutable has_told : bool;
}

let make ?own options = { options; own; writer = None; reader = None; has_told = false }

let tell session =
  if session.own = None && not session.has_told then (
    Opening.notice session.options (Host.argv ());
    session.has_told <- true)

let writer session =
  match session.writer with
  | Some context -> context
  | None ->
      tell session;
      let context =
        match session.own with
        | Some db ->
            Schema.ensure db;
            Opening.on_database session.options db
        | None -> Opening.open_ session.options
      in
      session.writer <- Some context;
      context

let reader session =
  match session.reader with
  | Some context -> context
  | None ->
      tell session;
      let context =
        match session.own with
        | Some db -> Opening.view session.options db
        | None -> Opening.open_read session.options
      in
      session.reader <- Some context;
      context

let run context tool input =
  Task.map (Tools.start tool context input) (fun result -> (Tool.to_json result, not (Tool.is_ok result)))

(** Runs a tool by name; the flag tells whether its result is an error. *)
let call session name input =
  let tool = Surface.find name in
  run (if Surface.is_read_only tool input then reader session else writer session) tool input

let close session =
  if session.own = None then (
    Option.iter Opening.close session.writer;
    Option.iter Opening.close session.reader);
  session.writer <- None;
  session.reader <- None
