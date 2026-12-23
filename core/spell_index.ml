(** The overview of all spells, and searching it. *)

type entry = { place : Spell.place; rank : int; description : string; body : string }

let compare_paths a b = Text.compare_keys (Text.sort_key a.place.path) (Text.sort_key b.place.path)

(* Sorts by numbers first and names last, computing each name's key only once. *)
let sort compare entries =
  List.map (fun entry -> (Text.sort_key entry.place.path, entry)) entries
  |> List.stable_sort (fun (key_a, a) (key_b, b) ->
         match compare a b with 0 -> Text.compare_keys key_a key_b | order -> order)
  |> List.map snd

let by_rank a b = compare (b.rank : int) a.rank

(** The spells with valid front matter, those of the highest rank first. *)
let build ?chapters (context : Git.context) =
  let places = Spell.discover context.root in
  let dir = Git_dir.of_context context in
  let ranks = if Files.exists dir then History.ranks dir else History.no_ranks in
  let is_wanted (place : Spell.place) =
    match chapters with Some chapters -> List.mem place.chapter chapters | None -> true
  in
  List.filter_map
    (fun (place : Spell.place) ->
      match if is_wanted place then Skill_md.parse (Spell.content context.root place.path) else Error "" with
      | Ok { frontmatter; body } ->
          Some { place; rank = History.rank ranks place.path; description = frontmatter.description; body }
      | Error _ -> None
      | exception error when Fault.is_own error -> None)
    places
  |> sort by_rank

(** The overview as a prompt shows it, from the path, tier and description of each spell. *)
let print = function
  | [] -> "## Grimoire\n\nYou have 0 spells.\n"
  | spells ->
      let count = List.length spells in
      let line (path, tier, description) = "- " ^ path ^ " [" ^ tier ^ "]: " ^ description in
      "## Grimoire\n\nYou have " ^ string_of_int count ^ " spell"
      ^ (if count = 1 then "" else "s")
      ^ {js| — earned procedures from real experience.|js} ^ "\n\n"
      ^ Text.concat "\n" (List.map line spells)
      ^ "\n"

let summary entry = (entry.place.path, Tier.name (Tier.of_rank entry.rank), entry.description)

(* {1 Searching} *)

let common = [ "a"; "an"; "the"; "to"; "of"; "on"; "in"; "is"; "do"; "how"; "i"; "and"; "up"; "set"; "for"; "with" ]

(* A word without its most frequent endings. *)
let stem word =
  let size = Text.length word in
  let without ending = Text.sub word 0 (size - Text.length ending) in
  if size <= 4 then word
  else match List.find_opt (Text.ends_with word) [ "ing"; "ed"; "es"; "s" ] with Some ending -> without ending | None -> word

let terms text =
  List.filter_map
    (fun word -> if Text.length word >= 2 && not (List.mem word common) then Some (stem word) else None)
    (Text.tokens text)

let unique words =
  let seen = Tbl.create () in
  List.iter (fun word -> Tbl.set seen word ()) words;
  Tbl.keys seen

(* How many words of each field contain each term: names, then descriptions, then bodies. *)
let count_matches wanted entry =
  let fields = [| entry.place.name; entry.description; entry.body |] in
  let words = Array.map (fun field -> if wanted = [||] then [] else terms field) fields in
  Array.map
    (fun term ->
      Array.map
        (fun words -> List.fold_left (fun count word -> if Text.contains word term then count + 1 else count) 0 words)
        words)
    wanted

(** The spells that have something to do with a query, best matches first. *)
let search entries query =
  let wanted = Array.of_list (unique (terms query)) in
  let counted = List.map (fun entry -> (entry, count_matches wanted entry)) entries in
  let total = float_of_int (List.length entries) in
  let weights =
    Array.mapi
      (fun term _ ->
        let matching = List.length (List.filter (fun (_, counts) -> Array.exists (fun n -> n > 0) counts.(term)) counted) in
        Num.log (1. +. ((total +. 1.) /. float_of_int (matching + 1))))
      wanted
  in
  let lower = Text.lowercase query in
  let pieces = Trigrams.of_text lower in
  let score (entry, counts) =
    let sum = ref 0. in
    Array.iteri
      (fun term fields ->
        Array.iteri
          (fun field count ->
            let count = float_of_int count in
            sum := !sum +. (float_of_int (3 - field) *. weights.(term) *. count /. (count +. 1.)))
          fields)
      counts;
    let name = Text.lowercase entry.place.name and description = Text.lowercase entry.description in
    let similar text = Trigrams.similarity pieces (Trigrams.of_text text) in
    let fuzzy = Num.max (similar name) (similar description) in
    !sum
    +. (if fuzzy >= 0.3 then fuzzy else 0.)
    +. if Text.contains name lower || Text.contains description lower then 1. else 0.
  in
  List.filter_map
    (fun counted ->
      let score = score counted in
      if score > 0. then Some (fst counted, score) else None)
    counted
  |> fun scored ->
  List.map (fun (entry, score) -> (Text.sort_key entry.place.path, entry, score)) scored
  |> List.stable_sort (fun (key_a, a, score_a) (key_b, b, score_b) ->
         match compare (score_b : float) score_a with
         | 0 -> ( match by_rank a b with 0 -> Text.compare_keys key_a key_b | order -> order)
         | order -> order)
  |> List.map (fun (_, entry, score) -> (entry, score))
