(** Running other programs, never through a shell. *)

external run : string array -> string array -> string array -> string -> float -> int * string * string = "grimoire_run"

type outcome = { code : int; out : Blob.t; err : string }

(** Runs [name] with a time limit in milliseconds and gives it [input]; [environment] adds
    variables such as ["NAME=value"], and those named in [without] are not passed on.
    Raises only if it did not run to its end. *)
let start ?(environment = []) ?(without = []) ?(input = "") ~timeout name arguments =
  let clean = Array.map Unicode.well_formed (Array.of_list (name :: arguments)) in
  if not (Array.for_all (fun argument -> not (String.contains argument '\000')) clean) then
    Fault.other "The arguments of a program must be strings without null bytes.";
  match run clean (Array.of_list environment) (Array.of_list without) (Unicode.well_formed input) timeout with
  | -1, _, _ -> raise (Fault.System ("ETIMEDOUT", "spawnSync " ^ name ^ " ETIMEDOUT"))
  | -2, _, code -> raise (Fault.System (code, "spawnSync " ^ name ^ " " ^ code))
  | code, out, err -> { code; out; err = Unicode.of_bytes err }
