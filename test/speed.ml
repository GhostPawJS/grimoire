(* The native side of parity/speed.mjs: runs one named operation per line of input, [name number],
   on the root and the database its arguments name, and answers with its CPU and wall time in
   milliseconds. *)
open Grimoire_engine

let text name body = "---\nname: " ^ name ^ "\ndescription: Measures " ^ name ^ "\n---\n" ^ body ^ "\n"
let input fields = Json.record (List.map (fun (name, value) -> (name, Json.text value)) fields)

let long = text "x" (String.make 5000 'x')

let request =
  {|{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"search_grimoire","arguments":{"query":"release"},"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}|}

let operations (context : Tools.context) db =
  let now = Clock.now and repository = context.repository in
  let root = repository.root in
  let git = Git_dir.of_context repository in
  let tool name fields _ =
    ignore (Json.print (Tool.to_json (Http.run (Tools.start (Option.get (Tools.find name)) context (input fields)))))
  in
  let server = Mcp.grimoire () in
  let half_life = Defaults.resonance_half_life in
  [
    ("getSpell", fun _ -> ignore (Spell.get ~db repository "one/spell-1"));
    ("listSpells", fun _ -> ignore (Spell.list root));
    ("buildIndex", fun _ -> ignore (Spell_index.build repository));
    ("allRanks", fun _ -> ignore (History.ranks git));
    ("history of a spell", fun _ -> ignore (History.entries ~path:"one/spell-1" git));
    ("history", fun _ -> ignore (History.entries git));
    ("pendingChanges", fun _ -> ignore (Seal.changes repository ()));
    ("validateAll", fun _ -> ignore (Validation.all root));
    ("parseSkillMd", fun _ -> ignore (Skill_md.parse long));
    ("search_grimoire", tool "search_grimoire" [ ("query", "verify release") ]);
    ("search, no match", tool "search_grimoire" [ ("query", "zebra quantum") ]);
    ("inspect_grimoire_item", tool "inspect_grimoire_item" [ ("path", "one/spell-1") ]);
    ("review index", tool "review_grimoire" [ ("view", "index") ]);
    ("review notes", tool "review_grimoire" [ ("view", "notes") ]);
    ( "MCP tools/call",
      fun _ ->
        match Mcp.handle server (Json.parse request) with
        | Call { tool; input; finish; _ } ->
            let result = Tool.to_json (Http.run (Tools.start (Option.get (Tools.find tool)) context input)) in
            ignore (Json.print (finish result ~is_error:false))
        | _ -> failwith "the request was not understood" );
    ("dropNote", fun i -> ignore (Notes.drop db ~now:(now ()) ~source:"speed" ("Verify project " ^ string_of_int i)));
    ("pendingNotes", fun _ -> ignore (Notes.pending db));
    ("noteCounts", fun _ -> ignore (Notes.counts db));
    ( "distill",
      fun _ ->
        let id = Notes.drop db ~now:(now ()) ~source:"speed" "Taken in at once" in
        Notes.distill db (float_of_int id) "one/spell-1" );
    ("logEvent", fun _ -> ignore (Events.log db ~now:(now ()) "one/spell-2" Events.Read));
    ("eventsSince", fun _ -> ignore (Events.since db (now () -. (3. *. Calendar.day_ms))));
    ("resonance", fun _ -> ignore (Events.resonance db ~half_life ~now:(now ()) "one/spell-1"));
    ("allResonance", fun _ -> ignore (Events.all_resonance db ~half_life ~now:(now ())));
    ("catalogueReadiness", fun _ -> ignore (Health.readiness db));
    ("searchIndex", fun _ -> ignore (Registry.search_known db "release"));
    ("initGrimoireTables", fun _ -> Schema.ensure db);
    ("updateSpell", fun i -> Keeper.update repository "one/spell-3" (text "spell-3" ("Version " ^ string_of_int i)));
    ( "seal",
      fun i ->
        Files.write_text (root ^ "/one/spell-4/SKILL.md") (text "spell-4" ("Version " ^ string_of_int i));
        ignore (Seal.run ~db repository [ "one/spell-4" ]) );
    ( "inscribe",
      fun i ->
        let name = "new-" ^ string_of_int i in
        ignore (Keeper.inscribe ~db repository ~chapter:"fresh" ~name (text name "Body")) );
    ("moveSpell", fun i -> Keeper.move ~db repository ("fresh/new-" ^ string_of_int i) ("fresh/moved-" ^ string_of_int i));
    ("shelve", fun i -> ignore (Keeper.shelve ~db repository ("fresh/moved-" ^ string_of_int i)));
    ("unshelve", fun i -> ignore (Keeper.unshelve ~db repository ("fresh/moved-" ^ string_of_int i)));
    ( "rollback",
      fun i ->
        let commits = History.entries ~path:"one/spell-5" git in
        let { History.hash; _ } = List.nth commits (List.length commits - 1 - (i mod 2)) in
        if not (Rollback.run repository "one/spell-5" hash) then failwith "nothing was restored" );
    ("deleteSpell", fun i -> Keeper.delete ~db repository ("fresh/moved-" ^ string_of_int i));
    ("catalogue", fun _ -> ignore (Catalogue.run repository db (Catalogue.defaults (now ()))));
  ]

let () =
  let context = Opening.open_ { db = Some Sys.argv.(2); root = Some Sys.argv.(1); git_dir = None } in
  let db = Option.get context.db in
  (* Not waiting for the disk leaves its moods out. *)
  Db.exec db "PRAGMA synchronous=OFF";
  let operations = operations context db in
  let cpu () =
    let { Unix.tms_utime; tms_stime; _ } = Unix.times () in
    tms_utime +. tms_stime
  in
  try
    while true do
      let line = input_line stdin in
      let part = String.split_on_char '\t' line in
      let run = List.assoc (List.nth part 0) operations in
      let first = int_of_string (List.nth part 1) and count = int_of_string (List.nth part 2) in
      let before = cpu () and wall = Unix.gettimeofday () in
      for i = first to first + count - 1 do
        run i
      done;
      let wall = Unix.gettimeofday () -. wall in
      Printf.printf "%f %f\n%!" ((cpu () -. before) *. 1000.) (wall *. 1000.)
    done
  with End_of_file -> Opening.close context
