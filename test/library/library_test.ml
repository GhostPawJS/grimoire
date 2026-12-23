(* Every function of the public library, on what it promises. *)

let check = Hunt.Unit.check
let now = 1_750_000_000_000.
let day = 86_400_000.

let () =
  List.iter
    (fun (name, value) -> Unix.putenv name value)
    [ ("GIT_CONFIG_GLOBAL", "/dev/null"); ("GIT_CONFIG_NOSYSTEM", "1") ]

let rec clean_up path =
  match (Unix.lstat path).st_kind with
  | S_DIR ->
      Array.iter (fun name -> clean_up (Filename.concat path name)) (Sys.readdir path);
      Unix.rmdir path
  | _ -> Unix.unlink path

let with_folder run =
  let folder = Filename.temp_dir "grimoire-library-" "" in
  Fun.protect ~finally:(fun () -> clean_up folder) (fun () -> run folder)

let with_library run = with_folder (fun folder -> Grimoire.with_open (folder ^ "/spells") run)

let skill ?(body = "# Release\n\nRun the tests.") ?(description = "Verify a release") name =
  Printf.sprintf "---\nname: %s\ndescription: %s\n---\n%s\n" name description body

let fails expected run =
  match run () with
  | _ -> check "it was refused" false
  | exception error -> check (Printexc.to_string error) (expected error)

let is_error code = function Grimoire.Error (found, message) -> found = code && message <> "" | _ -> false

let%test_unit "a spell is written, read, found and sealed [budget 5s: programs]" =
  with_library (fun library ->
      let first = Grimoire.inscribe library ~name:"release-check" (skill "release-check") in
      check "inscribed" ((not first.no_op) && first.warnings = [] && first.spell.rank = 1 && first.spell.place.path = "general/release-check");
      check "again" (Grimoire.inscribe library ~force:true ~name:"release-check" (skill "release-check")).no_op;
      fails (is_error Conflict) (fun () -> Grimoire.inscribe library ~name:"release-check" (skill "release-check"));
      fails (is_error Validation) (fun () -> Grimoire.inscribe library ~name:"other" "nothing");
      let twin = Grimoire.inscribe library ~chapter:"ops" ~name:"twin" (skill "twin") in
      check "a similar one" (List.map (fun (d : Grimoire.duplicate) -> d.existing) twin.warnings = [ "general/release-check" ]);
      check "content" (Grimoire.content library "ops/twin" = skill "twin");
      check "chapters" (Grimoire.chapters library = [ "general"; "ops" ]);
      check "list" (List.map (fun (s : Grimoire.spell) -> (s.place.name, s.rank)) (Grimoire.list ~chapters:[ "ops" ] library) = [ ("twin", 1) ]);
      let paths hits = List.map (fun (hit : Grimoire.hit) -> hit.path) hits in
      check "search" (List.sort compare (paths (Grimoire.search library "release")) = [ "general/release-check"; "ops/twin" ]);
      check "search in a chapter" (paths (Grimoire.search library ~chapters:[ "ops" ] "release") = [ "ops/twin" ]);
      Grimoire.update library "ops/twin" (skill ~body:"# Other" "twin");
      check "pending" (Grimoire.pending library = [ "ops/twin" ] && Grimoire.diff library "ops/twin" <> "");
      let sealed = Grimoire.seal library ~message:"better" [] in
      check "sealed" (sealed.paths = [ "ops/twin" ] && sealed.ranks = [ ("ops/twin", 2) ] && Grimoire.pending library = []);
      check "nothing to seal" ((Grimoire.seal library [ "ops/twin" ]).paths = []);
      let history = Grimoire.history ~path:"ops/twin" library in
      check "history" (List.map (fun (c : Grimoire.commit) -> c.subject) history = [ "better"; "inscribe ops/twin" ]);
      check "all of it" (List.length (Grimoire.history library) = 4);
      check "rolled back" (Grimoire.rollback library "ops/twin" (List.nth history 1).hash && Grimoire.content library "ops/twin" = skill "twin");
      check "not there" (not (Grimoire.rollback library "general/release-check" "0000000"));
      check "tiers" (List.map Grimoire.tier_name [ 0; 1; 100 ] = [ "Uncheckpointed"; "Apprentice"; "Master" ]))

let%test_unit "a spell is moved, shelved, brought back and deleted [budget 5s: programs]" =
  with_library (fun library ->
      ignore (Grimoire.inscribe library ~name:"one" (skill "one"));
      ignore (Grimoire.inscribe library ~name:"two" (skill "two"));
      fails (is_error Conflict) (fun () -> Grimoire.move library "general/one" "general/two");
      Grimoire.move library ~force:true "general/one" "general/two";
      let moved = Grimoire.get library "general/two" in
      check "renamed" (moved.frontmatter.name = "two" && moved.rank = 1);
      Grimoire.shelve library "general/two";
      check "away" (Grimoire.list library = []);
      Grimoire.unshelve library "general/two";
      Grimoire.delete library "general/two";
      fails (is_error Not_found) (fun () -> Grimoire.get library "general/two");
      fails (is_error Validation) (fun () -> Grimoire.delete library "../two"))

