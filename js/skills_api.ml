(** The [skills] namespace of the npm package. *)

let to_json (guide : Guides.t) =
  Json.record
    [
      ("name", Json.text guide.name);
      ("description", Json.text guide.description);
      ("content", Json.text guide.content);
    ]

let grimoireSkills = Json.list to_json Guides.all
let listGrimoireSkills () = Json.of_array (Array.copy (Json.to_array grimoireSkills))

let getGrimoireSkillByName name =
  Codec.nullable Fun.id
    (List.find_opt (fun skill -> Json.to_text (Json.get skill "name") = name) (Json.items grimoireSkills))

let defineGrimoireSkill (skill : Json.t) = skill
let skill = getGrimoireSkillByName
let archiveAndPruneSpellsSkill = skill "archive-and-prune-spells"
let decomposeOversizedSpellsSkill = skill "decompose-oversized-spells"
let distillNotesIntoSpellsSkill = skill "distill-notes-into-spells"
let evolveSpellThroughTiersSkill = skill "evolve-spell-through-tiers"
let handleEdgeCasesGracefullySkill = skill "handle-edge-cases-gracefully"
let honeSpellFromEvidenceSkill = skill "hone-spell-from-evidence"
let inscribeSpellsCorrectlySkill = skill "inscribe-spells-correctly"
let maintainGrimoireHealthSkill = skill "maintain-grimoire-health"
let reconcileUpstreamUpdatesSkill = skill "reconcile-upstream-updates"
let reorganizeSpellChaptersSkill = skill "reorganize-spell-chapters"
let resolveValidationFailuresSkill = skill "resolve-validation-failures"
let scoutAndAdoptSkillsSkill = skill "scout-and-adopt-skills"
let searchAndRetrieveSpellsSkill = skill "search-and-retrieve-spells"
