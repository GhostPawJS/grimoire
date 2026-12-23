(* The tools, the MCP server and the command line, given anything at all. *)

open Grimoire_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let forall = Hunt.Prop.forall

(* {1 Tools} *)

let words =
  [
    "a/x"; "a/y"; "b/x"; "a"; "x"; "general/release-check"; "release-check"; "../x"; ""; "a/../../x"; "verify"; "Verify the build"; "# Title"; "日本"; "HEAD"; "0000";
    Sample.skill "x"; Sample.skill "release-check"; "---\nname: x\n---\n"; "."; "review"; "a/x\000"; "https://example.invalid/x"; "./nowhere";
  ]

let rec gen_value depth (schema : Json_schema.t) =
  Gen.(
    let any = oneof [ return Json.null; map (fun f -> Json.Number f) float; map (fun b -> Json.Boolean b) bool; return (Json.List []); return (Json.Record []) ] in
    (* Should the engine ever take an absolute path, it is not one of these. *)
    let relative text = if Text.starts_with text "/" then "x" ^ text else text in
    let text = map (fun text -> Json.text (relative text)) (oneof [ oneof_list words; map Unicode.well_formed string ]) in
    let typed =
      match (Json_schema.choices schema, Json_schema.kind_name schema) with
      | (_ :: _ as values), _ -> oneof_list values
      | [], ("integer" | "number") -> map Json.number (oneof_list [ 0.; 1.; 2.; 3.; -1.; 0.5; 20.; 1e6; 1e18; 1e30; 1.75e12 ])
      | [], "boolean" -> map Json.boolean bool
      | [], "array" -> (
          match schema.items with
          | Some items when depth < 3 -> map (Json.list Fun.id) (list_size (int_range 0 3) (gen_value (depth + 1) items))
          | _ -> return (Json.List []))
      | [], "object" when schema.properties <> [] && depth < 3 -> gen_fields (depth + 1) schema
      | _ -> text
    in
    oneof_weighted [ (12, typed); (1, any) ])

and gen_fields depth (schema : Json_schema.t) =
  let field (name, value) =
    let is_required = List.mem name schema.required in
    Gen.(
      oneof_weighted
        [ ((if is_required then 19 else 2), map (fun value -> Some (name, value)) (gen_value depth value));
          ((if is_required then 1 else 2), return None) ])
  in
  Gen.(map (fun fields -> Json.record (List.filter_map Fun.id fields)) (flatten_list (List.map field schema.properties)))

(* Nothing here may ask the network, nor adopt from a folder that is not of this test. *)
let local = List.filter (fun (tool : Tools.t) -> match tool.run with At_once _ -> true | With_network _ -> false) Tools.all
let gen_request = Gen.(oneof_list local >>= fun tool -> map (fun input -> (tool, input)) (gen_fields 0 tool.schema))
let print_request ((tool : Tools.t), input) = tool.name ^ " " ^ Json.print input

let is_result (json : Json.t) =
  let has name = not (Json.is_undefined (Json.get json name)) in
  let outcome = Json.to_text (Json.get json "outcome") in
  List.mem outcome [ "success"; "no_op"; "needs_clarification"; "error" ]
  && (Json.get json "ok" = Json.boolean true) = (outcome = "success" || outcome = "no_op")
  && has "summary" && has "entities"
  && match outcome with "error" -> has "error" | "needs_clarification" -> has "clarification" | _ -> has "data"

let%prop "tools answer everything and stay in their root [budget 3m: 40 roots, 800 calls, many commits]" =
  forall ~count:40 ~print:(Print.list print_request) Gen.(list_size (return 20) gen_request) (fun requests ->
      Sample.with_root (fun repository ->
          Sample.with_db (fun db ->
              List.iter (fun (chapter, name) -> ignore (Sample.inscribe ~db ~chapter repository name (Sample.skill name)))
                [ ("a", "x"); ("b", "x"); ("general", "release-check") ];
              let folder = Paths.dirname repository.root in
              Files.write_text (folder ^ "/kept") "x";
              let context : Tools.context = { repository; db = Some db; has_own_git_dir = false } in
              List.for_all
                (fun ((tool : Tools.t), input) ->
                  let before = if tool.read_only then Sample.tree (repository.root ^ "/a") else [] in
                  let result = Http.run (Tools.run tool context input) in
                  let json = Tool.to_json result in
                  Hunt.Unit.check (print_request (tool, input) ^ " answers " ^ Json.print json) (is_result json);
                  Json.parse (Json.print json) = Json.parse (Json.print_pretty json)
                  && ((not tool.read_only) || Sample.tree (repository.root ^ "/a") = before)
                  && List.map fst (Files.entries folder) = [ "kept"; "root" ])
                requests)))

let call ?db ?(has_own_git_dir = false) repository name input =
  let result = Http.run (Tools.run (Option.get (Tools.find name)) { repository; db; has_own_git_dir } (Json.parse input)) in
  let codes = List.map (fun (warning : Tool.warning) -> warning.code) result.warnings in
  (Json.to_text (Json.get (Tool.to_json result) "outcome") ^ ": " ^ result.summary, codes)

