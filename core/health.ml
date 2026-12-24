(** Results of past catalogue runs. *)

type cluster = { notes : int list; sources : int; terms : string list }

type snapshot = {
  computed_at : string;
  spells : int;
  chapters : Json.t;
  ranks : Json.t;
  stale : Json.t;
  dormant : Json.t;
  oversized : Json.t;
  pending_notes : int;
  routed_notes : int;
  clusters : Json.t;
  drafts : int;
  balance : Json.t;
  health : Json.t;
  velocity : Json.t;
}

let install db =
  Db.exec db
    {|
		CREATE TABLE IF NOT EXISTS grimoire_health (
			id                    INTEGER PRIMARY KEY,
			computed_at           TEXT    NOT NULL,
			total_spells          INTEGER NOT NULL,
			chapter_distribution  TEXT    NOT NULL,
			rank_distribution     TEXT    NOT NULL,
			stale_spells          TEXT    NOT NULL,
			dormant_spells        TEXT    NOT NULL,
			oversized_spells      TEXT    NOT NULL,
			pending_notes         INTEGER NOT NULL,
			notes_routed          INTEGER NOT NULL,
			orphan_clusters       TEXT    NOT NULL,
			drafts_queued         INTEGER NOT NULL,
			chapter_balance       TEXT    NOT NULL,
			spell_health          TEXT    NOT NULL,
			seal_velocity         TEXT    NOT NULL
		)
	|}

let columns =
  "computed_at, total_spells, chapter_distribution, rank_distribution, stale_spells, dormant_spells, oversized_spells, pending_notes, notes_routed, orphan_clusters, drafts_queued, chapter_balance, spell_health, seal_velocity"

let save db snapshot =
  let json value = Db.of_text (Json.print value) in
  Db.insert db
    ("INSERT INTO grimoire_health (" ^ columns ^ ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)")
    [
      Db.of_text snapshot.computed_at;
      Exact.count snapshot.spells;
      json snapshot.chapters;
      json snapshot.ranks;
      json snapshot.stale;
      json snapshot.dormant;
      json snapshot.oversized;
      Exact.count snapshot.pending_notes;
      Exact.count snapshot.routed_notes;
      json snapshot.clusters;
      Exact.count snapshot.drafts;
      json snapshot.balance;
      json snapshot.health;
      json snapshot.velocity;
    ]

let c_id = Db.col 14 "id"

let read =
  let at = Db.col 0 "computed_at" and spells = Db.col 1 "total_spells" in
  let chapters = Db.col 2 "chapter_distribution" and ranks = Db.col 3 "rank_distribution" in
  let stale = Db.col 4 "stale_spells" and dormant = Db.col 5 "dormant_spells" in
  let oversized = Db.col 6 "oversized_spells" and pending = Db.col 7 "pending_notes" in
  let routed = Db.col 8 "notes_routed" and clusters = Db.col 9 "orphan_clusters" in
  let drafts = Db.col 10 "drafts_queued" and balance = Db.col 11 "chapter_balance" in
  let health = Db.col 12 "spell_health" and velocity = Db.col 13 "seal_velocity" in
  fun row ->
    let json column = Json.parse (Db.text row column) in
    {
      computed_at = Db.text row at;
      spells = Db.int row spells;
      chapters = json chapters;
      ranks = json ranks;
      stale = json stale;
      dormant = json dormant;
      oversized = json oversized;
      pending_notes = Db.int row pending;
      routed_notes = Db.int row routed;
      clusters = json clusters;
      drafts = Db.int row drafts;
      balance = json balance;
      health = json health;
      velocity = json velocity;
    }

(** The latest snapshot with its number. *)
let latest db =
  Db.one db ("SELECT " ^ columns ^ ", id FROM grimoire_health ORDER BY id DESC LIMIT 1") [] (fun row ->
      (Db.int row c_id, read row))

(* {1 Readiness} *)

type readiness = { ready : bool; reason : string; last : string option; notes : int; events : int }

let c_at = Db.col 0 "computed_at"
let c_count = Db.col 0 "cnt"

(** Whether another catalogue run would find anything new. *)
let readiness db =
  match
    Db.one db "SELECT computed_at FROM grimoire_health ORDER BY id DESC LIMIT 1" [] (fun row -> Db.text row c_at)
  with
  | None -> { ready = true; reason = "no_prior_run"; last = None; notes = 0; events = 0 }
  | Some last ->
      let time = [ Db.of_real (Clock.parse last) ] in
      let count sql = Option.value ~default:0 (Db.one db sql time (fun row -> Db.int row c_count)) in
      let notes = count "SELECT COUNT(*) as cnt FROM spell_notes WHERE status = 'pending' AND created_at > ?" in
      let events = count "SELECT COUNT(*) as cnt FROM spell_events WHERE ts > ?" in
      {
        ready = notes > 0 || events > 0;
        reason = (if notes > 0 then "new_notes" else if events > 0 then "new_events" else "idle");
        last = Some last;
        notes;
        events;
      }
