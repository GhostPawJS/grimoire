(** Observations from practice, waiting to be worked into a spell. *)

type t = {
  id : int;
  source : string;
  source_id : string option;
  content : string;
  domain : string option;
  status : string;
  distilled_by : string option;
  created : float;
}

let install db =
  Db.exec db
    {|
		CREATE TABLE IF NOT EXISTS spell_notes (
			id            INTEGER PRIMARY KEY,
			source        TEXT    NOT NULL,
			source_id     TEXT,
			content       TEXT    NOT NULL,
			domain        TEXT,
			status        TEXT    NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','distilled','expired')),
			distilled_by  TEXT,
			created_at    INTEGER NOT NULL
		)
	|};
  Db.exec db {|
		CREATE INDEX IF NOT EXISTS idx_notes_status ON spell_notes(status, domain)
	|}

let columns = "id, source, source_id, content, domain, status, distilled_by, created_at"

let read =
  let id = Db.col 0 "id" and source = Db.col 1 "source" and source_id = Db.col 2 "source_id" in
  let content = Db.col 3 "content" and domain = Db.col 4 "domain" and status = Db.col 5 "status" in
  let distilled_by = Db.col 6 "distilled_by" and created = Db.col 7 "created_at" in
  fun row ->
    {
      id = Db.int row id;
      source = Db.text row source;
      source_id = Db.text_opt row source_id;
      content = Db.text row content;
      domain = Db.text_opt row domain;
      status = Db.text row status;
      distilled_by = Db.text_opt row distilled_by;
      created = Db.real row created;
    }

(* {1 Reading} *)

(** The latest notes; a negative limit means all. *)
let query ?status ?domain ?(limit = 100.) ?(offset = 0.) () =
  let conditions =
    List.filter_map
      (fun (column, value) -> Option.map (fun value -> (column ^ " = ?", Db.of_text value)) value)
      [ ("status", status); ("domain", domain) ]
  in
  let where = if conditions = [] then "" else "WHERE " ^ Text.concat " AND " (List.map fst conditions) in
  ( "SELECT " ^ columns ^ " FROM spell_notes " ^ where ^ " ORDER BY id DESC LIMIT ? OFFSET ?",
    List.map snd conditions @ [ Db.of_real limit; Db.of_real offset ] )

let list ?status ?domain ?limit ?offset db =
  let sql, params = query ?status ?domain ?limit ?offset () in
  Db.all db sql params read

let pending ?domain db = list ~status:"pending" ?domain ~limit:(-1.) db
let c_count = Db.col 0 "count"

let count_pending db =
  Option.value ~default:0
    (Db.one db "SELECT COUNT(*) as count FROM spell_notes WHERE status = 'pending'" [] (fun row -> Db.int row c_count))

type count = { source : string; domain : string option; count : int }

let counts =
  let source = Db.col 0 "source" and domain = Db.col 1 "domain" and count = Db.col 2 "count" in
  fun db ->
    Db.all db "SELECT source, domain, COUNT(*) as count FROM spell_notes GROUP BY source, domain" []
      (fun row -> { source = Db.text row source; domain = Db.text_opt row domain; count = Db.int row count })

let exists db id = Db.one db "SELECT id FROM spell_notes WHERE id = ?" [ Db.of_real id ] ignore <> None

(** Refuses numbers that belong to no note. *)
let check_ids db ids =
  match List.filter (fun id -> not (exists db id)) ids with
  | [] -> ()
  | missing ->
      Fault.raise_ Not_found
        ("Notes not found: "
        ^ Text.concat ", " (List.map Num.to_string missing)
        ^ ". Review pending notes and retry with existing IDs.")

(* {1 Writing} *)

let drop db ?source_id ?domain ~now ~source content =
  Db.insert db
    "INSERT INTO spell_notes (source, source_id, content, domain, status, created_at) VALUES (?, ?, ?, ?, ?, ?)"
    [
      Db.of_text source;
      Db.of_text_opt source_id;
      Db.of_text (Text.collapse_spaces content);
      Db.of_text_opt domain;
      Db.of_text "pending";
      Db.of_real now;
    ]

let distill db id path =
  let changed =
    Db.change db
      "UPDATE spell_notes SET status = 'distilled', distilled_by = ? WHERE id = ? AND status = 'pending'"
      [ Db.of_text path; Db.of_real id ]
  in
  if changed = 0 then Fault.raise_ Not_found ("Note " ^ Num.to_string id ^ " not found or not pending")

(** Expires pending notes from before a time; answers how many. *)
let expire_before db time =
  Db.change db "UPDATE spell_notes SET status = 'expired' WHERE status = 'pending' AND created_at < ?" [ Db.of_real time ]

(** Expires all but the latest pending notes; answers how many. *)
let keep_latest db cap =
  Db.change db
    "UPDATE spell_notes SET status = 'expired' WHERE status = 'pending' AND id NOT IN (SELECT id FROM spell_notes WHERE status = 'pending' ORDER BY created_at DESC LIMIT ?)"
    [ Db.of_real cap ]
