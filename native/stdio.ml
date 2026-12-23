(** Serves the Model Context Protocol over standard input and output, one JSON message a line. *)

let send json =
  Host.out (Json.print json ^ "\n");
  Host.flush ()

let respond server session line =
  if not (Text.is_blank line) then
    match
      match Json.parse line with
      | exception _ -> Mcp.Reply Mcp.parse_error
      | message -> Mcp.handle server message
    with
    | Silent -> ()
    | Reply json -> send json
    | Call call -> (
        match Http.run (Session.call session call.tool call.input) with
        | value, is_error -> send (call.finish value ~is_error)
        | exception Opening.Refused { message; _ } -> send (call.crash message)
        | exception error -> send (call.crash (Fault.message error)))

let serve options =
  let server = Mcp.grimoire () and session = Session.make options in
  let rec loop () =
    match if Host.is_mute () then None else Host.read_line () with
    | None -> Session.close session
    | Some line ->
        respond server session line;
        loop ()
  in
  loop ()
