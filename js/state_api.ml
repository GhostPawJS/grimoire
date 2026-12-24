(** Notes, drafts, events, provenance, health and the registry index: what the database holds. *)

let to_text = Json.to_text
let get = Json.get
let text = Codec.text_field
let id_record id = Json.record [ ("id", Json.int id) ]
let count_record name count = Json.record [ (name, Json.int count) ]

(* {1 Notes} *)

let initNoteTables db = Notes.install db
let mapNoteRow row = Rows.note row
let normalizeNoteContent content = Text.collapse_spaces content

let drop db input =
  let now = Given.now_or_clock input in
  Notes.drop db ~now ?source_id:(text input "sourceId") ?domain:(text input "domain")
    ~source:(to_text (get input "source"))
    (to_text (get input "content"))

let dropNote db input = id_record (drop db input)

let dropNotes db inputs =
  Db.transaction db (fun () ->
      let ids = List.map (drop db) (Given.items "inputs" inputs) in
      Json.record [ ("ids", Json.list Json.int ids) ])

let distill db id path = Notes.distill db id path
let enforceNoteCap db cap = count_record "expired" (Notes.keep_latest db cap)

let expireNotes db age now =
  let now = Option.value (Given.time now) ~default:(Clock.now ()) in
  count_record "expired" (Notes.expire_before db (now -. age))

(* Here a filter of [null] is one that nothing passes. *)
let filter options name =
  let value = get options name in
  if Json.is_undefined value then None else Some (to_text value)

let listNotes db options =
  if Json.is_null options then Given.wrong_type "options must be an object";
  Notes.query ?status:(filter options "status") ?domain:(filter options "domain")
    ?limit:(Codec.number_field options "limit") ?offset:(Codec.number_field options "offset") ()
  |> Rows.all Rows.note db

let pendingNotes db domain =
  let domain = if Json.is_undefined domain then None else Some (to_text domain) in
  Rows.all Rows.note db (Notes.query ~status:"pending" ?domain ~limit:(-1.) ())

let pendingNoteCount db = Notes.count_pending db
let noteCounts db = Json.list Codec.note_count (Notes.counts db)

(* {1 Drafts} *)

let initDraftTables db = Drafts.install db
let mapDraftRow row = Codec.draft (Drafts.read row)
let pendingDrafts db = Json.list Codec.draft (Drafts.pending db)
let approveDraft db id = Drafts.approve db id
let dismissDraft db id = Drafts.dismiss db id

let submitDraft db input =
  let now = Given.now_or_clock input and field name = to_text (get input name) and notes = get input "noteIds" in
  if List.mem (Js.typeof notes) [ "undefined"; "function"; "symbol" ] then Fault.raise_ Validation "noteIds must be a list of note ids";
  id_record
    (Drafts.submit db ~now ~title:(field "title") ~rationale:(field "rationale") ~notes
       ~chapter:(field "chapter"))

(* {1 Events} *)

let initEventTables db = Events.install db
let mapEventRow row = Rows.event row
let eventsSince db time = Rows.all Rows.event db (Events.query_since time)

let logEvent db input =
  let now = Given.now_or_clock input in
  let context = Codec.field input "contextId" Json.display in
  id_record (Events.log_named db ?context ~now (to_text (get input "spell")) (to_text (get input "event")))

let half_life options = Given.number options "resonanceHalfLife" Defaults.resonance_half_life

let resonance db path options =
  Codec.resonance (Events.resonance db ~half_life:(half_life options) ~now:(Given.now_or_clock options) path)

let allResonance db options =
  Codec.all_resonance (Events.all_resonance db ~half_life:(half_life options) ~now:(Given.now_or_clock options))

(* {1 Provenance} *)

let source input : Provenance.source =
  {
    kind = to_text (get input "sourceType");
    url = text input "sourceUrl";
    repo = text input "sourceRepo";
    path = text input "sourcePath";
    commit = text input "sourceCommit";
    version = text input "sourceVersion";
  }

let spell_of input = to_text (get input "spellPath")
let initProvenanceTables db = Provenance.install db
let mapProvenanceRow row = Codec.provenance (Provenance.read row)
let allProvenance db = Json.list Codec.provenance (Provenance.all db)
let getProvenance db path = Given.missing Codec.provenance (Provenance.find db path)
let recordProvenance db input = Provenance.record db (spell_of input) (source input)
let updateProvenance db input = Provenance.update db (spell_of input) (source input)
let deleteProvenance db path = Provenance.delete db path

(* {1 Health} *)

let initHealthTables db = Health.install db

let snapshot input : Health.snapshot =
  let field = get input in
  let json name = Given.encodable name (field name) and count name = Json.to_int (field name) in
  {
    computed_at = to_text (field "computedAt");
    spells = count "totalSpells";
    chapters = json "chapterDistribution";
    ranks = json "rankDistribution";
    stale = json "staleSpells";
    dormant = json "dormantSpells";
    oversized = json "oversizedSpells";
    pending_notes = count "pendingNotes";
    routed_notes = count "notesRouted";
    clusters = json "orphanClusters";
    drafts = count "draftsQueued";
    balance = json "chapterBalance";
    health = json "spellHealth";
    velocity = json "sealVelocity";
  }

let mapHealthRow row = Codec.snapshot (Db.int row Health.c_id, Health.read row)
let saveCatalogue db input = id_record (Health.save db (snapshot input))
let readCatalogue db = Given.missing Codec.snapshot (Health.latest db)
let catalogueReadiness db = Codec.readiness (Health.readiness db)

(* {1 Registry index} *)

let initRegistryTables db = Registry.install db
let mapRegistryRow row = Codec.registry_entry (Registry.read row)
let searchIndex db query = Json.list Codec.registry_entry (Registry.search_known db query)

let upsertIndexEntry db input =
  let field name = to_text (get input name) in
  id_record
    (Registry.remember db
       {
         source = field "source";
         slug = field "slug";
         name = field "name";
         description = text input "description";
         adoptions = Codec.number_field input "adoptionCount";
         repo = text input "sourceRepo";
         path = text input "sourcePath";
         url = text input "fetchUrl";
       })
