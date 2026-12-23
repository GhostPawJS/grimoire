(** Groups of similar notes that belong to no spell: signs of one that is missing. *)

(* Neighboring words. *)
let bigrams text =
  let rec pairs = function
    | a :: (b :: _ as rest) -> (a ^ " " ^ b) :: pairs rest
    | _ -> []
  in
  pairs (Text.words (Text.lowercase text))

(** The most frequent neighboring words; of equally frequent ones, those that came first. *)
let top_terms ?(limit = 5) texts =
  let counts = Tbl.create () in
  List.iter
    (fun term -> Tbl.set counts term (1 + Option.value (Tbl.find counts term) ~default:0))
    (List.concat_map bigrams texts);
  Tbl.keys counts
  |> List.map (fun term -> (term, Option.get (Tbl.find counts term)))
  |> List.stable_sort (fun (_, a) (_, b) -> compare (b : int) a)
  |> List.filteri (fun index _ -> index < limit)
  |> List.map fst

type note = { id : int; source : string; content : string }

(** Sets of positions that are linked, directly or through others. *)
let link_groups size is_linked =
  let parents = Array.init size Fun.id in
  let rec find at =
    let parent = parents.(at) in
    if parent = at then at
    else (
      parents.(at) <- parents.(parent);
      find parents.(at))
  in
  for a = 0 to size - 1 do
    for b = a + 1 to size - 1 do
      if is_linked a b then parents.(find a) <- find b
    done
  done;
  let groups = Tbl.create () in
  for at = size - 1 downto 0 do
    let root = find at in
    Tbl.set groups root (at :: Option.value (Tbl.find groups root) ~default:[])
  done;
  (* The group of the first position comes first. *)
  List.map (fun root -> Option.get (Tbl.find groups root)) (Tbl.keys groups)
  |> List.sort (fun a b -> compare (List.hd a : int) (List.hd b))

let read_note =
  let id = Db.col 0 "id" and source = Db.col 1 "source" and content = Db.col 2 "content" in
  fun row -> { id = Db.int row id; source = Db.text row source; content = Db.text row content }

let c_notes = Db.col 0 "note_ids"

(** Clusters of at least three notes from two sources that no spell and no draft covers. *)
let find db ~threshold =
  let drafted = Tbl.create () in
  List.iter
    (List.iter (fun id -> Tbl.set drafted (Num.of_text (Json.display id)) ()))
    (Db.all db "SELECT note_ids FROM spell_drafts WHERE status = 'pending'" [] (fun row ->
         Json.items (Json.parse (Db.text row c_notes))));
  let notes =
    Db.all db
      "SELECT id, source, content FROM spell_notes WHERE domain IS NULL AND status = 'pending' ORDER BY id" []
      read_note
    |> List.filter (fun note -> not (Tbl.mem drafted (float_of_int note.id)))
    |> Array.of_list
  in
  if Array.length notes < 3 then []
  else
    let pieces = Array.map (fun note -> Trigrams.of_text note.content) notes in
    link_groups (Array.length notes) (fun a b -> Trigrams.similarity pieces.(a) pieces.(b) >= threshold)
    |> List.filter_map (fun group ->
           let members = List.map (Array.get notes) group in
           let sources = List.length (List.sort_uniq compare (List.map (fun note -> note.source) members)) in
           if List.length members < 3 || sources < 2 then None
           else
             Some
               {
                 Health.notes = List.map (fun note -> note.id) members;
                 sources;
                 terms = top_terms (List.map (fun note -> note.content) members);
               })
