(** The set of three-character pieces of a text, and how much two of them have in common. *)

type t = int array  (** ascending; a text of one or two characters is a piece of its own *)

let of_text text =
  let units = Text.units (Unicode.trim (Unicode.lowercase text)) in
  let size = Array.length units in
  if size = 0 then [||]
  else if size < 3 then [| Array.fold_left (fun piece unit -> (piece lsl 16) lor unit) (-1) units |]
  else
    let pieces =
      Array.init (size - 2) (fun at -> (units.(at) lsl 32) lor (units.(at + 1) lsl 16) lor units.(at + 2))
    in
    Array.sort (fun (a : int) b -> compare a b) pieces;
    let used = ref 1 in
    for at = 1 to size - 3 do
      if pieces.(at) <> pieces.(at - 1) then (
        pieces.(!used) <- pieces.(at);
        incr used)
    done;
    Array.sub pieces 0 !used

(** Shared pieces in relation to all; 1 for two empty texts. *)
let similarity (a : t) (b : t) =
  let size_a = Array.length a and size_b = Array.length b in
  if size_a = 0 && size_b = 0 then 1.
  else if size_a = 0 || size_b = 0 then 0.
  else
    let rec count shared i j =
      if i = size_a || j = size_b then shared
      else if a.(i) = b.(j) then count (shared + 1) (i + 1) (j + 1)
      else if a.(i) < b.(j) then count shared (i + 1) j
      else count shared i (j + 1)
    in
    let shared = count 0 0 0 in
    float_of_int shared /. float_of_int (size_a + size_b - shared)
