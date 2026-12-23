(** The rows that callers read by the thousands, as objects of one shape and without a detour:
    what {!Codec} makes of the same records takes longer until V8 has warmed up to it. *)

let nullable row column = Given.nullable Json.text (Db.text_opt row column)

external json : _ Js.t -> Json.t = "%identity"

let note row =
  json
    [%mel.obj
      {
        id = Db.int row "id";
        source = Db.text row "source";
        sourceId = nullable row "source_id";
        content = Db.text row "content";
        domain = nullable row "domain";
        status = Db.text row "status";
        distilledBy = nullable row "distilled_by";
        createdAt = Db.real row "created_at";
      }]

let event row =
  json
    [%mel.obj
      {
        id = Db.int row "id";
        spell = Db.text row "spell";
        event = Db.text row "event";
        contextId = nullable row "context_id";
        ts = Db.real row "ts";
      }]

let all read db (sql, params) =
  let found = [||] in
  Db.iter db sql params (fun row -> ignore (Json.push found (read row)));
  Json.of_array found