let%test_unit "tools tell what is missing and what is wrong [budget 20s: commits]" =
  let is label expected got = Hunt.Unit.check_eq label ~show:(fun (text, codes) -> String.concat " " (text :: codes)) ~expected ~got in
  Sample.with_root (fun context ->
      let review ?db view = call ?db context "review_grimoire" (Printf.sprintf {|{"view":"%s"}|} view) in
      is "no notes" ("error: Cannot drop notes without a database.", []) (call context "drop_note" {|{"source":"a","content":"b"}|});
      is "no drafts" ("error: Cannot manage drafts without a database.", []) (call context "manage_draft" {|{"action":"dismiss","id":1}|});
      is "no catalogue" ("error: Cannot run catalogue without a database.", []) (call context "run_catalogue" "{}");
      is "no health" ("error: The \"health\" view requires a database.", [ "degraded_no_db" ]) (review "health");
      is "nothing sealed" ("no_op: nothing to seal", [ "degraded_no_db" ]) (call { context with root = context.root ^ "/far/empty" } "hone_spell" {|{"noteIds":[1]}|});
      Sample.with_db (fun db ->
          ignore (Sample.inscribe ~db context "one" (Sample.skill "one"));
          let broken = context.root ^ "/general/broken" in
          Files.make_directories broken;
          Files.write_text (broken ^ "/SKILL.md") "nothing";
          is "invalid" ("success: Validated 2 spells; 1 with issues.", []) (review ~db "validation");
          Files.remove broken;
          Provenance.record db "general/one" { Provenance.local with url = Some "/here" };
          is "provenance" ("success: Found 1 provenance record.", []) (review ~db "provenance");
          List.iter
            (fun (source, content) -> ignore (Notes.drop db ~now:(Clock.now ()) ~source content))
            [ ("a", "Rotate the signing keys every month"); ("b", "Rotate the signing keys each month"); ("a", "Rotate the signing keys every month now") ];
          is "projected"
            ("success: Catalogue complete: 1 spell, 0 notes routed, 1 orphan cluster.", [ "projected" ])
            (call ~db context "run_catalogue" (Printf.sprintf {|{"now":%.0f}|} (Clock.now () +. (30. *. Sample.day))))))

(* {1 MCP} *)

let gen_message =
  Gen.(
    let id = oneof_list Json.[ int 1; text "a"; null; number 1.5; boolean true; undefined ] in
    let any = Text_test.gen_json in
    let name = oneof [ map (fun (tool : Tools.t) -> Json.text tool.name) (oneof_list Tools.all); any ] in
    let params =
      oneof
        [
          return Json.undefined; any;
          map2 (fun name arguments -> Json.record [ ("name", name); ("arguments", arguments) ]) name (oneof [ map snd gen_request; any ]);
          map
            (fun version ->
              Json.record
                [ ( "_meta",
                    Json.record
                      [ ("io.modelcontextprotocol/protocolVersion", version);
                        ("io.modelcontextprotocol/clientCapabilities", Json.record []) ] ) ])
            (oneof_list Json.[ text Mcp.latest; text "1999-01-01"; int 3 ]);
        ]
    in
    let method_ = oneof_list Json.[ text "initialize"; text "ping"; text "tools/list"; text "tools/call"; text "server/discover"; text "no"; int 1 ] in
    oneof_weighted
      [
        ( 9,
          map3
            (fun id method_ params ->
              Json.record
                (List.filter (fun (_, value) -> not (Json.is_undefined value))
                   [ ("jsonrpc", Json.text "2.0"); ("id", id); ("method", method_); ("params", params) ]))
            id method_ params );
        (1, any);
      ])

let%prop "the server answers every request once, under its id [budget 5s: 10,000 messages]" =
  forall ~count:1000 ~print:Print.(list Json.print) Gen.(list_size (return 10) gen_message) (fun messages ->
      let server = Mcp.grimoire () in
      List.for_all
        (fun message ->
          let named reply = Json.get reply "id" = Json.get message "id" in
          let well_formed reply =
            Json.get reply "jsonrpc" = Json.text "2.0" && Json.has reply "id" && Json.has reply "result" <> Json.has reply "error"
          in
          match Mcp.handle server message with
          | Silent -> Json.is_object message && not (Json.has message "id")
          | Reply reply -> well_formed reply && (named reply || Json.to_int (Json.get (Json.get reply "error") "code") = -32600)
          | Call { finish; crash; _ } ->
              let answers = [ finish (Json.record []) ~is_error:false; finish Json.null ~is_error:true; crash "no" ] in
              List.for_all (fun reply -> well_formed reply && named reply) answers)
        messages)

(* {1 Arguments} *)

let gen_arguments =
  let some =
    List.concat_map (fun (command : Surface.command) -> command.path) Surface.commands
    @ [ "--json"; "--quiet"; "--"; "--limit"; "3"; "--limit=x"; "--content"; "-c"; "--no-force"; "--force"; "--source"; "chat"; "--name=x"; "--path"; ""; "1"; "-1"; "1e30"; "--view"; "health"; "--="; "--no-"; "=" ]
  in
  Gen.(list_size (int_range 0 7) (oneof_weighted [ (9, oneof_list some); (1, string) ]))

(* Reading a file is the one thing here that could leave this process, so no argument names one. *)
let%prop "arguments are understood or explained [budget 5s: 3,000 lines for each command]" =
  forall ~count:3000 ~print:Print.(list string)
    Gen.(map (List.filter (fun argument -> not (Text.contains argument "@" || argument = "-"))) gen_arguments)
    (fun arguments ->
      List.for_all
        (fun (command : Surface.command) ->
          match Args.parse arguments (Surface.spec command) with
          | values -> List.for_all (fun (key, _) -> key <> "") values
          | exception Opening.Refused { message; _ } -> message <> "")
        Surface.commands)
