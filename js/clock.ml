external now : unit -> float = "now" [@@mel.scope "Date"]

(** Sleeps for a millisecond. *)
let pause : unit -> unit =
  [%mel.raw "() => { Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1); }"]

(** An instant in ISO 8601, a date or a date with a time; else not a number. *)
external parse : string -> float = "parse" [@@mel.scope "Date"]
