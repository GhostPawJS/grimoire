(** Takes stock of all spells: health, staleness, and where the pending notes belong. *)

type options = {
  now : float;
  stale_days : float;
  dormant_days : float;
  oversize_lines : float;
  half_life : float;
  routing_threshold : float;
  clustering_threshold : float;
}

let defaults now =
  {
    now;
    stale_days = Defaults.stale_days;
    dormant_days = Defaults.dormant_days;
    oversize_lines = float_of_int Defaults.oversize_lines;
    half_life = Defaults.resonance_half_life;
    routing_threshold = Defaults.routing_threshold;
    clustering_threshold = Defaults.clustering_threshold;
  }

(* {1 Measures} *)

(** Seals of the last 30 days, less those of the 30 days before. *)
let seal_velocity times now =
  let recent = now -. (30. *. Calendar.day_ms) in
  let previous = recent -. (30. *. Calendar.day_ms) in
  List.fold_left
    (fun sum time -> if time >= recent then sum + 1 else if time >= previous then sum - 1 else sum)
    0 times

let health ~staleness ~oversize ~weight =
  Num.max 0. (Num.min 1. ((1. -. staleness) *. (1. -. oversize) *. weight))

type staleness = { is_stale : bool; is_dormant : bool; staleness : float }

(** Stale: in use, but long not sealed. Dormant: not in use. *)
let staleness ~last_seal ~last_read ~now ~stale_days ~dormant_days =
  let days time = (now -. time) /. Calendar.day_ms in
  let since_seal = days last_seal in
  {
    staleness = Num.min 1. (since_seal /. stale_days);
    is_dormant = (match last_read with None -> true | Some time -> days time >= dormant_days);
    is_stale =
      (since_seal >= stale_days && match last_read with None -> false | Some time -> days time < dormant_days);
  }

type balance = { chapter : string; spells : int; notes : int; load : float }

(** Pending notes for each spell of a chapter, by chapter. *)
let balance spells notes =
  let chapters = Tbl.create () in
  List.iter (fun chapter -> Tbl.set chapters chapter ()) (Tbl.keys spells @ Tbl.keys notes);
  let count table chapter = Option.value (Tbl.find table chapter) ~default:0 in
  Tbl.keys chapters
  |> List.map (fun chapter -> (Text.sort_key chapter, chapter))
  |> List.stable_sort (fun (a, _) (b, _) -> Text.compare_keys a b)
  |> List.map (fun (_, chapter) ->
         let spells = count spells chapter and notes = count notes chapter in
         let load = if spells > 0 then float_of_int notes /. float_of_int spells else 0. in
         { chapter; spells; notes; load })

(* {1 Notes} *)

let read_note =
  let id = Db.col 0 "id" and content = Db.col 1 "content" in
  fun row -> (Db.int row id, Db.text row content)

(** Assigns pending notes to the spell with the most similar description; answers how many. *)
let route db descriptions ~threshold =
  let notes =
    Db.all db "SELECT id, content FROM spell_notes WHERE domain IS NULL AND status = 'pending'" [] read_note
  in
  if notes = [] then 0
  else
    let candidates = List.map (fun (path, description) -> (path, Trigrams.of_text description)) descriptions in
    let route_note routed (id, content) =
      let pieces = Trigrams.of_text content in
      let closest =
        List.fold_left
          (fun ((_, best) as closest) (path, candidate) ->
            let score = Trigrams.similarity pieces candidate in
            if score > best then (Some path, score) else closest)
          (None, 0.) candidates
      in
      match closest with
      | Some path, score when score > threshold ->
          Db.run db "UPDATE spell_notes SET domain = ? WHERE id = ?" [ Db.of_text path; Db.of_int id ];
          routed + 1
      | _ -> routed
    in
    List.fold_left route_note 0 notes

let read_spell_time =
  let spell = Db.col 0 "spell" and time = Db.col 1 "ts" in
  fun row -> (Db.text row spell, Db.real row time)

let c_domain = Db.col 0 "domain"
let c_count = Db.col 1 "cnt"

let notes_by_chapter db =
  let notes = Tbl.create () in
  Db.iter db
    "SELECT domain, COUNT(*) as cnt FROM spell_notes WHERE status = 'pending' AND domain IS NOT NULL GROUP BY domain"
    []
    (fun row ->
      let chapter = List.hd (Text.split (Db.text row c_domain) "/") in
      Tbl.set notes chapter (Db.int row c_count + Option.value (Tbl.find notes chapter) ~default:0));
  notes

(* {1 The run} *)

type events = { seals : (string, float list) Tbl.t; reads : (string, float) Tbl.t }

(* Seals latest first. *)
let events db =
  let seals = Tbl.create () and reads = Tbl.create () in
  Db.iter db "SELECT spell, ts FROM spell_events WHERE event = 'seal' ORDER BY spell, ts" [] (fun row ->
      let spell, time = read_spell_time row in
      Tbl.set seals spell (time :: Option.value (Tbl.find seals spell) ~default:[]));
  Db.iter db "SELECT spell, MAX(ts) as ts FROM spell_events WHERE event = 'read' GROUP BY spell" [] (fun row ->
      let spell, time = read_spell_time row in
      Tbl.set reads spell time);
  { seals; reads }

