(* The compiled program, started, interrupted and crowded as users do. *)

open Hunt.System

(* Nothing a test forgets to say may lead to the spells, the history or the notes of its user. *)
let () =
  Unix.putenv "HOME" (Filename.concat (Sys.getcwd ()) "no-home");
  List.iter
    (fun name -> Unix.putenv ("GHOSTPAW_" ^ name) "")
    [ "GRIMOIRE_DB"; "GRIMOIRE_ROOT"; "GRIMOIRE_GIT_DIR"; "GRIMOIRE_REQUIRE_EXPLICIT"; "QUIET" ]

let cli = "../../bin/main.exe"
let grimoire arguments = (cli :: arguments) @ [ "--db"; "state/grimoire.db"; "--root"; "state/spells" ]
let drop content = grimoire [ "note"; "drop"; content; "--source"; "hunt"; "-q" ]

let inscribe name =
  grimoire [ "spell"; "inscribe"; "--name"; name; "--content"; Sample.skill name; "-q" ]

let count sb sql =
  let open Grimoire_engine in
  let db = Db.open_read (Filename.concat (dir sb) "state/grimoire.db") in
  Fun.protect ~finally:(fun () -> Db.close db) (fun () ->
      check "the file is sound" (Db.one db "SELECT count(*) FROM pragma_integrity_check WHERE integrity_check <> 'ok'" [] (fun row -> Db.int row 0) = Some 0);
      Option.get (Db.one db sql [] (fun row -> Db.int row 0)))

let notes sb = count sb "SELECT count(*) FROM spell_notes"
let git sb arguments = succeed sb ("git" :: "--git-dir" :: "state/spells/.grimoire-git" :: arguments)
let lines text = List.filter (( <> ) "") (String.split_on_char '\n' text)
let committed sb = List.filter (fun file -> contains file "SKILL.md") (lines (git sb [ "ls-tree"; "-r"; "--name-only"; "HEAD" ]))
let ended p = wait_exit p ~timeout:60. ()

let%system "killed in the middle of notes, the file stays whole and every answer was true [budget 60s: a process]" =
 fun sb ->
  let writer = spawn sb ~input:Pipe (grimoire [ "mcp" ]) in
  send writer ({|{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}|} ^ "\n");
  for i = 1 to 400 do
    send writer (Printf.sprintf {|{"jsonrpc":"2.0","id":%d,"method":"tools/call","params":{"name":"drop_note","arguments":{"content":"note %d","source":"hunt"}}}|} i i ^ "\n")
  done;
  wait_output writer ~timeout:60. {|"id":60,|};
  signal writer Sys.sigkill;
  ignore (ended writer);
  let confirmed = List.length (String.split_on_char '\n' (output writer)) - 2 in
  let kept = notes sb in
  check (Printf.sprintf "%d were confirmed, %d are there" confirmed kept) (kept >= confirmed && kept <= confirmed + 1);
  ignore (succeed sb (drop "afterwards"))

let%system "killed at any moment of a write to a spell, the next one goes on [budget 2m: 15 kills]" =
 fun sb ->
  ignore (succeed sb (inscribe "first"));
  for i = 1 to 15 do
    let writer = spawn sb (inscribe (Printf.sprintf "spell-%d" i)) in
    Unix.sleepf (0.003 *. float i);
    signal writer Sys.sigkill;
    ignore (ended writer);
    (* Git of the killed program may still be at work. *)
    ignore (succeed sb (inscribe (Printf.sprintf "after-%d" i)))
  done;
  ignore (git sb [ "fsck"; "--strict" ]);
  let files = committed sb in
  check "all that were confirmed" (List.for_all (fun i -> List.mem (Printf.sprintf "general/after-%d/SKILL.md" i) files) (List.init 15 succ));
  check "no lock is left" (not (exists sb "state/spells/.grimoire-git/grimoire.lock"))

let%system "a crowd of writers and readers in a new folder [budget 60s: 24 programs]" =
 fun sb ->
  let programs =
    List.init 24 (fun i ->
        spawn sb
          (match i mod 4 with
          | 0 | 1 -> inscribe (Printf.sprintf "spell-%d" i)
          | 2 -> drop (Printf.sprintf "note %d" i)
          | _ -> grimoire [ "search"; "release"; "-q" ]))
  in
  List.iteri (fun i p -> let status = ended p in check (string_of_int i ^ ": " ^ output p) (status = Unix.WEXITED 0 || i mod 4 = 3)) programs;
  check "all spells are committed" (List.length (committed sb) = 12);
  check "all notes are there" (notes sb = 6);
  check "nothing is pending" (contains (succeed sb (grimoire [ "review"; "chapters"; "--json" ])) "12")

let%system "the same spell from everyone is one spell [budget 60s: 12 programs]" =
 fun sb ->
  let programs = List.init 12 (fun _ -> spawn sb (inscribe "same")) in
  let won = List.filter (fun p -> ended p = Unix.WEXITED 0) programs in
  check "one won" (List.length won = 1);
  check "one commit" (List.length (lines (git sb [ "log"; "--format=%s"; "--"; "general/same" ])) = 1)