let%test_unit "spells are checked and mended [budget 5s: programs]" =
  with_folder (fun folder ->
      Grimoire.with_open ~db:(folder ^ "/grimoire.db") ~git_dir:(folder ^ "/history") (folder ^ "/spells") (fun library ->
          for i = 1 to 3 do
            ignore (Grimoire.inscribe library ~force:true ~name:"one" (skill ~body:(string_of_int i) "one"))
          done;
          check "the history is elsewhere" (Sys.file_exists (folder ^ "/history/HEAD") && (Grimoire.get library "general/one").rank = 3);
          let issues = Grimoire.validate library "general/one" in
          check "issues" (issues <> [] && List.for_all (fun (issue : Grimoire.issue) -> not issue.is_error) issues);
          check "of all" (Grimoire.validate_all library ~strict:true () = [ ("general/one", Grimoire.validate library ~strict:true "general/one") ]);
          check "whole" (Grimoire.repair library "general/one" = []);
          Out_channel.with_open_bin (folder ^ "/spells/general/one/SKILL.md") (fun file -> output_string file "no front matter");
          check "mended" (Grimoire.repair library "general/one" <> [] && (Grimoire.get library "general/one").frontmatter.name = "one")))

let%test_unit "evidence is gathered [budget 5s: programs]" =
  with_library (fun library ->
      ignore (Grimoire.inscribe library ~name:"one" (skill "one"));
      let id = Grimoire.drop_note library ~now ~source_id:"42" ~domain:"general" ~source:"practice" "Check  the changelog" in
      ignore (Grimoire.drop_note library ~source:"practice" "Something else");
      (match Grimoire.pending_notes ~domain:"general" library with
      | [ note ] -> check "note" (note.id = id && note.content = "Check the changelog" && note.source_id = Some "42" && note.created = now)
      | _ -> check "one note" false);
      Grimoire.distill library id "general/one";
      check "taken in" (List.length (Grimoire.pending_notes library) = 1);
      fails (is_error Not_found) (fun () -> Grimoire.distill library id "general/one");
      ignore (Grimoire.get library "general/one");
      match Grimoire.resonance library with
      | [ (path, found) ] -> check "resonance" (path = "general/one" && found.reads = 1 && found.weight > 0.9 && found.last_seal <> None)
      | _ -> check "one spell" false)

let%test_unit "tools answer in JSON [budget 5s: programs]" =
  with_library (fun library ->
      check "eleven" (List.length Grimoire.tools = 11 && List.for_all (fun (_, about) -> about <> "") Grimoire.tools);
      check "schema" (match Grimoire.tool_schema "drop_note" with Record fields -> List.mem_assoc "properties" fields | _ -> false);
      let field name = function Grimoire.Record fields -> List.assoc_opt name fields | _ -> None in
      let result = Grimoire.call library "drop_note" (Record [ ("content", Text "Check it"); ("source", Text "practice") ]) in
      check "done" (field "ok" result = Some (Boolean true) && List.length (Grimoire.pending_notes library) = 1);
      let result = Grimoire.call library "drop_note" (Record []) in
      check "refused in words" (field "ok" result = Some (Boolean false));
      fails (function Grimoire.Refused _ -> true | _ -> false) (fun () -> Grimoire.call library "no_such_tool" Null);
      check "json" (Grimoire.(json_to_string (json_of_string {| {"a": [1, null, "é"]} |})) = {|{"a":[1,null,"é"]}|});
      check "pretty" (Grimoire.(json_to_string ~pretty:true (List [ Number 1. ])) = "[\n  1\n]");
      fails (function Grimoire.Refused _ -> true | _ -> false) (fun () -> Grimoire.json_of_string "{"))

let%test_unit "a library is shared, and closed for good [budget 5s: programs]" =
  with_folder (fun folder ->
      let open_ () = Grimoire.open_ ~db:(folder ^ "/state/grimoire.db") (folder ^ "/spells") in
      let a = open_ () and b = open_ () in
      ignore (Grimoire.inscribe a ~name:"one" (skill "one"));
      ignore (Grimoire.drop_note b ~source:"practice" "x");
      check "seen by both" ((Grimoire.get b "general/one").rank = 1 && List.length (Grimoire.pending_notes a) = 1);
      Grimoire.close a;
      fails (function Grimoire.Refused _ -> true | _ -> false) (fun () -> Grimoire.pending_notes a);
      Grimoire.close b;
      Out_channel.with_open_bin (folder ^ "/text") (fun file -> output_string file (String.make 5000 'x'));
      fails (function Grimoire.Storage _ -> true | _ -> false) (fun () -> Grimoire.open_ ~db:(folder ^ "/text") (folder ^ "/spells"));
      fails (function Grimoire.Refused _ -> true | _ -> false) (fun () -> Grimoire.open_ ~db:(folder ^ "/text/x.db") (folder ^ "/spells")))

let%test_unit "a day is a day" =
  with_library (fun library ->
      ignore (Grimoire.drop_note library ~now:(now -. day) ~source:"practice" "old");
      check "kept" (match Grimoire.pending_notes library with [ note ] -> note.created = now -. day | _ -> false))