let rec last = function [] -> None | [ value ] -> Some value | _ :: rest -> last rest
let grace = 14. *. Calendar.day_ms

type finding = { path : string; parsed : Skill_md.t option; state : staleness; is_oversized : bool; is_idle : bool; score : float; velocity : int }

let examine db options events root (place : Spell.place) =
  match Spell.content root place.path with
  | exception error when Fault.is_own error -> None
  | content ->
      let parsed = Skill_md.parse content in
      let lines = float_of_int (Skill_md.body_lines content parsed) in
      let resonance = Events.resonance db ~half_life:options.half_life ~now:options.now place.path in
      let state =
        staleness
          ~last_seal:(Option.value resonance.last_seal ~default:options.now)
          ~last_read:(Tbl.find events.reads place.path) ~now:options.now ~stale_days:options.stale_days
          ~dormant_days:options.dormant_days
      in
      let seals = Option.value (Tbl.find events.seals place.path) ~default:[] in
      let first_seal = Option.value (last seals) ~default:options.now in
      Some
        {
          path = place.path;
          parsed = Result.to_option parsed;
          state;
          is_oversized = lines > options.oversize_lines;
          is_idle = state.is_dormant && options.now -. first_seal >= grace;
          score =
            health ~staleness:state.staleness
              ~oversize:(Num.min 1. (lines /. options.oversize_lines))
              ~weight:(Num.min 1. (resonance.weight /. 6.));
          velocity = seal_velocity seals options.now;
        }

let texts list = Json.list Json.text list

let cluster_to_json (cluster : Health.cluster) =
  Json.record
    [
      ("noteIds", Json.list Json.int cluster.notes);
      ("memberCount", Json.int (List.length cluster.notes));
      ("sourceCount", Json.int cluster.sources);
      ("suggestedTerms", texts cluster.terms);
    ]

let table_to_json table encode =
  Json.dictionary (List.map (fun (key, value) -> (key, encode value)) (Tbl.bindings table))

(* Overdue notes expire first, then those above the cap. *)
let expire_notes db now =
  ignore (Notes.expire_before db (now -. (Defaults.note_expiry_days *. Calendar.day_ms)));
  Db.change db
    "UPDATE spell_notes SET status = 'expired' WHERE id IN (SELECT id FROM spell_notes WHERE status = 'pending' ORDER BY created_at DESC, id DESC LIMIT -1 OFFSET ?)"
    [ Db.of_int Defaults.note_cap ]

let take_stock (context : Git.context) db options =
  let places = Spell.discover context.root in
  let ranks = Spell.ranks context in
  let findings = List.filter_map (examine db options (events db) context.root) places in
  let spells = Tbl.create () in
  List.iter
    (fun (place : Spell.place) ->
      Tbl.set spells place.chapter (1 + Option.value (Tbl.find spells place.chapter) ~default:0))
    places;
  let descriptions =
    List.filter_map
      (fun { path; parsed; _ } ->
        Option.map (fun (parsed : Skill_md.t) -> (path, parsed.frontmatter.description)) parsed)
      findings
  in
  let routed_notes = route db descriptions ~threshold:options.routing_threshold in
  let clusters = Clusters.find db ~threshold:options.clustering_threshold in
  let paths test = texts (List.filter_map (fun finding -> if test finding then Some finding.path else None) findings) in
  let by_path encode = Json.dictionary (List.map (fun finding -> (finding.path, encode finding)) findings) in
  {
    Health.computed_at = Calendar.to_iso options.now;
    spells = List.length places;
    chapters = table_to_json spells Json.int;
    ranks = table_to_json ranks Json.int;
    stale = paths (fun finding -> finding.state.is_stale);
    dormant = paths (fun finding -> finding.is_idle);
    oversized = paths (fun finding -> finding.is_oversized);
    pending_notes = Notes.count_pending db;
    routed_notes;
    clusters = Json.list cluster_to_json clusters;
    drafts = Drafts.count_pending db;
    balance =
      Json.dictionary
        (List.map (fun { chapter; load; _ } -> (chapter, Json.number load)) (balance spells (notes_by_chapter db)));
    health = by_path (fun finding -> Json.number finding.score);
    velocity = by_path (fun finding -> Json.int finding.velocity);
  }

type warning = Notes_expired of int | Projected

(** Runs the catalogue and stores its result. For a time in the future it only answers what the
    result would be: nothing is stored, and the number is 0. *)
let run (context : Git.context) db options =
  let is_projected = options.now > Clock.now () +. 60_000. in
  let result = ref None in
  ignore
    (Db.attempt db (fun () ->
         let expired = expire_notes db options.now in
         let snapshot = take_stock context db options in
         let warnings =
           (if expired > 0 then [ Notes_expired expired ] else []) @ if is_projected then [ Projected ] else []
         in
         result := Some (warnings, (if is_projected then 0 else Health.save db snapshot), snapshot);
         not is_projected));
  Option.get !result
