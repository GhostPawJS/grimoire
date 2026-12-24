(** Numbers that every build can read back. SQLite turns a whole number into an integer of 64 bits where
    a column has integers, and Node.js refuses to read one that a float does not hold exactly. *)

let is_lost value =
  let size = Float.abs value in
  size > 9007199254740991. && size < 9223372036854775808.

let demand value =
  if is_lost value then
    Fault.other ("Value is too large to be represented as a JavaScript number: " ^ Num.to_string value)

(* For what is stored only: a comparison may well be made with a larger number. *)
let real value =
  demand value;
  Db.of_real value

let count value =
  demand (float_of_int value);
  Db.of_int value

(** To be asked before files are written, whose event is stored after them. *)
let demand_time ?db now = Option.iter (fun _ -> Option.iter demand now) db