let%system "a lock of a dead program is taken over by one, not by all [budget 60s: 10 programs]" =
 fun sb ->
  ignore (succeed sb (inscribe "first"));
  let gone = spawn sb [ "true" ] in
  ignore (ended gone);
  write sb "state/spells/.grimoire-git/grimoire.lock" (Printf.sprintf {|{"pid":%d,"timestamp":%.0f}|} (pid gone) (Unix.time () *. 1000.));
  let programs = List.init 10 (fun i -> spawn sb (inscribe (Printf.sprintf "spell-%d" i))) in
  List.iter (fun p -> let status = ended p in check (output p) (status = Unix.WEXITED 0)) programs;
  check "all" (List.length (committed sb) = 11)

let%system "a read changes nothing" =
 fun sb ->
  ignore (succeed sb (inscribe "first"));
  let state = Filename.concat (dir sb) "state" in
  let folders = [ state; state ^ "/spells"; state ^ "/spells/.grimoire-git" ] in
  let look () = List.map Sys.readdir folders in
  let before = look () in
  check "found" (contains (succeed sb (grimoire [ "search"; "release"; "-q" ])) "first");
  check "unchanged" (look () = before)

let%system "names and texts never reach a shell or an option of Git" =
 fun sb ->
  ignore (succeed sb (inscribe "first"));
  List.iter
    (fun path ->
      List.iter
        (fun arguments -> check path ((run_cmd sb (grimoire arguments)).status <> Unix.WEXITED 0))
        [ [ "spell"; "hone"; "--paths=" ^ path ]; [ "spell"; "shelve"; "--path=" ^ path ]; [ "spell"; "rollback"; "general/first"; path ] ])
    [ "--exec=touch pwned"; "$(touch pwned)"; "`touch pwned`"; "general/x; touch pwned"; "--upload-pack=touch pwned"; "-c"; "../../pwned" ];
  let source = "ext::sh -c touch% pwned" in
  check "source" ((run_cmd sb (grimoire [ "scout"; "adopt"; "--source=" ^ source ])).status <> Unix.WEXITED 0);
  check "nothing happened" (not (exists sb "pwned" || exists sb "state/pwned" || exists sb "state/spells/pwned"))

let%system "hooks and settings of a user do not get in the way [budget 10s: programs]" =
 fun sb ->
  write sb "home/.gitconfig" "[user]\n\tname = Somebody\n\temail = some@example.invalid\n[init]\n\tdefaultBranch = trunk\n[core]\n\tautocrlf = true\n[status]\n\tshowUntrackedFiles = no\n[diff]\n\tnoprefix = true\n[log]\n\tshowSignature = false\n";
  let env = [ ("HOME", Filename.concat (dir sb) "home"); ("GIT_CONFIG_GLOBAL", Filename.concat (dir sb) "home/.gitconfig") ] in
  let nobody = [ "env"; "-u"; "GIT_AUTHOR_NAME"; "-u"; "GIT_AUTHOR_EMAIL"; "-u"; "GIT_COMMITTER_NAME"; "-u"; "GIT_COMMITTER_EMAIL" ] in
  let here = Filename.concat (Sys.getcwd ()) cli in
  List.iter (fun name -> ignore (succeed sb ~env (nobody @ (here :: List.tl (inscribe name))))) [ "first"; "second" ];
  check "author" (contains (git sb [ "log"; "-1"; "--format=%an" ]) "Somebody");
  check "rank" (contains (succeed sb ~env (grimoire [ "inspect"; "general/first"; "--json" ])) "\"rank\": 1")

let%system "what is no database is refused and left alone" =
 fun sb ->
  let text = String.concat "" (List.init 300 (fun _ -> "not a database. ")) in
  write sb "state/grimoire.db" text;
  check "read" (contains (refuse sb (grimoire [ "review"; "notes" ])) "not a database");
  check "write" (contains (refuse sb (drop "tea")) "not a database");
  check "untouched" (read sb "state/grimoire.db" = text)

let%system "a full reader that goes away does not matter" =
 fun sb ->
  let result = run_cmd sb [ "sh"; "-c"; Filename.concat (Sys.getcwd ()) cli ^ " tools --json 2>&1 | head -c 10" ] in
  check result.output (result.status = Unix.WEXITED 0 && String.length result.output = 10)

let%system "closed streams lead nowhere, least of all into a file" =
 fun sb ->
  let quiet = String.concat " " (List.map Filename.quote (Filename.concat (Sys.getcwd ()) (List.hd (drop "tea")) :: List.tl (drop "tea"))) in
  let result = run_cmd sb [ "sh"; "-c"; quiet ^ " <&- >&- 2>&-" ] in
  check result.output (result.status = Unix.WEXITED 0 && notes sb = 1)

let%system "a person in a terminal is not kept waiting for input" =
 fun sb ->
  let p = spawn sb ~input:Terminal (grimoire [ "note"; "drop" ]) in
  check "it ends by itself" (wait_exit p ~timeout:5. () = Unix.WEXITED 2)

(* The best of some runs: a busy machine slows most of them, slow code slows all. *)
let fastest_ms run =
  let time () =
    let start = Unix.gettimeofday () in
    ignore (run ());
    1000. *. (Unix.gettimeofday () -. start)
  in
  List.fold_left min infinity (List.init 15 (fun _ -> time ()))

let%system "it starts at once" =
 fun sb ->
  ignore (succeed sb (drop "tea"));
  let version = fastest_ms (fun () -> succeed sb [ cli; "--version" ]) in
  let review = fastest_ms (fun () -> succeed sb (grimoire [ "review"; "notes" ])) in
  check (Printf.sprintf "%.1f ms, %.1f ms" version review) (version < 60. && review < 80.)
