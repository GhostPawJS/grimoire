(** Tool results: what became of a call, and what may come next. *)

type failure = {
  kind : string;
  code : string;
  message : string;
  recovery : string option;
  details : Json.t option;
}

type body = Success of Json.t | No_op of Json.t | Failure of failure
type warning = { code : string; text : string }

type t = {
  summary : string;
  entities : Json.t list;
  body : body;
  next : Json.t list;
  warnings : warning list;
}

let make ?(entities = []) ?(next = []) ?(warnings = []) summary body = { summary; entities; body; next; warnings }

let success ?entities ?next ?warnings summary fields =
  make ?entities ?next ?warnings summary (Success (Json.record fields))

let failure ?entities ?next ?warnings ?recovery ?details ~kind ~code summary message =
  make ?entities ?next ?warnings summary (Failure { kind; code; message; recovery; details })

let is_ok result = match result.body with Success _ | No_op _ -> true | Failure _ -> false

let warning_json { code; text } = Json.record [ ("code", Json.text code); ("message", Json.text text) ]

let failure_json f =
  Json.record
    ([ ("kind", Json.text f.kind); ("code", Json.text f.code); ("message", Json.text f.message) ]
    @ Codec.optional "recovery" Json.text f.recovery
    @ Codec.optional "details" Fun.id f.details)

let to_json result =
  let outcome, body =
    match result.body with
    | Success data -> ("success", ("data", data))
    | No_op data -> ("no_op", ("data", data))
    | Failure failure -> ("error", ("error", failure_json failure))
  in
  let unless_empty name encode = function [] -> [] | list -> [ (name, Json.list encode list) ] in
  Json.record
    ([
       ("ok", Json.boolean (is_ok result));
       ("outcome", Json.text outcome);
       ("summary", Json.text result.summary);
       ("entities", Json.list Fun.id result.entities);
       body;
     ]
    @ unless_empty "next" Fun.id result.next
    @ unless_empty "warnings" warning_json result.warnings)

(* {1 References} *)

let reference kind id fields = Json.record (("kind", Json.text kind) :: ("id", id) :: fields)

let spell_ref ?name ?tier path =
  reference "spell" (Json.text path) (Codec.optional "title" Json.text name @ Codec.optional "state" Json.text tier)

let tier_name rank = Tier.name (Tier.of_rank rank)
let place_ref (place : Spell.place) rank = spell_ref place.path ~name:place.name ~tier:(tier_name rank)
let ref_of_spell (spell : Spell.t) = place_ref spell.place spell.rank
let ref_of_entry (entry : Spell_index.entry) = place_ref entry.place entry.rank

let ref_of_note (note : Notes.t) =
  reference "note" (Json.int note.id)
    [ ("title", Json.text (Text.first 60 note.content)); ("state", Json.text note.status) ]

let ref_of_draft (draft : Drafts.t) =
  reference "draft" (Json.int draft.id) [ ("title", Json.text draft.title); ("state", Json.text draft.status) ]

let ref_of_provenance (p : Provenance.t) =
  let state = match p.source.repo with None -> p.source.url | repo -> repo in
  reference "provenance" (Json.text p.spell)
    [
      ("title", Json.text p.source.kind);
      ("state", match state with Some state -> Json.text state | None -> Json.undefined);
    ]

(* {1 Next steps} *)

let hint kind message ?tool ?input () =
  Json.record
    ([ ("kind", Json.text kind); ("message", Json.text message) ]
    @ Codec.optional "tool" Json.text tool
    @ Codec.optional "suggestedInput" Json.record input)

let use_tool ?input tool message = hint "use_tool" message ~tool ?input ()

let inspect_next ?(name = "") path =
  let subject = if name = "" then path else "\"" ^ name ^ "\"" in
  hint "inspect_item"
    ("Inspect spell " ^ subject ^ "; CLI --compact omits body.")
    ~tool:"inspect_grimoire_item"
    ~input:[ ("path", Json.text path) ]
    ()

let review_next ?message view =
  hint "review_view"
    (Option.value message ~default:("Review the `" ^ view ^ "` view."))
    ~tool:"review_grimoire"
    ~input:[ ("view", Json.text view) ]
    ()

