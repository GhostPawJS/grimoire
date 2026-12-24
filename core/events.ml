(** What happened to spells, and how much attention they get from it. *)

type kind = Read | Seal | Inscribe | Shelve | Unshelve | Move | Hone | Adopt

let kinds =
  [
    ("read", Read);
    ("seal", Seal);
    ("inscribe", Inscribe);
    ("shelve", Shelve);
    ("unshelve", Unshelve);
    ("move", Move);
    ("hone", Hone);
    ("adopt", Adopt);
  ]

let kind_name kind = fst (List.find (fun (_, known) -> known = kind) kinds)

let install db =
  Db.exec db
    {|
		CREATE TABLE IF NOT EXISTS spell_events (
			id         INTEGER PRIMARY KEY,
			spell      TEXT    NOT NULL,
			event      TEXT    NOT NULL CHECK(event IN ('read','seal','inscribe','shelve','unshelve','move','hone','adopt')),
			context_id TEXT,
			ts         INTEGER NOT NULL
		)
	|};
  Db.exec db {|
		CREATE INDEX IF NOT EXISTS idx_events_spell ON spell_events(spell, event, id)
	|};
  Db.exec db {|
		CREATE INDEX IF NOT EXISTS idx_events_ts ON spell_events(ts)
	|}

type t = { id : int; spell : string; event : string; context : string option; time : float }

(** Records an event under any name; the table refuses unknown ones. *)
let log_named db ?context ~now spell event =
  Db.insert db "INSERT INTO spell_events (spell, event, context_id, ts) VALUES (?, ?, ?, ?)"
    [ Db.of_text spell; Db.of_text event; Db.of_text_opt context; Exact.real now ]

let log db ?context ~now spell kind = log_named db ?context ~now spell (kind_name kind)

let read_event =
  let id = Db.col 0 "id" and spell = Db.col 1 "spell" and event = Db.col 2 "event" in
  let context = Db.col 3 "context_id" and time = Db.col 4 "ts" in
  fun row ->
    {
      id = Db.int row id;
      spell = Db.text row spell;
      event = Db.text row event;
      context = Db.text_opt row context;
      time = Db.real row time;
    }

let query_since time =
  ("SELECT id, spell, event, context_id, ts FROM spell_events WHERE ts >= ? ORDER BY id ASC", [ Db.of_real time ])

let since db time =
  let sql, params = query_since time in
  Db.all db sql params read_event

(* {1 Resonance} *)

type resonance = { weight : float; reads : int; last_seal : float option }

let color weight =
  if weight < 1. then "grey" else if weight < 3. then "green" else if weight < 6. then "yellow" else "orange"

let c_time = Db.col 0 "ts"

(** How often a spell was read since it was last sealed; older reads weigh less. *)
let resonance db ~half_life ~now spell =
  let last_seal =
    Db.one db "SELECT ts FROM spell_events WHERE spell = ? AND event = 'seal' ORDER BY id DESC LIMIT 1"
      [ Db.of_text spell ]
      (fun row -> Db.real row c_time)
  in
  let weight = ref 0. and reads = ref 0 in
  let visit row =
    let days = (now -. Db.real row c_time) /. Calendar.day_ms in
    weight := !weight +. Num.exp (-.days /. half_life);
    incr reads
  in
  (match last_seal with
  | None ->
      Db.iter db "SELECT ts FROM spell_events WHERE spell = ? AND event = 'read' ORDER BY id"
        [ Db.of_text spell ] visit
  | Some time ->
      Db.iter db "SELECT ts FROM spell_events WHERE spell = ? AND event = 'read' AND ts > ? ORDER BY id"
        [ Db.of_text spell; Db.of_real time ]
        visit);
  { weight = !weight; reads = !reads; last_seal }

let c_spell = Db.col 0 "spell"

let all_resonance db ~half_life ~now =
  List.map
    (fun spell -> (spell, resonance db ~half_life ~now spell))
    (Db.all db "SELECT DISTINCT spell FROM spell_events" [] (fun row -> Db.text row c_spell))
