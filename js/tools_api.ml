(** The [tools] namespace of the npm package. *)

let text = Json.text
let get = Json.get
let as_text = Json.to_text

(* {1 Definitions} *)

type handler = Json.t -> Json.t -> Json.t

external of_handler : handler -> Json.t = "%identity"
external of_promise : Json.t Js.Promise.t -> Json.t = "%identity"

let context json : Tools.context =
  {
    repository = Given.at_or_default (as_text (get json "root")) json;
    db = Given.db (get json "db");
    has_own_git_dir = Codec.flag_field json "gitDirExplicit" = Some true;
  }

(* A tool that may need the network answers valid input with a promise, any other tool at once. *)
let handler (tool : Tools.t) : handler =
 fun given input ->
  match (Tools.check tool input, tool.run) with
  | Some failure, _ -> Tool.to_json failure
  | None, With_network _ ->
      of_promise
        (Network_api.promise (fun () -> Task.map (Tools.run tool (context given) input) Tool.to_json))
  | None, At_once _ -> (
      match Tools.run tool (context given) input with
      | Done result -> Tool.to_json result
      | Fetch _ -> assert false)

let definition (tool : Tools.t) =
  Json.record
    [
      ("name", text tool.name);
      ("description", text tool.description);
      ("whenToUse", text tool.when_to_use);
      ("whenNotToUse", text tool.when_not_to_use);
      ("sideEffects", text (Tools.side_effects tool));
      ("readOnly", Json.boolean tool.read_only);
      ("supportsClarification", Json.boolean false);
      ("targetKinds", Codec.texts tool.targets);
      ("inputDescriptions", Json.record (List.map (fun (name, value) -> (name, text value)) tool.input_descriptions));
      ("outputDescription", text tool.output_description);
      ("inputSchema", tool.schema.json);
      ("handler", of_handler (handler tool));
    ]

let searchGrimoireTool = definition Tools.search_grimoire
let reviewGrimoireTool = definition Tools.review_grimoire
let inspectGrimoireItemTool = definition Tools.inspect_grimoire_item
let inscribeSpellTool = definition Tools.inscribe_spell
let updateSpellTool = definition Tools.update_spell
let honeSpellTool = definition Tools.hone_spell
let manageSpellTool = definition Tools.manage_spell
let dropNoteTool = definition Tools.drop_note
let manageDraftTool = definition Tools.manage_draft
let runCatalogueTool = definition Tools.run_catalogue
let scoutSkillsTool = definition Tools.scout_skills
let searchGrimoireToolName = Tools.search_grimoire.name
let reviewGrimoireToolName = Tools.review_grimoire.name
let inspectGrimoireItemToolName = Tools.inspect_grimoire_item.name
let inscribeSpellToolName = Tools.inscribe_spell.name
let updateSpellToolName = Tools.update_spell.name
let honeSpellToolName = Tools.hone_spell.name
let manageSpellToolName = Tools.manage_spell.name
let dropNoteToolName = Tools.drop_note.name
let manageDraftToolName = Tools.manage_draft.name
let runCatalogueToolName = Tools.run_catalogue.name
let scoutSkillsToolName = Tools.scout_skills.name

let grimoireTools =
  Json.list Fun.id
    [
      searchGrimoireTool;
      reviewGrimoireTool;
      inspectGrimoireItemTool;
      inscribeSpellTool;
      updateSpellTool;
      honeSpellTool;
      manageSpellTool;
      dropNoteTool;
      manageDraftTool;
      runCatalogueTool;
      scoutSkillsTool;
    ]

let listGrimoireToolDefinitions () = grimoireTools

let getGrimoireToolByName name =
  Given.missing Fun.id (List.find_opt (fun tool -> as_text (get tool "name") = name) (Json.items grimoireTools))

(** Gives a tool of the caller the same checks and commit hashes as the tools of this package. *)
let defineGrimoireTool tool =
  let schema = Given.schema (get tool "inputSchema") and name = as_text (get tool "name") in
  let check input = Given.missing Tool.to_json (Tool.invalid_input schema input) in
  let begin_ given input =
    if not (Tools.writes_spells name input) then Json.undefined
    else Codec.nullable text (Tools.latest_hash (Tools.history (context given)))
  in
  let finish given before data =
    let before = if Json.is_null before then None else Some (as_text before) in
    Tools.add_hash (context given) before data
  in
  let wrap : (Json.t -> Json.t) -> handler -> (Json.t -> Json.t -> Json.t -> Json.t) -> Json.t -> Json.t =
    [%mel.raw
      {|(check, begin, finish, tool) => ({
	...tool,
	handler(context, input) {
		const failure = check(input);
		if (failure) return failure;
		const before = begin(context, input);
		if (before === undefined) return tool.handler(context, input);
		const complete = (result) =>
			result.ok && typeof result.data === 'object' && result.data !== null
				? { ...result, data: finish(context, before, result.data) }
				: result;
		const result = tool.handler(context, input);
		return result instanceof Promise ? result.then(complete) : complete(result);
	},
})|}]
  in
  wrap check begin_ finish tool

