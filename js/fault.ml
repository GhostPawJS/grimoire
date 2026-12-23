(** Domain errors: the exported JavaScript classes, so [instanceof] works for callers. *)

type code = Conflict | Invariant | Not_found | State | Validation

[%%mel.raw
{|
class GrimoireError extends Error {
	static name = 'GrimoireError';
	name = 'GrimoireError';
	code;
	constructor(code, message) {
		super(message);
		this.code = code;
	}
}
class GrimoireConflictError extends GrimoireError {
	static name = 'GrimoireConflictError';
	name = 'GrimoireConflictError';
	constructor(path) {
		super('GRIMOIRE_CONFLICT', `Spell already exists: ${path} (pass --force to overwrite; force: true in tools)`);
	}
}
class GrimoireInvariantError extends GrimoireError {
	static name = 'GrimoireInvariantError';
	name = 'GrimoireInvariantError';
	constructor(message) {
		super('GRIMOIRE_INVARIANT', message);
	}
}
class GrimoireNotFoundError extends GrimoireError {
	static name = 'GrimoireNotFoundError';
	name = 'GrimoireNotFoundError';
	constructor(message) {
		super('GRIMOIRE_NOT_FOUND', message);
	}
}
class GrimoireStateError extends GrimoireError {
	static name = 'GrimoireStateError';
	name = 'GrimoireStateError';
	constructor(message) {
		super('GRIMOIRE_STATE', message);
	}
}
class GrimoireValidationError extends GrimoireError {
	static name = 'GrimoireValidationError';
	name = 'GrimoireValidationError';
	constructor(message) {
		super('GRIMOIRE_VALIDATION', message);
	}
}
|}]

type constructor

let grimoire_error : constructor = [%mel.raw "GrimoireError"]
let conflict_error : constructor = [%mel.raw "GrimoireConflictError"]
let invariant_error : constructor = [%mel.raw "GrimoireInvariantError"]
let not_found_error : constructor = [%mel.raw "GrimoireNotFoundError"]
let state_error : constructor = [%mel.raw "GrimoireStateError"]
let validation_error : constructor = [%mel.raw "GrimoireValidationError"]

let is_grimoire_error : 'a. 'a -> bool = [%mel.raw "value => value instanceof GrimoireError"]
let throw_new : constructor -> string -> 'a = [%mel.raw "(type, message) => { throw new type(message); }"]
let throw : 'a -> 'b = [%mel.raw "error => { throw error; }"]
let generic : constructor = [%mel.raw "Error"]

(** Raises a domain error. A conflict is told by the path of the spell that is there already. *)
let raise_ code message =
  throw_new
    (match code with
    | Conflict -> conflict_error
    | Invariant -> invariant_error
    | Not_found -> not_found_error
    | State -> state_error
    | Validation -> validation_error)
    message

let other message = throw_new generic message
let malformed_uri () = throw_new [%mel.raw "URIError"] "URI malformed"

(** Raises a caught error again as the very same JavaScript value.

    What no case of a [match] or [try] handles is raised again too, but wrapped in an OCaml
    exception. Where callers of the npm package can see it, the last case has to be this one. *)
let rethrow = function Js.Exn.Error error -> throw error | error -> raise error

external code_of : Js.Exn.t -> string = "code" [@@mel.get]
(** What the system said, such as [ENOENT]; empty for any other error. *)
let system_of : Js.Exn.t -> string =
  [%mel.raw "error => (error?.syscall !== undefined || error?.code === 'ERR_INVALID_ARG_VALUE' ? String(error.code) : '')"]

let system = function Js.Exn.Error error -> system_of error | _ -> ""

external display : 'a -> string = "String"

let code = function
  | Js.Exn.Error error when is_grimoire_error error -> (
      match code_of error with
      | "GRIMOIRE_CONFLICT" -> Some Conflict
      | "GRIMOIRE_NOT_FOUND" -> Some Not_found
      | "GRIMOIRE_STATE" -> Some State
      | "GRIMOIRE_VALIDATION" -> Some Validation
      | _ -> Some Invariant)
  | _ -> None

(* The low byte is the primary code: 1 a refused statement, 5 busy, 6 locked, 19 a constraint. *)
let storage_of : Js.Exn.t -> int = [%mel.raw "error => error?.errcode & 255"]
let storage = function Js.Exn.Error error -> storage_of error | _ -> 0
let is_busy error = match storage error with 5 | 6 -> true | _ -> false

let message_of : Js.Exn.t -> string =
  [%mel.raw "error => (error instanceof Error ? error.message : String(error))"]

let message = function Js.Exn.Error error -> message_of error | error -> display error

(** Always, as nothing can interrupt JavaScript. *)
let is_own _ = true

let describe = function Js.Exn.Error error -> display error | error -> display error
