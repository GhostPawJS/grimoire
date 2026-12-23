(** Whole milliseconds since the epoch. *)
external now : unit -> (float[@unboxed]) = "grimoire_no_bytecode" "grimoire_now" [@@noalloc]

(** Sleeps for a millisecond. *)
external pause : unit -> unit = "grimoire_pause"

(* {1 Dates} *)

external zone_seconds : (float[@unboxed]) -> (float[@unboxed]) = "grimoire_no_bytecode" "grimoire_zone_offset"
[@@noalloc]

(* Local wall time to an instant: the first of two repeated times, the later side of a gap. *)
let of_local wall =
  let offset time = zone_seconds (floor (time /. 1000.)) *. 1000. in
  let before = offset (wall -. Calendar.day_ms) and after = offset (wall +. Calendar.day_ms) in
  if offset (wall -. before) <> before && offset (wall -. after) = after then wall -. after
  else wall -. before

(** An instant in ISO 8601, a date or a date with a time, as [Date.parse] reads it; else not a
    number. Without a zone, a date is in UTC and a time is local. *)
let parse text =
  let size = String.length text in
  let digits at count =
    let part = if at + count <= size then String.sub text at count else "" in
    if Text.is_digits part then int_of_string ("0u" ^ part) else raise Exit
  in
  let is at char = at < size && text.[at] = char in
  let demand condition = if not condition then raise Exit in
  let date () =
    demand (is 4 '-' && is 7 '-');
    let month = digits 5 2 and day = digits 8 2 in
    demand (month >= 1 && month <= 12 && day >= 1 && day <= 31);
    float_of_int (Calendar.days_before ~year:(digits 0 4) ~month ~day) *. Calendar.day_ms
  in
  let rec fraction_end at = if at < size && text.[at] >= '0' && text.[at] <= '9' then fraction_end (at + 1) else at in
  let clock () =
    demand (is 10 'T' && is 13 ':');
    let hour = digits 11 2 and minute = digits 14 2 in
    let second, stop = if is 16 ':' then (digits 17 2, 19) else (0, 16) in
    let stop_fraction = if stop = 19 && is 19 '.' then fraction_end 20 else stop in
    demand (stop_fraction <> 20);
    let millis =
      if stop_fraction = stop then 0
      else digits 20 (min 3 (stop_fraction - 20)) * [| 0; 100; 10; 1 |].(min 3 (stop_fraction - 20))
    in
    let time = (((((hour * 60) + minute) * 60) + second) * 1000) + millis in
    demand (minute < 60 && second < 60 && (hour < 24 || time = 86_400_000));
    (float_of_int time, stop_fraction)
  in
  let zone at =
    if at = size then None
    else if at + 1 = size && (is at 'Z' || is at 'z') then Some 0.
    else (
      demand (is at '+' || is at '-');
      let colon = if is (at + 3) ':' then 1 else 0 in
      demand (at + 5 + colon = size);
      let hours = digits (at + 1) 2 and minutes = digits (at + 3 + colon) 2 in
      demand (hours < 24 && minutes < 60);
      let offset = float_of_int (((hours * 60) + minutes) * 60_000) in
      Some (if is at '-' then -.offset else offset))
  in
  match
    let day = date () in
    if size = 10 then day
    else
      let time, stop = clock () in
      match zone stop with Some offset -> day +. time -. offset | None -> of_local (day +. time)
  with
  | time -> time
  | exception Exit -> Float.nan
