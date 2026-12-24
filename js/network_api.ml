(** Scouting and registries. What needs the network answers with a promise. *)

open Task

let get = Json.get

(** Runs a task from its very first step inside a promise, so that no error is thrown at once. *)
let promise (start : unit -> 'a Task.t) : 'a Js.Promise.t =
  let enter : (unit -> 'a Js.Promise.t) -> 'a Js.Promise.t = [%mel.raw "async start => start()"] in
  enter (fun () -> Http.run (start ()))

(* {1 Registries} *)

let analyzeRepo url = promise (fun () -> Registry.analyze url)

let refreshIndex db options =
  promise (fun () ->
      map (Registry.refresh ?terms:(Given.texts options "searchTerms") db) (fun (added, updated) ->
          Json.record [ ("added", Json.int added); ("updated", Json.int updated) ]))

let source_of value =
  List.find_opt (fun source -> Registry.source_name source = Json.to_text value) [ Registry.Agentskillhub; Github ]

let searchSkills query options =
  let tell : Json.t -> Json.t -> unit = [%mel.raw "(options, warning) => { options?.onWarning?.(warning); }"] in
  let warn ({ code; message } : Registry.warning) = tell options (Tool.warning_json { code; text = message }) in
  promise (fun () ->
      let sources = Codec.field options "sources" (fun value -> List.filter_map source_of (Given.items "sources" value)) in
      map
        (Registry.search ?sources ?limit:(Codec.field options "limit" Json.to_int) ~warn query)
        (Json.list Codec.registry_result))

(* {1 Scouting} *)

let resolveSource source =
  let place kind fields = Json.record (("type", Json.text kind) :: fields) in
  match Scouting.resolve source with
  | Hub name -> place "agentskillhub" [ ("slug", Json.text name) ]
  | Local path -> place "local" [ ("url", Json.text path) ]
  | Repository url -> place "git" [ ("url", Json.text url) ]
  | On_github { owner; repo; reference; folder; url } ->
      place "github"
        ([ ("owner", Json.text owner); ("repo", Json.text repo) ]
        @ Codec.optional "ref" Json.text reference
        @ [ ("url", Json.text url) ]
        @ Codec.optional "subpath" Json.text folder)

external of_action : (unit -> unit) -> Json.t = "%identity"

let fetchSkills source options =
  promise (fun () ->
      map
        (Scouting.fetch_skills ?strict:(Given.strict options) source)
        (fun fetched ->
          Json.record
            ([ ("source", Json.text source) ]
            @ Codec.optional "resolvedRepo" Json.text fetched.repository
            @ [ ("skills", Json.list Codec.skill fetched.skills); ("cleanup", of_action fetched.clean_up) ])))

let origin options =
  let given = get options "provenance" in
  if Json.is_truthy given then Some (State_api.source given) else None

let chapter options = Codec.field options "chapter" Given.text

let adoptSpell root db folder options =
  Codec.adoption
    (Scouting.adopt ?db:(Given.db db) ?now:(Given.now options) ?origin:(origin options) ?strict:(Given.strict options)
       ?chapter:(chapter options) (Given.to_change root options) folder)

(* No release ever skipped anything. *)
let adopted name (adoptions, refusals) =
  Json.record
    [
      (name, Json.list Codec.adoption adoptions);
      ("skipped", Codec.texts []);
      ("errors", Json.list Codec.refusal refusals);
    ]

let adoptSpells root db folders options =
  adopted "adopted"
    (Scouting.adopt_all ?db:(Given.db db) ?now:(Given.now options) ?origin:(origin options)
       ?strict:(Given.strict options) ?chapter:(chapter options) (Given.to_change root options)
       (List.map Json.to_text (Given.items "localPaths" folders)))

let scout root db source options =
  let filter =
    let holds : Json.t -> Json.t -> bool = [%mel.raw "(options, skill) => Boolean(options.filter(skill))"] in
    Codec.field options "filter" (fun _ skill -> holds options (Codec.skill skill))
  in
  (* Unlike in [adoptSpell], [null] is no chapter here. *)
  let given = get options "chapter" in
  let chapter = if Json.is_undefined given then None else Some (Given.text given) in
  promise (fun () ->
      map
        (Scouting.scout ?db:(Given.db db) ?strict:(Given.strict options) ?chapter
           ?filter (Given.at_or_default root options) source)
        (adopted "imported"))

let checkUpdates root db options =
  promise (fun () -> map (Scouting.check_updates (Given.at_or_default root options) db) (Json.list Codec.update_check))

let applyUpdate root db path options =
  promise (fun () ->
      map
        (Scouting.apply_update ?strict:(Given.strict options) (Given.to_change root options) db path)
        (fun update ->
          Json.record
            (match update with
            | Applied rank -> [ ("applied", Json.boolean true); ("newRank", Json.int rank) ]
            | Reconcile versions ->
                [ ("applied", Json.boolean false); ("reconciliation", Codec.reconciliation path versions) ])))
