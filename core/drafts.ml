(** Proposals for spells that nobody has written yet. *)

type t = {
  id : int;
  title : string;
  rationale : string;
  notes : Json.t;
  chapter : string;
  status : string;
  created : float;
}

let install db =
  Db.exec db
    {|
		CREATE TABLE IF NOT EXISTS spell_drafts (
			id         INTEGER PRIMARY KEY,
			title      TEXT    NOT NULL,
			rationale  TEXT    NOT NULL,
			note_ids   TEXT    NOT NULL,
			chapter    TEXT    NOT NULL,
			status     TEXT    NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','dismissed')),
			created_at INTEGER NOT NULL
		)
	|};
  Db.exec db {|
		CREATE INDEX IF NOT EXISTS idx_drafts_status ON spell_drafts(status)
	|}

let read =
  let id = Db.col 0 "id" and title = Db.col 1 "title" and rationale = Db.col 2 "rationale" in
  let notes = Db.col 3 "note_ids" and chapter = Db.col 4 "chapter" and status = Db.col 5 "status" in
  let created = Db.col 6 "created_at" in
  fun row ->
    {
      id = Db.int row id;
      title = Db.text row title;
      rationale = Db.text row rationale;
      notes = Json.parse (Db.text row notes);
      chapter = Db.text row chapter;
      status = Db.text row status;
      created = Db.real row created;
    }

let pending db =
  Db.all db
    "SELECT id, title, rationale, note_ids, chapter, status, created_at FROM spell_drafts WHERE status = 'pending' ORDER BY id DESC"
    [] read

let c_count = Db.col 0 "count"

let count_pending db =
  Option.value ~default:0
    (Db.one db "SELECT COUNT(*) as count FROM spell_drafts WHERE status = 'pending'" [] (fun row -> Db.int row c_count))

let submit db ~now ~title ~rationale ~notes ~chapter =
  Db.insert db
    "INSERT INTO spell_drafts (title, rationale, note_ids, chapter, status, created_at) VALUES (?, ?, ?, ?, ?, ?)"
    [
      Db.of_text title;
      Db.of_text rationale;
      Db.of_text (Json.print notes);
      Db.of_text chapter;
      Db.of_text "pending";
      Exact.real now;
    ]

let settle db id status =
  let changed =
    Db.change db ("UPDATE spell_drafts SET status = '" ^ status ^ "' WHERE id = ? AND status = 'pending'") [ Db.of_real id ]
  in
  if changed = 0 then Fault.raise_ Not_found ("Draft " ^ Num.to_string id ^ " not found or not pending")

let approve db id = settle db id "approved"
let dismiss db id = settle db id "dismissed"
