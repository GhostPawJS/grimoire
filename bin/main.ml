(* The standalone ghostpaw-grimoire executable. *)

open Grimoire_engine

let () =
  Host.occupy_streams ();
  (* A reader that has gone away, or a file at its size limit, is an error to report, not a reason
     to die in the middle: the work may matter even when nobody listens. *)
  Sys.set_signal Sys.sigpipe Signal_ignore;
  Sys.set_signal Sys.sigxfsz Signal_ignore;
  let code =
    match Http.run (Cli.run (Host.argv ())) with
    | Exit code -> code
    | Serve_mcp options ->
        Stdio.serve options;
        0
  in
  exit (Host.finish code)
