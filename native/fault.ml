(** Domain errors, and those of the system. *)

type code = Conflict | Invariant | Not_found | State | Validation

exception Grimoire of code * string
exception Other of string

(** The system's code, such as [ENOENT], and a message. *)
exception System of string * string

(** SQLite: extended result code and message. *)
exception Storage of int * string

(** Raises a domain error. A conflict is told by the path of the spell that is there already. *)
let raise_ code message =
  let message =
    match code with
    | Conflict ->
        "Spell already exists: " ^ message ^ " (pass --force to overwrite; force: true in tools)"
    | Invariant | Not_found | State | Validation -> message
  in
  raise (Grimoire (code, message))

let other message = raise (Other message)
let malformed_uri () = other "URI malformed"
let rethrow = raise

let () =
  Callback.register_exception "grimoire.system" (System ("", ""));
  Callback.register_exception "grimoire.storage" (Storage (0, ""))

let code = function Grimoire (code, _) -> Some code | _ -> None

(** What the system said, such as [ENOENT]; empty for any other error. *)
let system = function System (code, _) -> code | _ -> ""

(* The low byte is the primary code: 1 a refused statement, 5 busy, 6 locked, 19 a constraint. *)
let storage = function Storage (code, _) -> code land 255 | _ -> 0
let is_busy error = match storage error with 5 | 6 -> true | _ -> false

let class_name = function
  | Conflict -> "GrimoireConflictError"
  | Invariant -> "GrimoireInvariantError"
  | Not_found -> "GrimoireNotFoundError"
  | State -> "GrimoireStateError"
  | Validation -> "GrimoireValidationError"

let message = function
  | Grimoire (_, message) | Other message | System (_, message) | Storage (_, message) | Sys_error message | Failure message -> message
  | Stack_overflow -> "Maximum call stack size exceeded"
  | error -> Printexc.to_string error

(** Whether the engine or OCaml raised the error. Anything else comes from a signal handler of the
    program around the library, a timeout for instance, and is not the engine's to answer. The name
    alone would not tell: exceptions defined in a function have one without a module. *)
let is_own = function
  | Failure _ | Not_found | Invalid_argument _ | Sys_error _ | End_of_file | Division_by_zero | Match_failure _
  | Assert_failure _ | Stack_overflow | Out_of_memory | Sys_blocked_io | Undefined_recursive_module _ ->
      true
  | error -> String.starts_with ~prefix:"Grimoire_engine" (Printexc.exn_slot_name error)

(** The error as shown for unexpected failures: class name and message. *)
let describe error =
  (match error with Grimoire (code, _) -> class_name code | _ -> "Error") ^ ": " ^ message error

let () =
  Printexc.register_printer (function
    | (Grimoire _ | Other _ | System _ | Storage _) as error -> Some (describe error)
    | _ -> None)
