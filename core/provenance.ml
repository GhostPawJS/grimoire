(** Where adopted spells came from. *)

type source = {
  kind : string;  (** agentskillhub, github or local *)
  url : string option;
  repo : string option;
  path : string option;
  commit : string option;
  version : string option;
}

let local = { kind = "local"; url = None; repo = None; path = None; commit = None; version = None }

type t = { spell : string; source : source; imported : string; updated : string option }

let install db =
  Db.exec db
    {|
		CREATE TABLE IF NOT EXISTS spell_provenance (
			spell_path     TEXT PRIMARY KEY,
			source_type    TEXT NOT NULL CHECK(source_type IN ('agentskillhub','github','local')),
			source_url     TEXT,
			source_repo    TEXT,
			source_path    TEXT,
			source_commit  TEXT,
			source_version TEXT,
			imported_at    TEXT NOT NULL,
			updated_at     TEXT
		)
	|}

let columns =
  "spell_path, source_type, source_url, source_repo, source_path, source_commit, source_version, imported_at, updated_at"

let read =
  let spell = Db.col 0 "spell_path" and kind = Db.col 1 "source_type" and url = Db.col 2 "source_url" in
  let repo = Db.col 3 "source_repo" and path = Db.col 4 "source_path" and commit = Db.col 5 "source_commit" in
  let version = Db.col 6 "source_version" and imported = Db.col 7 "imported_at" and updated = Db.col 8 "updated_at" in
  let optional = Db.text_opt in
  fun row ->
    {
      spell = Db.text row spell;
      source =
        {
          kind = Db.text row kind;
          url = optional row url;
          repo = optional row repo;
          path = optional row path;
          commit = optional row commit;
          version = optional row version;
        };
      imported = Db.text row imported;
      updated = optional row updated;
    }

let all db = Db.all db ("SELECT " ^ columns ^ " FROM spell_provenance ORDER BY spell_path ASC") [] read

let find db spell =
  Db.one db ("SELECT " ^ columns ^ " FROM spell_provenance WHERE spell_path = ?") [ Db.of_text spell ] read

let params source =
  Db.of_text source.kind
  :: List.map Db.of_text_opt [ source.url; source.repo; source.path; source.commit; source.version ]

let now () = Db.of_text (Calendar.to_iso (Clock.now ()))

let record db spell source =
  Db.run db
    "INSERT INTO spell_provenance (spell_path, source_type, source_url, source_repo, source_path, source_commit, source_version, imported_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"
    ((Db.of_text spell :: params source) @ [ now () ])

(** Whether there was a record to update. *)
let try_update db spell source =
  Db.change db
    "UPDATE spell_provenance SET source_type = ?, source_url = ?, source_repo = ?, source_path = ?, source_commit = ?, source_version = ?, updated_at = ? WHERE spell_path = ?"
    (params source @ [ now (); Db.of_text spell ])
  > 0

(** Whether there was a record to delete. *)
let try_delete db spell =
  Db.change db "DELETE FROM spell_provenance WHERE spell_path = ?" [ Db.of_text spell ] > 0

let demand spell found = if not found then Fault.raise_ Not_found ("Provenance for " ^ spell ^ " not found")
let update db spell source = demand spell (try_update db spell source)
let delete db spell = demand spell (try_delete db spell)