let toolMapping =
  let map ?action ?view tool names =
    List.map
      (fun name ->
        Json.record
          ([ ("api", text name); ("tool", text tool) ]
          @ Codec.optional "view" text view @ Codec.optional "action" text action))
      names
  in
  let review = reviewGrimoireToolName and inspect = inspectGrimoireItemToolName in
  let search = searchGrimoireToolName and hone = honeSpellToolName and manage = manageSpellToolName in
  let draft = manageDraftToolName and catalogue = runCatalogueToolName and scout = scoutSkillsToolName in
  Json.list Fun.id
    (Slice.concat
       [
         map search [ "buildIndex" ];
         map review ~view:"index" [ "formatIndex" ];
         map search [ "searchIndex" ];
         map review ~view:"chapters" [ "listChapters"; "listSpells" ];
         map inspect [ "getSpell"; "getContent"; "renderContent"; "rank"; "tier"; "tierInfo" ];
         map review ~view:"index" [ "allRanks" ];
         map inspect [ "history" ];
         map hone [ "pendingChanges" ];
         map inspect [ "diff"; "isGitAvailable"; "resonance" ];
         map review ~view:"resonance" [ "allResonance" ];
         map review ~view:"health" [ "eventsSince" ];
         map catalogue [ "catalogueReadiness" ];
         map review ~view:"health" [ "readCatalogue" ];
         map review ~view:"notes" [ "pendingNotes"; "pendingNoteCount"; "noteCounts"; "listNotes" ];
         map review ~view:"drafts" [ "pendingDrafts" ];
         map inspect [ "validate" ];
         map review ~view:"validation" [ "validateAll" ];
         map inspect [ "checkTierRequirements"; "getProvenance" ];
         map review ~view:"provenance" [ "allProvenance" ];
         map inspect [ "parseSkillMd" ];
         map inscribeSpellToolName [ "serializeSkillMd" ];
         map inspect [ "validateSkillMd"; "countBodyLines" ];
         map inscribeSpellToolName [ "inscribe" ];
         map updateSpellToolName [ "updateSpell" ];
         map manage ~action:"shelve" [ "shelve" ];
         map manage ~action:"unshelve" [ "unshelve" ];
         map manage ~action:"move" [ "moveSpell" ];
         map manage ~action:"delete" [ "deleteSpell" ];
         map manage ~action:"repair" [ "repair" ];
         map manage ~action:"repair_all" [ "repairAll" ];
         map hone [ "seal" ];
         map manage ~action:"rollback" [ "rollback" ];
         map inspect [ "logEvent" ];
         map dropNoteToolName [ "dropNote"; "dropNotes" ];
         map hone [ "distill" ];
         map catalogue [ "enforceNoteCap"; "expireNotes" ];
         map draft ~action:"submit" [ "submitDraft" ];
         map draft ~action:"approve" [ "approveDraft" ];
         map draft ~action:"dismiss" [ "dismissDraft" ];
         map catalogue [ "catalogue" ];
         map scout ~action:"adopt" [ "scout"; "adoptSpell"; "adoptSpells"; "fetchSkills" ];
         map scout ~action:"check_updates" [ "checkUpdates" ];
         map scout ~action:"apply_update" [ "applyUpdate" ];
         map scout ~action:"search" [ "searchSkills"; "analyzeRepo"; "refreshIndex" ];
       ])

(* {1 Schema builders} *)

let present name value = if Json.is_undefined value then [] else [ (name, value) ]

let typed kind description options =
  Json.record (Codec.merge [ ("type", text kind); ("description", description) ] (Json.fields options))

let stringSchema description options = typed "string" description options
let numberSchema description options = typed "number" description options
let integerSchema description options = typed "integer" description options
let booleanSchema description options = typed "boolean" description options

let enumSchema description values =
  let is_text = List.for_all Json.is_text (Json.items values) in
  Json.record ([ ("description", description); ("enum", values) ] @ if is_text then [ ("type", text "string") ] else [])

let literalSchema value description = Json.record (("const", value) :: present "description" description)

let arraySchema items description =
  Json.record [ ("type", text "array"); ("description", description); ("items", items) ]

