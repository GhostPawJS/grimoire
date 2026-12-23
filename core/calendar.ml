(** Proleptic Gregorian calendar arithmetic; only the zone rules come from the platform. *)

let day_ms = 86_400_000.

(* Years start in March, so leap days fall at the end (Hinnant's days-from-civil). *)
let days_before ~year ~month ~day =
  let year = if month <= 2 then year - 1 else year in
  let era = (if year >= 0 then year else year - 399) / 400 in
  let of_era = year - (era * 400) in
  let of_year = (((153 * if month > 2 then month - 3 else month + 9) + 2) / 5) + day - 1 in
  (era * 146097) + (of_era * 365) + (of_era / 4) - (of_era / 100) + of_year - 719468

(** Year, month and day, counted in days since the epoch. *)
let civil days =
  let shifted = days + 719468 in
  let era = (if shifted >= 0 then shifted else shifted - 146096) / 146097 in
  let of_era = shifted - (era * 146097) in
  let year = (of_era - (of_era / 1460) + (of_era / 36524) - (of_era / 146096)) / 365 in
  let of_year = of_era - ((365 * year) + (year / 4) - (year / 100)) in
  let month = ((5 * of_year) + 2) / 153 in
  ( year + (era * 400) + (if month >= 10 then 1 else 0),
    (if month < 10 then month + 3 else month - 9),
    of_year - (((153 * month) + 2) / 5) + 1 )

(** [2026-01-31T09:05:00.000Z], as [toISOString] writes it. *)
let to_iso time =
  let time = if time < 0. then -.floor (-.time) else floor time in
  if not (Num.max time (-.time) <= 8.64e15) then Fault.other "Invalid time value";
  let days = floor (time /. day_ms) in
  let rest = int_of_float (time -. Num.unfused (days *. day_ms)) in
  let year, month, day = civil (int_of_float days) in
  let pad width number =
    let digits = string_of_int number in
    Text.sub "000000" 0 (width - Text.length digits) ^ digits
  in
  let year =
    if year < 0 then "-" ^ pad 6 (-year) else if year > 9999 then "+" ^ pad 6 year else pad 4 year
  in
  let seconds = rest / 1000 in
  year ^ "-" ^ pad 2 month ^ "-" ^ pad 2 day ^ "T"
  ^ pad 2 (seconds / 3600)
  ^ ":"
  ^ pad 2 (seconds / 60 mod 60)
  ^ ":"
  ^ pad 2 (seconds mod 60)
  ^ "."
  ^ pad 3 (rest mod 1000)
  ^ "Z"

(** Refuses what is no moment in time. *)
let check now =
  if not (Num.is_finite now && now >= 0.) then
    Fault.raise_ Validation "now must be a finite non-negative number"
