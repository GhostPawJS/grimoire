(** The generated agent skill document and the [skill] command. *)

let bin = Surface.bin

let example name =
  let verify_release rest =
    "---\nname: verify-release\ndescription: Verify release checksums\n---\nCheck SHA256SUMS " ^ rest ^ ".\n"
  in
  let texts = List.map (fun (name, value) -> (name, Json.text value)) in
  Json.record
    (match name with
    | "search_grimoire" -> texts [ ("query", "post image VPS") ]
    | "review_grimoire" -> texts [ ("view", "index") ]
    | "inspect_grimoire_item" -> texts [ ("path", "ops/verify-release") ]
    | "inscribe_spell" ->
        texts [ ("name", "verify-release"); ("content", verify_release "before installing") ]
    | "update_spell" ->
        texts
          [ ("path", "ops/verify-release"); ("content", verify_release "and retry if the digest differs") ]
    | "manage_spell" -> texts [ ("action", "repair_all") ]
    | "drop_note" -> texts [ ("content", "Verify the build before release."); ("source", "practice") ]
    | "manage_draft" ->
        texts
          [
            ("action", "submit");
            ("title", "Release checks");
            ("rationale", "Capture checksum verification");
            ("chapter", "ops");
          ]
        @ [ ("noteIds", Json.list Json.int [ 1 ]) ]
    | "scout_skills" -> texts [ ("action", "search"); ("query", "pdf") ]
    | _ -> [])

let rec type_name (schema : Json_schema.t) =
  match schema.items with
  | Some items -> "array of " ^ type_name items
  | None -> Text.concat "," (Json_schema.kinds schema)

let rec rows prefix (schema : Json_schema.t) =
  Slice.concat_map
    (fun (name, (property : Json_schema.t)) ->
      let values =
        if property.enum = None then ""
        else Text.concat ", " (List.map Json.to_text (Json_schema.choices property)) ^ ". "
      in
      let need = if List.mem name schema.required then "yes" else "no" in
      let cells = [ prefix ^ name; type_name property; need; values ^ Json_schema.description property ] in
      ("| " ^ Text.concat " | " cells ^ " |") :: rows (prefix ^ name ^ ".") property)
    schema.properties

let tool_section (tool : Tools.t) =
  [
    "## " ^ tool.name;
    "";
    tool.description;
    "";
    (if tool.read_only then "Read-only." else "Writes: " ^ Tools.side_effects tool ^ ".");
    "";
    "| Parameter | Type | Required | Values / description |";
    "| --- | --- | --- | --- |";
  ]
  @ rows "" tool.schema
  @ [ ""; "Example: `" ^ bin ^ " call " ^ tool.name ^ " '" ^ Json.print (example tool.name) ^ "'`"; "" ]

let quoted text = Json.print (Json.text text)

(** [SKILL.md], byte for byte. *)
let markdown () =
  Text.concat "\n"
    ([
       "---";
       "name: " ^ Manual.name;
       "description: " ^ quoted Manual.description;
       "license: " ^ quoted Manual.license;
       "compatibility: " ^ quoted Manual.compatibility;
       "---";
       "";
       "# " ^ Manual.name;
       "";
       Manual.installation;
       "";
       Manual.cheat_sheet;
       "";
       Manual.about;
       "";
       "## Calling tools";
       "";
       "MCP: connect to " ^ bin ^ ", then call a tool by name with its JSON arguments.";
       "";
       "CLI: `" ^ bin ^ " call <tool> '<JSON object>'` or `" ^ bin ^ " <tool> --parameter value`.";
       "";
       "Inspect schemas with `" ^ bin ^ " describe <tool>`. Use `--db <path>` to select a database.";
       "";
     ]
    @ Slice.concat_map tool_section Surface.tools
    @ [ "## Workflow guides"; "" ]
    @ List.map
        (fun (guide : Guides.t) -> "- `" ^ bin ^ " skill " ^ guide.name ^ "`: " ^ guide.description)
        Guides.all
    @ [ ""; "## Principles"; "" ]
    @ List.map (fun principle -> "- " ^ principle) Manual.principles
    @ [
        "";
        "## Without the binary";
        "";
        "For npm-based environments (Node 24+), run tools with `npx -y @ghostpaw/grimoire ...`.";
        "";
        "Harnesses embedding it in code can import `@ghostpaw/grimoire` as a library.";
        "";
      ])

let usage =
  "Usage: ghostpaw-grimoire skill\n\
  \       ghostpaw-grimoire skill --list\n\
  \       ghostpaw-grimoire skill <guide>\n"

(* How many letters to change, add or drop. *)
let distance a b =
  let a = Text.units a and b = Text.units b in
  let columns = Array.length a in
  let row = ref (Array.init (columns + 1) Fun.id) in
  Array.iteri
    (fun i letter ->
      let above = !row in
      let next = Array.make (columns + 1) (i + 1) in
      for j = 0 to columns - 1 do
        let cost = if letter = a.(j) then 0 else 1 in
        next.(j + 1) <- min (min (next.(j) + 1) (above.(j + 1) + 1)) (above.(j) + cost)
      done;
      row := next)
    b;
  !row.(columns)

(** Answers [skill ...]. *)
let command = function
  | [] -> markdown ()
  | [ ("--help" | "-h") ] -> usage
  | [ "--list" ] ->
      Text.concat "\n" (List.map (fun (g : Guides.t) -> g.name ^ "  " ^ g.description) Guides.all) ^ "\n"
  | name :: rest -> (
      match (Guides.find name, rest) with
      | Some guide, [] -> guide.content
      | _ ->
          let nearer (best, score) (g : Guides.t) =
            let candidate = distance name g.name in
            if candidate < score then (g.name, candidate) else (best, score)
          in
          let closest, _ = List.fold_left nearer ("", max_int) Guides.all in
          Opening.refuse
            ("Unknown guide: " ^ name ^ "; did you mean " ^ closest ^ "? See " ^ bin ^ " skill --list."))
