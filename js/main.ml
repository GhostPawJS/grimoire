(** Runs the command line; [serve] takes over for the MCP server. *)

let set_exit_code : int -> unit = [%mel.raw "code => { process.exitCode = code; }"]

let options_json ({ db; root; git_dir } : Opening.options) =
  let field name = Codec.optional name Json.text in
  Json.record (field "dbPath" db @ field "root" root @ field "gitDir" git_dir)

let run (serve : Json.t -> unit Js.Promise.t) =
  Http.run (Cli.run (Host.argv ()))
  |> Js.Promise.then_ (fun outcome ->
         match (outcome : Cli.outcome) with
         | Exit code -> Js.Promise.resolve (set_exit_code code)
         | Serve_mcp options -> serve (options_json options))
