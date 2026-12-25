(* What the engine reads from a Git directory by itself, against what Git answers. *)

open Grimoire_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let forall = Hunt.Prop.forall
let lines text = List.filter (( <> ) "") (String.split_on_char '\000' text)

type step = Write of string * string | Take of string | Commit | Pack_refs | Repack | Compress | Split | Detach | Branch

let gen_step =
  let file = Gen.oneof_list [ "a/x/SKILL.md"; "a/x/run.sh"; "a/y/SKILL.md"; "b/x/SKILL.md"; "b/Müller/SKILL.md"; "b/" ^ String.make 200 'l' ^ "/SKILL.md" ] in
  Gen.(
    oneof_weighted
      [
        (8, map2 (fun file text -> Write (file, text)) file (oneof_list [ "1"; "2"; "3" ]));
        (3, map (fun file -> Take file) file);
        (6, return Commit); (2, return Pack_refs); (1, return Repack); (2, return Compress); (1, return Split); (1, return Detach);
        (1, return Branch);
      ])

let show_step = function
  | Write (file, text) -> file ^ " := " ^ text
  | Take file -> "untrack " ^ file
  | Commit -> "commit" | Pack_refs -> "pack refs" | Repack -> "repack" | Compress -> "index v4" | Split -> "split" | Detach -> "detach" | Branch -> "branch"

let take (context : Git.context) step =
  let git arguments = ignore (Sample.git context arguments) in
  match step with
  | Write (file, text) ->
      let path = context.root ^ "/" ^ file in
      Files.make_directories (Paths.dirname path);
      Files.write_text path text;
      git [ "add"; "--"; path ]
  | Take file -> git [ "rm"; "-q"; "--cached"; "--ignore-unmatch"; "--"; context.root ^ "/" ^ file ]
  | Commit -> git [ "commit"; "-q"; "--allow-empty"; "-m"; "by hand" ]
  | Pack_refs -> git [ "pack-refs"; "--all" ]
  | Repack -> git [ "repack"; "-a"; "-q" ]
  | Compress -> git [ "update-index"; "--index-version"; "4" ]
  | Split -> git [ "update-index"; "--split-index" ]
  | Detach -> git [ "checkout"; "-q"; "--detach" ]
  | Branch -> git [ "checkout"; "-q"; "-B"; "other/branch" ]

let%prop "index and head are read as Git reads them [budget 2m: 30 repositories, 500 programs]" =
  forall ~count:30 ~print:(Print.list show_step) Gen.(list_size (int_range 1 8) gen_step) (fun steps ->
      Sample.with_root (fun context ->
          let dir = Git_dir.of_context context in
          List.for_all
            (fun step ->
              take context step;
              Git_index.files dir = lines (Sample.git context [ "ls-files"; "-z" ])
              && Git_refs.head dir = Some (String.trim (Sample.git context [ "rev-parse"; "HEAD" ])))
            steps))

let%prop "a damaged index is read or left to Git [budget 5s: 2,000 files]" =
  let index =
    lazy
      (Sample.with_root (fun context ->
           List.iter (take context) [ Write ("a/x/SKILL.md", "1"); Write ("b/x/SKILL.md", "2"); Write ("b/x/run.sh", "2") ];
           Files.read_blob (Git_dir.of_context context ^ "/index")))
  in
  forall ~count:2000 ~print:Print.(pair int char) Gen.(pair nat char) (fun (at, by) ->
      let index = Lazy.force index in
      let bytes = Bytes.of_string index in
      Bytes.set bytes (at mod Bytes.length bytes) by;
      let is_read index = match Git_index.parse index with _ -> true | exception (Fault.Other _ | Invalid_argument _) -> true in
      is_read (Bytes.to_string bytes) && is_read (String.sub index 0 (at mod String.length index)))

(* {1 History} *)

let forget () = History_log.memory := ("", History_log.no_commits)

