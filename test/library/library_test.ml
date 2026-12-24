(* Every function of the public library, on what it promises. *)

let check = Hunt.Unit.check
let now = 1_750_000_000_000.
let day = 86_400_000.

let () =
  List.iter
    (fun (name, value) -> Unix.putenv name value)
    [ ("GIT_CONFIG_GLOBAL", "/dev/null"); ("GIT_CONFIG_NOSYSTEM", "1"); ("GHOSTPAW_GRIMOIRE_GIT_DIR", "") ]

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

let%test_unit "a chosen history stays where it is [budget 5s: programs]" =
  with_folder (fun folder ->
      (* Where old releases kept the history; without a choice, it is moved into the spells' folder. *)
      let git_dir = folder ^ "/.grimoire-git" and root = folder ^ "/spells" in
      Grimoire.with_open ~git_dir root (fun library ->
          ignore (Grimoire.inscribe library ~name:"one" (skill "one"));
          let ranks () = List.map (fun (spell : Grimoire.spell) -> spell.rank) (Grimoire.list library) in
          check "one" (ranks () = [ 1 ]);
          ignore (Grimoire.inscribe library ~force:true ~name:"one" (skill ~body:"Again" "one"));
          check "two" (ranks () = [ 2 ]);
          check "not copied" (not (Sys.file_exists (root ^ "/.grimoire-git") || Sys.file_exists (git_dir ^ "/MIGRATED_TO")))))

let%test_unit "evidence is gathered [budget 5s: programs]" =
  with_library (fun library ->
      ignore (Grimoire.inscribe library ~name:"one" (skill "one"));
      let id = Grimoire.drop_note library ~now ~source_id:"42" ~domain:"general" ~source:"practice" "Check  the changelog" in
      ignore (Grimoire.drop_note library ~source:"practice" "Something else");
      List.iter
        (fun now ->
          fails (is_error Validation) (fun () -> Grimoire.drop_note library ~now ~source:"practice" "Never");
          fails (is_error Validation) (fun () -> Grimoire.inscribe library ~now ~name:"never" (skill "never"));
          fails (is_error Not_found) (fun () -> Grimoire.get library "general/never"))
        [ 1.7e18; 1e16; Float.nan; Float.infinity; -1. ];
      (match Grimoire.pending_notes ~domain:"general" library with
      | [ note ] -> check "note" (note.id = id && note.content = "Check the changelog" && note.source_id = Some "42" && note.created = now)
      | _ -> check "one note" false);
      Grimoire.distill library id "general/one";
      check "taken in" (List.length (Grimoire.pending_notes library) = 1);
      fails (is_error Not_found) (fun () -> Grimoire.distill library id "general/one");
      (* Reads count from the millisecond after the seal. *)
      Unix.sleepf 0.005;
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
      Grimoire.close a;
      List.iter
        (fun (name, use) ->
          fails (function Grimoire.Refused _ -> true | error -> check (name ^ Printexc.to_string error) false; false) use)
        [
          ("notes", fun () -> ignore (Grimoire.pending_notes a)); ("list", fun () -> ignore (Grimoire.list a));
          ("update", fun () -> Grimoire.update a "general/one" (skill ~body:"No" "one"));
          ("rollback", fun () -> ignore (Grimoire.rollback a "general/one" "HEAD"));
          ("repair", fun () -> ignore (Grimoire.repair a "general/one"));
          ("tool", fun () -> ignore (Grimoire.call a "search_grimoire" (Record [ ("query", Text "one") ])));
        ];
      check "unchanged" (Grimoire.content b "general/one" = skill "one");
      check "closed inside" (Grimoire.with_open (folder ^ "/spells") (fun library -> Grimoire.close library; 1) = 1);
      Grimoire.close b;
      Out_channel.with_open_bin (folder ^ "/text") (fun file -> output_string file (String.make 5000 'x'));
      fails (function Grimoire.Storage _ -> true | _ -> false) (fun () -> Grimoire.open_ ~db:(folder ^ "/text") (folder ^ "/spells"));
      fails (function Grimoire.Refused _ -> true | _ -> false) (fun () -> Grimoire.open_ ~db:(folder ^ "/text/x.db") (folder ^ "/spells"));
      let refused open_ = fails (function Grimoire.Refused _ -> true | _ -> false) open_ in
      refused (fun () -> Grimoire.open_ "");
      refused (fun () -> Grimoire.open_ ~git_dir:"" (folder ^ "/spells"));
      refused (fun () -> Grimoire.open_ ~db:(folder ^ "/cut\000.db") (folder ^ "/spells"));
      check "no cut name" (not (Sys.file_exists (folder ^ "/cut"))))

let%test_unit "a day is a day [budget 5s: programs]" =
  with_library (fun library ->
      ignore (Grimoire.drop_note library ~now:(now -. day) ~source:"practice" "old");
      check "kept" (match Grimoire.pending_notes library with [ note ] -> note.created = now -. day | _ -> false))

let%test_unit "several domains share a folder and a database [budget 30s: 24 commits]" =
  with_folder (fun folder ->
      let open_ run = Grimoire.with_open ~db:(folder ^ "/state/grimoire.db") (folder ^ "/spells") run in
      let write writer =
        open_ (fun library ->
            for index = 1 to 6 do
              let name = Printf.sprintf "spell-%d-%d" writer index in
              ignore (Grimoire.inscribe library ~force:true ~name (skill name));
              ignore (Grimoire.drop_note library ~source:"practice" name)
            done)
      in
      List.iter Domain.join (List.init 4 (fun writer -> Domain.spawn (fun () -> write writer)));
      open_ (fun library ->
          let spells = Grimoire.list library in
          check "every spell is sealed once" (List.length spells = 24 && List.for_all (fun (s : Grimoire.spell) -> s.rank = 1) spells);
          check "every note is there" (List.length (Grimoire.pending_notes library) = 24);
          check "nothing is left over"
            (Array.for_all
               (fun name -> not (String.starts_with ~prefix:"grimoire.lock" name || String.starts_with ~prefix:"grimoire-log." name))
               (Sys.readdir (folder ^ "/spells/.grimoire-git")))))

exception Timeout

let%test_unit "a signal handler may raise at any time [budget 60s: hundreds of timeouts, some of them in Git]" =
  with_library (fun library ->
      ignore (Grimoire.inscribe library ~name:"one" (skill "one"));
      let timer after = ignore (Unix.setitimer ITIMER_REAL { it_interval = 0.; it_value = after }) in
      let is_armed = ref false and interrupted = ref 0 in
      let before =
        Sys.signal Sys.sigalrm (Signal_handle (fun _ -> if !is_armed then (is_armed := false; raise Timeout)))
      in
      let within limit work =
        (try
           is_armed := true;
           timer (0.00001 +. Random.float limit);
           work ();
           is_armed := false
         with Timeout -> incr interrupted);
        is_armed := false;
        timer 0.
      in
      Fun.protect
        ~finally:(fun () ->
          timer 0.;
          Sys.set_signal Sys.sigalrm before)
        (fun () ->
          for _ = 1 to 800 do
            within 0.0003 (fun () ->
                for _ = 1 to 20 do
                  let note = Grimoire.drop_note library ~source:"practice" "x" in
                  Grimoire.distill library note "general/one"
                done)
          done;
          for index = 1 to 40 do
            within 0.05 (fun () ->
                let body = "# Release\n\n" ^ string_of_int index in
                Grimoire.update library "general/one" (skill ~body "one");
                ignore (Grimoire.seal library ~message:"again" []))
          done);
      check ("often enough: " ^ string_of_int !interrupted) (!interrupted > 100);
      (* Whatever was interrupted, the next write finds everything as it should be. *)
      let start = Unix.gettimeofday () in
      Grimoire.update library "general/one" (skill ~body:"# Last" "one");
      check "sealed" ((Grimoire.seal library ~message:"last" []).paths = [ "general/one" ]);
      check "noted" (Grimoire.drop_note library ~source:"practice" "last" > 0);
      check "without waiting" (Unix.gettimeofday () -. start < 5.))

let%test_unit "nothing mistakes a caller's timeout for an answer [budget 60s: hundreds of timeouts, some of them in Git]" =
  (* Defined here, its name does not tell a module. *)
  let exception Timeout in
  with_library (fun library ->
      for index = 1 to 12 do
        let name = Printf.sprintf "tea-%d" index in
        ignore (Grimoire.inscribe library ~name (skill ~description:("Brew tea number " ^ string_of_int index) name))
      done;
      let call tool fields () = ignore (Grimoire.call library tool (Record fields)) in
      let calls =
        [
          ("search", 300, fun () -> ignore (Grimoire.search library "brew tea"));
          ("list", 300, fun () -> ignore (Grimoire.list library));
          ("validate", 300, fun () -> ignore (Grimoire.validate_all library ()));
          ("history", 200, fun () -> ignore (Grimoire.history ~path:"general/tea-1" library));
          ("search tool", 200, call "search_grimoire" [ ("query", Text "brew tea") ]);
          ("catalogue", 200, call "run_catalogue" []);
          ("pending", 60, fun () -> ignore (Grimoire.pending library));
          ( "seal", 40, fun () ->
              Grimoire.update library "general/tea-1" (skill ~body:(string_of_float (Unix.gettimeofday ())) "tea-1");
              ignore (Grimoire.seal library []) );
          ( "rollback", 40, fun () ->
              let first = List.hd (List.rev (Grimoire.history ~path:"general/tea-2" library)) in
              check "restored" (Grimoire.rollback library "general/tea-2" first.hash) );
          ("bad note", 200, fun () -> for _ = 1 to 50 do call "hone_spell" [ ("noteIds", List [ Number 99. ]) ] () done);
        ]
      in
      let timer after = ignore (Unix.setitimer ITIMER_REAL { it_interval = 0.; it_value = after }) in
      let is_armed = ref false and has_raised = ref false in
      let before =
        Sys.signal Sys.sigalrm
          (Signal_handle (fun _ -> if !is_armed then (is_armed := false; has_raised := true; raise Timeout)))
      in
      let swallowed (name, times, call) =
        let time () = let started = Unix.gettimeofday () in call (); Unix.gettimeofday () -. started in
        (* The fastest, as a busy machine would set most timers too late. *)
        let usual = List.fold_left Float.min infinity (List.init 5 (fun _ -> time ())) in
        let missing = ref 0 and interrupted = ref 0 in
        for _ = 1 to times do
          has_raised := false;
          (try
             is_armed := true;
             timer (0.00001 +. Random.float usual);
             call ();
             is_armed := false;
             if !has_raised then incr missing
           with
          | Timeout -> incr interrupted
          | error -> check (name ^ " raised " ^ Printexc.to_string error) false);
          timer 0.
        done;
        check (Printf.sprintf "%s is interrupted often enough: %d" name !interrupted) (10 * !interrupted > times);
        if !missing = 0 then None else Some (Printf.sprintf "%s: %d of %d" name !missing (!missing + !interrupted))
      in
      let swallowed =
        Fun.protect
          ~finally:(fun () ->
            is_armed := false;
            timer 0.;
            Sys.set_signal Sys.sigalrm before)
          (fun () -> List.filter_map swallowed calls)
      in
      check (String.concat ", " swallowed) (swallowed = []))

let%test_unit "a caller's failure leaves no lock behind, whenever it comes [budget 60s: hundreds of updates]" =
  with_folder (fun folder ->
      let git_dir = folder ^ "/history" in
      Grimoire.with_open ~git_dir (folder ^ "/spells") (fun library ->
          ignore (Grimoire.inscribe library ~name:"tea" (skill "tea"));
          let is_armed = ref false in
          (* Unlike an exception of the caller's own, this one looks like OCaml's. *)
          let raise_failure _ = if !is_armed then (is_armed := false; failwith "timeout") in
          let before = Sys.signal Sys.sigalrm (Signal_handle raise_failure) in
          let timer after = ignore (Unix.setitimer ITIMER_REAL { it_interval = 0.; it_value = after }) in
          let update () = Grimoire.update library "general/tea" (skill "tea") in
          let started = Unix.gettimeofday () in
          for _ = 1 to 5 do update () done;
          let usual = (Unix.gettimeofday () -. started) /. 5. in
          Fun.protect
            ~finally:(fun () -> is_armed := false; timer 0.; Sys.set_signal Sys.sigalrm before)
            (fun () ->
              for _ = 1 to 500 do
                (try is_armed := true; timer (0.00001 +. Random.float usual); update () with Failure _ -> ());
                is_armed := false;
                timer 0.;
                check "no lock is left" (not (Sys.file_exists (git_dir ^ "/grimoire.lock")))
              done)))

let%test_unit "a stopped move, shelve, unshelve or delete can be sealed later [budget 60s: dozens of moves]" =
  let exception Stop in
  let is_armed = ref false in
  let before = Sys.signal Sys.sigalrm (Signal_handle (fun _ -> if !is_armed then (is_armed := false; raise Stop))) in
  let timer after = ignore (Unix.setitimer ITIMER_REAL { it_interval = 0.; it_value = after }) in
  let calm () = is_armed := false; timer 0. in
  Fun.protect
    ~finally:(fun () -> calm (); Sys.set_signal Sys.sigalrm before)
    (fun () ->
      List.iter
        (fun (prepare, write) ->
          for step = 1 to 6 do
            with_library (fun library ->
                let started = Unix.gettimeofday () in
                List.iter (fun name -> ignore (Grimoire.inscribe library ~name (skill name))) [ "one"; "two" ];
                let usual = (Unix.gettimeofday () -. started) /. 2. in
                prepare library;
                (try is_armed := true; timer (usual *. float_of_int step /. 7.); write library with Stop -> ());
                calm ();
                Grimoire.update library "general/two" (skill ~body:"# Changed" "two");
                check "sealed" (List.mem "general/two" (Grimoire.seal library []).paths);
                check "nothing is left" (Grimoire.pending library = []))
          done)
        [
          (ignore, fun library -> Grimoire.move library "general/one" "other/one");
          (ignore, fun library -> Grimoire.shelve library "general/one");
          ((fun library -> Grimoire.shelve library "general/one"), fun library -> Grimoire.unshelve library "general/one");
          (ignore, fun library -> Grimoire.delete library "general/one");
        ])

let%test_unit "failures of Git are told while the program ignores its children [budget 10s: a dozen of Git's processes]" =
  let before = Sys.signal Sys.sigchld Signal_ignore in
  Fun.protect
    ~finally:(fun () -> Sys.set_signal Sys.sigchld before)
    (fun () ->
      with_library (fun library ->
          ignore (Grimoire.inscribe library ~name:"one" (skill "one"));
          check "nothing to seal" ((Grimoire.seal library []).paths = []);
          Grimoire.update library "general/one" (skill ~body:"# Changed" "one");
          check "sealed" ((Grimoire.seal library []).paths = [ "general/one" ]);
          check "ranked" ((Grimoire.get library "general/one").rank = 2);
          check "a commit that is not there" (not (Grimoire.rollback library "general/one" "deadbeef")));
      let now = Sys.signal Sys.sigchld Signal_ignore in
      check "still ignored" (now = Signal_ignore))