let hone_message = "Seal pending changes to evolve spell ranks."
let hone_next paths = use_tool "hone_spell" hone_message ~input:[ ("paths", Codec.texts paths) ]

let search_next ?message query =
  use_tool "search_grimoire"
    (Option.value message ~default:("Search for \"" ^ query ^ "\"."))
    ~input:[ ("query", Json.text query) ]

let catalogue_next () = use_tool "run_catalogue" "Run the catalogue maintenance pass."

let manage_next ?(path = "") action =
  use_tool "manage_spell" (action ^ " the spell.")
    ~input:(("action", Json.text action) :: (if path = "" then [] else [ ("path", Json.text path) ]))

(* {1 Failures} *)

(** Translates any raised error into a failure that says how to recover. *)
let of_exn ?summary ?next ?entities error =
  let message = Fault.message error in
  let fail kind code recovery ?(hints = []) fallback =
    failure ~kind ~code ~recovery ?entities
      ~next:(Option.value next ~default:hints)
      (Option.value summary ~default:fallback)
      message
  in
  let retry = "Resolve the reported state or repository configuration and retry." in
  match Fault.code error with
  | None ->
      failure ~kind:"system" ~code:"system_error"
        (Option.value summary ~default:"An unexpected error occurred.")
        message
        ~recovery:
          "Check filesystem permissions, Git configuration, and network availability when scouting; retry after resolving the reported error."
  | Some Conflict ->
      fail "domain" "conflict"
        (if Text.contains message "force: true" then "Inspect the existing spell before replacing it."
         else "Choose another target or pass force: true to replace it.")
        message
  | Some Not_found ->
      fail "domain" "not_found"
        (if Text.starts_with message "Rollback failed" then
           "For rollback, use inspect <path> to find an existing history hash."
         else "Search by name to locate the spell.")
        message
        ~hints:
          [
            search_next "" ~message:"Search for the spell by name to find the correct path.";
            review_next "chapters" ~message:"Browse chapters to find the spell.";
          ]
  | Some Validation -> fail "protocol" "validation_failed" "Fix the invalid input fields and retry." message
  | Some State -> fail "domain" "invalid_state" retry message
  | Some Invariant -> fail "system" "system_error" retry message

(* What each action needs besides itself. *)
let required_by_action =
  [
    ("submit", [ "title"; "rationale"; "chapter" ]);
    ("approve", [ "draftId" ]);
    ("dismiss", [ "draftId" ]);
    ("shelve", [ "path" ]);
    ("unshelve", [ "path" ]);
    ("move", [ "path"; "target" ]);
    ("delete", [ "path" ]);
    ("repair", [ "path" ]);
    ("rollback", [ "path"; "ref" ]);
    ("search", [ "query" ]);
    ("adopt", [ "source" ]);
    ("apply_update", [ "path" ]);
  ]

(** Everything that is wrong with an input, or [None]. *)
let invalid_input schema input =
  let blank =
    List.filter_map
      (fun (name, value) ->
        if Json.is_text value && Text.is_blank (Json.to_text value) then Some (name ^ ": must not be empty") else None)
      (Json.fields input)
  in
  let action = if Json.is_undefined (Json.get input "action") then "" else Json.display (Json.get input "action") in
  let missing =
    List.filter_map
      (fun name ->
        if Json.is_undefined (Json.get input name) then Some (name ^ ": required for " ^ action) else None)
      (Option.value (List.assoc_opt action required_by_action) ~default:[])
  in
  let has_notes = List.exists (fun name -> Json.items (Json.get input name) <> []) [ "noteIds"; "note_ids" ] in
  let unproven =
    if action = "submit" && not has_notes then [ "noteIds or note_ids: at least one note is required" ] else []
  in
  match Json_schema.validate schema input @ blank @ missing @ unproven with
  | [] -> None
  | problems ->
      let message = Text.concat "; " problems in
      Some
        (failure ~kind:"protocol" ~code:"invalid_input" "Invalid tool input." message
           ~recovery:
             ("Correct " ^ message
            ^ ". Inspect the tool schema for valid fields and action-specific requirements."))