let objectSchema properties required description =
  Json.record
    ([
       ("type", text "object");
       ("properties", properties);
       ("required", required);
       ("additionalProperties", Json.boolean false);
     ]
    @ present "description" description)

let oneOfSchema schemas description =
  Json.record ([ ("type", text "object"); ("oneOf", schemas) ] @ present "description" description)

(* {1 Results} *)

let toolWarning code message = Json.record [ ("code", code); ("message", message) ]
let filled options name = if List.is_empty (Json.items (get options name)) then [] else [ (name, get options name) ]

let result ~ok ~outcome summary body options =
  let entities = get options "entities" in
  Json.record
    ([
       ("ok", Json.boolean ok);
       ("outcome", text outcome);
       ("summary", summary);
       ("entities", if Json.is_nullish entities then Json.list Fun.id [] else entities);
       body;
     ]
    @ filled options "next" @ filled options "warnings")

let toolSuccess summary data options = result ~ok:true ~outcome:"success" summary ("data", data) options
let toolNoOp summary data options = result ~ok:true ~outcome:"no_op" summary ("data", data) options

let toolNeedsClarification code question missing options =
  let clarification =
    Json.record ([ ("code", code); ("question", question); ("missing", missing) ] @ filled options "options")
  in
  result ~ok:false ~outcome:"needs_clarification" question ("clarification", clarification) options

let toolFailure kind code summary message options =
  let error =
    Json.record
      ([ ("kind", kind); ("code", code); ("message", message) ]
      @ present "recovery" (get options "recovery")
      @ present "details" (get options "details"))
  in
  result ~ok:false ~outcome:"error" summary ("error", error) options

let translateToolError (error : Json.t) options =
  let next = Codec.field options "next" Json.items and entities = Codec.field options "entities" Json.items in
  try Fault.throw error
  with caught -> Tool.to_json (Tool.of_exn ?summary:(Codec.text_field options "summary") ?next ?entities caught)

let withToolHandling : Json.t -> Json.t -> Json.t =
  let wrap : (Json.t -> Json.t -> Json.t) -> Json.t -> Json.t -> Json.t =
    [%mel.raw
      {|(translate, run, options) => (...args) => {
	try {
		return run(...args);
	} catch (error) {
		return translate(error, options);
	}
}|}]
  in
  fun run options -> wrap translateToolError run options

(* {1 Hints and references} *)

let given value = if Json.is_nullish value then None else Some (as_text value)
let inspectSpellNext path name = Tool.inspect_next path ?name:(given name)
let reviewViewNext view message = Tool.review_next view ?message:(given message)
let searchNext query message = Tool.search_next query ?message:(given message)
let catalogueNext () = Tool.catalogue_next ()
let manageSpellNext action path = Tool.manage_next action ?path:(given path)

(* The suggestion is the caller's own object. *)
let hint kind message ?tool suggested =
  Json.record
    ([ ("kind", text kind); ("message", message) ]
    @ Codec.optional "tool" Fun.id tool
    @ if Json.is_truthy suggested then [ ("suggestedInput", suggested) ] else [])

let useToolNext tool message suggested = hint "use_tool" message ~tool suggested
let retryNext message suggested = hint "retry_with" message suggested
let askUserNext message = hint "ask_user" message Json.undefined

let honeNext paths =
  hint "use_tool" (text Tool.hone_message) ~tool:(text honeSpellToolName)
    (if Json.is_truthy paths then Json.record [ ("paths", paths) ] else Json.undefined)

let toSpellPathRef path name tier =
  Json.record ([ ("kind", text "spell"); ("id", path) ] @ present "title" name @ present "state" tier)

let toSpellRef spell = toSpellPathRef (get spell "path") (get spell "name") (get spell "tier")
let toIndexEntryRef = toSpellRef

let reference kind id title state =
  Json.record [ ("kind", text kind); ("id", id); ("title", title); ("state", state) ]

let toNoteRef note =
  reference "note" (get note "id") (text (Text.first 60 (as_text (get note "content")))) (get note "status")

let toDraftRef draft = reference "draft" (get draft "id") (get draft "title") (get draft "status")

let toProvenanceRef provenance =
  let or_else value other = if Json.is_nullish value then other else value in
  let origin = or_else (get provenance "sourceRepo") (get provenance "sourceUrl") in
  reference "provenance" (get provenance "spellPath") (get provenance "sourceType") (or_else origin Json.undefined)

let summarizeCount count singular plural = Tools.found count singular ?plural:(given plural)
let summarizeSpellAction action path = Text.capitalize action ^ " spell `" ^ path ^ "`."
