(** How far a spell has come, by its rank: the number of commits that changed it. *)

type t = Uncheckpointed | Apprentice | Journeyman | Expert | Master

let of_rank rank =
  if rank <= 0 then Uncheckpointed
  else if rank <= 2 then Apprentice
  else if rank <= 5 then Journeyman
  else if rank <= 9 then Expert
  else Master

let name = function
  | Uncheckpointed -> "Uncheckpointed"
  | Apprentice -> "Apprentice"
  | Journeyman -> "Journeyman"
  | Expert -> "Expert"
  | Master -> "Master"

let seals_to_next rank =
  match of_rank rank with
  | Uncheckpointed -> 1 - rank
  | Apprentice -> 3 - rank
  | Journeyman -> 6 - rank
  | Expert -> 10 - rank
  | Master -> 0