let gen_message =
  Gen.(
    map (String.concat "")
      (list_size (int_range 1 6)
         (oneof_list [ "seal"; " "; "\n"; "\n\n"; "COMMIT:"; "FILES:"; "Grimoire-Rollback: x"; "move a/x -> b/x"; "é"; "\t"; "\""; "\x1e"; "\x1f"; "M\ta/x/SKILL.md"; "\r" ])))

let%prop "whatever a message says, the history tells it from the files [budget 2m: 25 repositories, 100 commits]" =
  forall ~count:25 ~print:Print.(list string) Gen.(list_size (int_range 1 6) gen_message) (fun messages ->
      Sample.with_root (fun context ->
          List.iteri
            (fun index message ->
              take context (Write ("a/x/SKILL.md", string_of_int index));
              ignore (Sample.git context [ "commit"; "-q"; "--cleanup=verbatim"; "--allow-empty-message"; "-m"; message ]))
            messages;
          let subjects = lines (Sample.git context [ "log"; "-z"; "--format=%H %s" ]) in
          let read () =
            forget ();
            History.commits (Git_dir.of_context context)
          in
          let cold = read () in
          let shown (commit : History_log.commit) = commit.hash ^ " " ^ commit.subject in
          let files (commit : History_log.commit) = List.map (fun (change : History_log.change) -> change.first) commit.changes in
          List.map shown cold = subjects
          && List.for_all (fun commit -> files commit = [ "a/x/SKILL.md" ]) (List.take (List.length messages) cold)
          && read () = cold))

let%prop "a damaged log of its own is noticed or harmless [budget 1m: 150 logs that Git is asked for again]" =
  let state =
    lazy
      (let folder = Filename.temp_dir Sample.prefix "" in
       at_exit (fun () -> Sample.clean_up folder);
       let context = { Git.root = folder ^ "/root"; git_dir = None } in
       Schema.prepare_root context;
       List.iter (fun name -> ignore (Sample.inscribe context name (Sample.skill name))) [ "one"; "two"; "three" ];
       let dir = Git_dir.of_context context in
       let commits = History.commits dir in
       (dir, commits, Files.read_blob (dir ^ "/" ^ History_log.file_name)))
  in
  forall ~count:150 ~print:Print.(pair int bool) Gen.(pair nat bool) (fun (at, is_longer) ->
      let dir, commits, log = Lazy.force state in
      let log = if is_longer then log ^ String.make (1 + (at mod 100)) 'x' else String.sub log 0 (at mod String.length log) in
      Files.write_blob (dir ^ "/" ^ History_log.file_name) log;
      forget ();
      History.commits dir = commits)

let%test_unit "a kept answer of impossible length does not count [budget 5s: programs]" =
  Sample.with_root (fun context ->
      let dir = Git_dir.of_context context in
      ignore (Sample.inscribe context "one" (Sample.skill "one"));
      let commits = History.commits dir in
      Hunt.Unit.check "some" (commits <> []);
      List.iter
        (fun length ->
          Files.write_text (dir ^ "/" ^ History_log.file_name)
            (History_log.header ^ " " ^ String.make 40 'a' ^ " " ^ length ^ "\nabc");
          forget ();
          Hunt.Unit.check length (History.commits dir = commits))
        [ "4"; "9007199254740993"; "4611686018427387904"; String.make 26 '9'; String.make 400 '9' ])

let%test_unit "history that was rewritten is read anew [budget 5s: programs]" =
  Sample.with_root (fun context ->
      let dir = Git_dir.of_context context in
      let rank name = History.rank (History.ranks dir) ("general/" ^ name) in
      List.iter (fun name -> ignore (Sample.inscribe context name (Sample.skill name))) [ "one"; "two" ];
      Hunt.Unit.check "both" (rank "one" = 1 && rank "two" = 1);
      ignore (Sample.git context [ "update-ref"; "HEAD"; "HEAD~1" ]);
      Hunt.Unit.check "one" (rank "one" = 1 && rank "two" = 0);
      ignore (Sample.git context [ "commit"; "-q"; "-m"; "other words" ]);
      Hunt.Unit.check "again" (rank "two" = 1 && (List.hd (History.commits dir)).subject = "other words"))
