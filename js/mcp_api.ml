(** The [@ghostpaw/grimoire/mcp] entry: the engine of {!Mcp} behind promises. *)

let grimoireMcpInstructions = Manual.instructions
let latest = Mcp.latest
let supported = Json.list Json.text Mcp.supported

external lift : 'a -> 'a Js.Promise.t = "resolve" [@@mel.scope "Promise"]
external and_then : 'a Js.Promise.t -> ('a -> 'b Js.Promise.t) -> 'b Js.Promise.t = "then" [@@mel.send]

external settle : 'a Js.Promise.t -> ('a -> 'b) -> (Json.t -> 'b) -> 'b Js.Promise.t = "then"
[@@mel.send]

type runner = string -> Json.t -> (Json.t * bool) Js.Promise.t

(** A server object: [handleMessage] takes parsed JSON, [handleLine] one line of text. *)
let server engine (run : runner) =
  let message_of error = try Fault.throw error with caught -> Fault.message caught in
  let handle message =
    match Mcp.handle engine message with
    | Mcp.Silent -> lift Json.undefined
    | Reply json -> lift json
    | Call { tool; input; finish; crash } ->
        (* Printing the value belongs to the guarded part: it may be circular. *)
        settle
          (settle (run tool input) (fun (value, is_error) -> finish value ~is_error) Fault.throw)
          Fun.id
          (fun error -> crash (message_of error))
  in
  let wrap : (Json.t -> Json.t Js.Promise.t) -> Json.t -> Json.t =
    [%mel.raw
      {|(handle, parseError) => ({
	handleMessage: async message => handle(message),
	handleLine: async line => {
		let message;
		try {
			message = JSON.parse(line);
		} catch {
			return JSON.stringify(parseError);
		}
		const response = await handle(message);
		return response === undefined ? undefined : JSON.stringify(response);
	},
})|}]
  in
  wrap handle Mcp.parse_error

let createMcpServer options =
  let text json name =
    match Codec.text_field json name with Some "" -> None | found -> found
  in
  let tools () = Json.items (Json.get options "tools") in
  let name_of tool = Json.to_text (Json.get tool "name") in
  let describe tool : Mcp.tool =
    let read_only = Json.is_truthy (Json.get tool "readOnly") in
    let annotate : Json.t -> Json.t -> Json.t =
      [%mel.raw "(options, tool) => options.annotations?.(tool)"]
    in
    {
      name = name_of tool;
      title = text tool "title";
      description =
        Mcp.describe
          ~description:(Json.to_text (Json.get tool "description"))
          ~when_to_use:(text tool "whenToUse") ~when_not_to_use:(text tool "whenNotToUse");
      schema = Given.schema (Json.get tool "inputSchema");
      annotations =
        (fun () ->
          let given = annotate options tool in
          if Json.is_nullish given then Mcp.annotations ~read_only ~destructive:(not read_only) ()
          else given);
    }
  in
  let engine =
    Mcp.make
      ~name:(Json.to_text (Json.get options "name"))
      ~version:(Json.to_text (Json.get options "version"))
      ~title:(text options "title") ~instructions:(text options "instructions")
      (fun () -> List.map describe (tools ()))
  in
  let open_context : Json.t -> Json.t Js.Promise.t =
    [%mel.raw "options => Promise.resolve().then(options.context)"]
  in
  let invoke : Json.t -> Json.t -> Json.t -> Json.t Js.Promise.t =
    [%mel.raw "async (tool, context, input) => tool.handler(context, input)"]
  in
  let is_error : Json.t -> Json.t -> bool =
    [%mel.raw
      {|(options, value) => options.isErrorResult
	? options.isErrorResult(value)
	: typeof value === 'object' && value !== null && 'ok' in value && value.ok === false|}]
  in
  let choose_context : Json.t -> Json.t -> Json.t -> Json.t =
    [%mel.raw "(options, tool, input) => options.contextForCall?.(tool, input)"]
  in
  let context = ref None in
  server engine (fun name input ->
      let tool = List.find (fun tool -> name_of tool = name) (tools ()) in
      let chosen = choose_context options tool input in
      let opened =
        match !context with
        | _ when not (Json.is_undefined chosen) -> lift chosen
        | Some opened -> opened
        | None ->
            let opened = open_context options in
            context := Some opened;
            opened
      in
      and_then
        (and_then opened (fun context -> invoke tool context input))
        (fun value -> lift (value, is_error options value)))

(* {1 The grimoire's own server} *)

let guard body = try body () with Opening.Refused { message; _ } -> Fault.other message | error -> Fault.rethrow error

let options_of given =
  let text = Codec.text_field given in
  { Opening.db = text "dbPath"; root = text "root"; git_dir = text "gitDir" }

(** Why the server would not start with these options, if so. *)
let check given =
  match Opening.check_default (options_of given) with
  | () -> Json.undefined
  | exception Opening.Refused { message; _ } -> Json.text message
  | exception error -> Fault.rethrow error

let session given = Session.make ?own:(Given.db (Json.get given "db")) (options_of given)

(** A server for {!val:serve}, and what closes it. *)
let own options =
  let session = session options in
  if session.own = None then guard (fun () -> Opening.check_default session.options);
  let call name input = Network_api.promise (fun () -> guard (fun () -> Session.call session name input)) in
  (server (Mcp.grimoire ()) call, fun () -> Session.close session)

(** Unlike the served one, this server prepares the state for whatever it is asked. *)
let createGrimoireMcpServer options =
  let state = lazy (session options) in
  server (Mcp.grimoire ()) (fun name input ->
      Network_api.promise (fun () ->
          guard (fun () -> Session.run (Session.writer (Lazy.force state)) (Surface.find name) input)))
