(* Skills of others: finding, adopting and updating them. The world outside is a function here, as
   requests are data; nothing reaches the network. *)

open Grimoire_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let forall = Hunt.Prop.forall
let eq label expected got = Hunt.Unit.check_eq label ~show:Fun.id ~expected ~got

(* {1 A world} *)

type world = { mutable version : int; mutable commit : string; mutable requests : Task.request list }

let new_world () = { version = 1; commit = "c1"; requests = [] }
let bytes text = Blob.of_bytes (Array.init (String.length text) (fun at -> Char.code text.[at]))
let reply ?(status = 200) ?(reason = "OK") body = { Task.status; reason; body = bytes body }

let archive files =
  let entry (name, text) = { Archives.name = "repo-main/" ^ name; body = File text } in
  Archives.gzip (Archives.tar (List.map entry files))

let files world = function
  | "octo/tools" ->
      [ ("SKILL.md", Sample.skill "tools" ~body:("Version " ^ string_of_int world.version)); ("references/a.md", "a"); (".git/config", "no") ]
  | "octo/many" ->
      [
        ("skills/first/SKILL.md", Sample.skill "first"); ("skills/second/SKILL.md", Sample.skill "second" ~description:"Something else");
        ("skills/Broken Name/SKILL.md", "nothing"); ("skills/broken/SKILL.md", "nothing"); ("readme.md", "x");
      ]
  | _ -> []

let hub_items =
  {|[{"slug":"first","name":"first","description":"First","sourceRepo":"octo/many","totalInstalls":12},
     {"slug":"second","name":"second","description":"Second","source_repo":"https://github.com/octo/many.git","skill_path":"skills/second/SKILL.md","ref":"v 1"},
     {"slug":"tools","name":"tools","description":"Tools","repository":{"full_name":"octo/tools"},"adoptionCount":3},
     {"slug":"given","name":"given","description":"Given","repo":"octo/tools","fetch_url":"https://example.invalid/given"},
     {"slug":"first","name":"again","description":"Again","sourceRepo":"octo/many"},
     {"slug":"odd","name":"odd","description":"Odd","repo":"../etc"}, {"slug":7}, null, 3]|}

let answer world (request : Task.request) =
  world.requests <- request :: world.requests;
  match Url.path_parts request.url ~origin:"https://" with
  | [ "codeload.github.com"; owner; repo; "tar.gz"; reference ] -> (
      match files world (owner ^ "/" ^ repo) with
      | [] -> Ok (reply "" ~status:404 ~reason:"Not Found")
      | _ when reference = "page" -> Ok (reply "<html>")
      | files -> Ok (reply (archive files)))
  | [ "api.github.com"; "search"; "code" ] when Text.contains request.url "secret" -> Ok (reply "{}" ~status:401)
  | [ "api.github.com"; "search"; "code" ] ->
      Ok (reply {|{"items":[{"name":"SKILL.md","path":"a b/SKILL.md","repository":{"full_name":"octo/tools"}},{"path":3},null]}|})
  | [ "api.github.com"; "repos"; "octo"; "many"; "git"; "trees"; "HEAD" ] ->
      Ok (reply {|{"tree":[{"type":"blob","path":"deep/down/first/SKILL.md"},{"type":"blob","path":"skills/first/SKILL.md"},{"type":"tree","path":"skills"},{"type":"blob","path":"readme.md"}]}|})
  | [ "api.github.com"; "repos"; "octo"; "tools"; "commits" ] -> Ok (reply (Printf.sprintf {|[{"sha":"%s"}]|} world.commit))
  | "agentskillhub.dev" :: "api" :: "v1" :: rest -> (
      match rest with
      | [ "search" ] when Text.contains request.url "down" -> Ok (reply "" ~status:503)
      | [ "search" ] when Text.contains request.url "strange" -> Ok (reply {|{"hello":1}|})
      | [ "search" ] when Text.contains request.url "wrapped" -> Ok (reply ({|{"results":|} ^ hub_items ^ "}"))
      | [ "search" ] -> Ok (reply hub_items)
      | [ "skills"; "tools" ] -> Ok (reply {|{"repo":"octo/tools","ref":"v1"}|})
      | [ "skills"; "empty" ] -> Ok (reply "{}")
      | [ "skills"; "check-updates" ] -> Ok (reply {|{"c0":"c9"}|})
      | [ "repos"; "analyze" ] when Text.contains (Option.get request.body) "fail" -> Ok (reply "" ~status:500 ~reason:"Broken")
      | [ "repos"; "analyze" ] -> Ok (reply (Option.get request.body))
      | _ -> Ok (reply "" ~status:404 ~reason:"Not Found"))
  | _ -> Error (Fault.Other "fetch failed")

let rec drive world = function Task.Done value -> value | Fetch (request, rest) -> drive world (rest (answer world request))

(* Folders that fetching left behind. *)
let staged () =
  List.length (List.filter (String.starts_with ~prefix:"grimoire-scout-") (Array.to_list (Sys.readdir (Filename.get_temp_dir_name ()))))

(* {1 Sources} *)

let show_place : Scouting.place -> string = function
  | Hub name -> "hub " ^ name
  | Local path -> "local " ^ path
  | Repository url -> "git " ^ url
  | On_github { owner; repo; reference; folder; _ } ->
      let shown = Option.value ~default:"-" in
      String.concat " " [ "github"; owner; repo; shown reference; shown folder ]

let%test_unit "a source means one thing" =
  List.iter
    (fun (source, expected) -> eq source expected (show_place (Scouting.resolve source)))
    [
      ("skhub:tools", "hub tools"); ("./here", "local ./here"); ("/there", "local /there"); ("octo/tools", "github octo tools - -");
      ("https://github.com/octo/tools", "github octo tools - -"); ("https://github.com/octo/tools.git?x#y", "github octo tools - -");
      ("https://github.com/octo/tools/tree/v1", "github octo tools v1 -"); ("https://github.com/octo/tools/tree/v1/a%20b/c", "github octo tools v1 a b/c");
      ("https://github.com/octo/tools/tree/v1/../../../x", "github octo x - -"); ("https://github.com/octo", "git https://github.com/octo");
      ("https://github.com/octo/tools/blob/v1/a", "github octo tools - -"); ("git@github.com:a/b", "git git@github.com:a/b");
      ("https://example.invalid/a.git", "git https://example.invalid/a.git"); ("a:b/c", "git a:b/c"); ("one", "git one"); ("/", "local /");
    ]

let%prop "parts of a URL survive" =
  forall ~print:String.escaped Gen.(map Unicode.well_formed string) (fun text ->
      let encoded = Url.encode text in
      String.for_all (fun byte -> Url.is_plain (Char.code byte) || byte = '%') encoded
      && (Text.contains text {js|�|js} || Url.decode encoded = text))

let%test_unit "a malformed part of a URL is refused" =
  List.iter (fun part -> eq part "URI malformed" (Sample.refused (fun () -> Url.decode part))) [ "%"; "%4"; "%zz"; "%ff"; "a%c3" ]

(* {1 Adopting and updating} *)

let with_grimoire run = Sample.with_root (fun context -> Sample.with_db (fun db -> run context db))
let paths (adopted, _) = String.concat " " (List.map (fun (item : Scouting.adoption) -> item.spell.place.path) adopted)
let errors (_, refused) = String.concat "; " (List.map (fun (item : Scouting.refusal) -> item.error) refused)

let%test_unit "skills of a repository become spells [budget 20s: commits]" =
  with_grimoire (fun context db ->
      let world = new_world () and before = staged () in
      let scout ?strict ?filter source = drive world (Scouting.scout ~db ?strict ?filter context source) in
      let first = scout "octo/many" in
      eq "adopted" "general/first general/second" (paths first);
      eq "the rest is not" "" (errors first);
      eq "again" "Spell already exists at general/first; Spell already exists at general/second" (errors (scout "octo/many"));
      eq "one folder" "general/second" (Keeper.delete ~db context "general/second"; paths (scout "https://github.com/octo/many/tree/v1/skills/second"));
      eq "from the registry" "general/tools" (paths (scout "skhub:tools"));
      Hunt.Unit.check "without a repository inside" (List.map fst (Files.entries (context.root ^ "/general/tools")) = [ "SKILL.md"; "references" ]);
      List.iter
        (fun (source, expected) -> eq source expected (Sample.refused (fun () -> scout source)))
        [
          ("octo/nobody", "Failed to download tarball: 404 Not Found"); ("skhub:nobody", "AgentSkillHub lookup failed: 404 Not Found");
          ("skhub:empty", "AgentSkillHub response missing repo field");
          ("one", "Repository URL must use http, https, file, or an absolute local path");
        ];
      Hunt.Unit.check "a page is no archive" (Sample.refused (fun () -> scout "https://github.com/octo/many/tree/page") <> "");
      Hunt.Unit.check "strict" (Text.contains (Sample.refused (fun () -> scout ~strict:true "octo/many")) "broken");
      let picked = scout ~filter:(fun (skill : Scouting.skill) -> skill.name = "broken") "octo/many" in
      Hunt.Unit.check "picked though invalid" (fst picked = [] && Text.contains (errors picked) "Invalid SKILL.md at ");
      Hunt.Unit.check "nothing left behind" (staged () = before))

let%test_unit "a repository is cloned, but options are no names [budget 10s: programs]" =
  Sample.with_folder (fun folder ->
      let origin = { Git.root = folder ^ "/origin"; git_dir = None } in
      Schema.prepare_root origin;
      ignore (Sample.inscribe origin "one" (Sample.skill "one"));
      let bare = folder ^ "/bare.git" in
      ignore (Sample.shell "git" [ "clone"; "-q"; "--bare"; Git_dir.of_context origin; bare ]);
      let context = { Git.root = folder ^ "/root"; git_dir = None } in
      Schema.prepare_root context;
      eq "adopted" "general/one" (paths (drive (new_world ()) (Scouting.scout context ("file://" ^ bare))));
      let clone ?(url = bare) reference = Sample.refused (fun () -> Scouting.clone url (folder ^ "/copy") reference) in
      List.iter
        (fun name -> Hunt.Unit.check (String.escaped name) (Text.starts_with (clone (Some name)) "Repository ref must not"))
        [ "--upload-pack=x"; "a b"; " a"; "a\n"; "\127" ];
      List.iter
        (fun url -> Hunt.Unit.check url (Text.starts_with (clone ~url None) "Repository URL must"))
        [ "ext::sh -c x"; "--upload-pack=x"; "relative"; "/a\nb"; "ssh://x" ];
      Hunt.Unit.check "not there" (clone (Some "nowhere") <> "");
      Hunt.Unit.check "nothing was made" (not (Files.exists (folder ^ "/copy"))))

let origin : Provenance.source = { Provenance.local with kind = "github"; url = Some "octo/tools"; repo = Some "octo/tools"; commit = Some "c0" }

let%test_unit "an update replaces only what nobody honed [budget 20s: commits]" =
  with_grimoire (fun context db ->
      let world = new_world () and path = "general/tools" in
      Sample.with_folder (fun folder ->
          List.iter (fun (name, text) -> Files.write_text (folder ^ "/" ^ name) text) [ List.hd (files world "octo/tools") ];
          let adopted = Scouting.adopt ~db ~now:Sample.start ~origin:{ origin with version = Some "1" } context folder in
          Hunt.Unit.check "remembered" (Option.is_some adopted.provenance));
      Hunt.Unit.check "noted in the file" (Text.contains (Spell.content context.root path) "importedAt: 2025-06-15T15:06:40.000Z");
      let checks = drive world (Scouting.check_updates context db) in
      Hunt.Unit.check "latest" (List.map (fun (c : Scouting.check) -> (c.latest, c.rank)) checks = [ (Some (Json.text "c1"), 1) ]);
      let update () = drive world (Scouting.apply_update context db path) in
      world.version <- 2;
      Hunt.Unit.check "applied" (update () = Applied 2);
      Hunt.Unit.check "text" (Text.contains (Spell.content context.root path) "Version 2");
      let upstream = Spell.content context.root path in
      world.version <- 3;
      (match update () with
      | Reconcile versions ->
          Hunt.Unit.check "all versions"
            (Text.contains versions.original "Version 1" && versions.current = upstream && Text.contains versions.upstream "Version 3" && versions.rank = 2 && List.length versions.history = 2)
      | Applied _ -> Hunt.Unit.fail "would have lost local work");
      Hunt.Unit.check "untouched" (Spell.content context.root path = upstream);
      Provenance.update db path { origin with kind = "agentskillhub" };
      Hunt.Unit.check "asked the registry" (List.map (fun (c : Scouting.check) -> c.latest) (drive world (Scouting.check_updates context db)) = [ Some (Json.text "c9") ]);
      Provenance.update db path { origin with path = Some "gone" };
      eq "folder" "Upstream skill not found for general/tools (sourcePath: gone)" (Sample.refused update);
      Provenance.update db path Provenance.local;
      eq "local" "Provenance for general/tools has no source URL or repo" (Sample.refused update);
      Provenance.delete db path;
      eq "unknown" "No provenance record for general/tools" (Sample.refused update);
      eq "twice" "Provenance for general/tools not found" (Sample.refused (fun () -> Provenance.delete db path)))

(* {1 Registries} *)

let search world query =
  let told = ref [] in
  let found = drive world (Registry.search query ~warn:(fun warning -> told := warning.code :: !told)) in
  (List.map (fun (r : Registry.result) -> r.slug ^ " " ^ r.url) found, List.rev !told)

let%test_unit "what registries tell becomes links to single skills" =
  let world = new_world () in
  let first = "first https://github.com/octo/many/tree/HEAD/skills/first" in
  let found, told = search world "wrapped" in
  Hunt.Unit.check_eq "found" ~show:(String.concat "\n")
    ~expected:
      [
        first; "second https://github.com/octo/many/tree/v%201/skills/second"; "tools https://github.com/octo/tools"; "given https://example.invalid/given";
        "octo/tools/a b/SKILL.md https://github.com/octo/tools/tree/HEAD/a%20b";
      ]
    ~got:found;
  Hunt.Unit.check "one is not located" (told = [ "path_unresolved" ]);
  Hunt.Unit.check "one request for each repository" (List.length (List.filter (fun (r : Task.request) -> Text.contains r.url "/git/trees/") world.requests) = 2);
  Hunt.Unit.check "down" (search world "down" = ([ "octo/tools/a b/SKILL.md https://github.com/octo/tools/tree/HEAD/a%20b" ], []));
  Hunt.Unit.check "strange" (List.length (fst (search world "strange")) = 1);
  Hunt.Unit.check "no token" (List.mem "auth_required" (snd (search world "secret")));
  let asked = List.length world.requests in
  Hunt.Unit.check "blank" (search world " " = ([], []) && List.length world.requests = asked)

let%test_unit "the local index remembers what was found" =
  let world = new_world () in
  let list items _ = Ok (reply items) in
  Sample.with_db (fun db ->
      Registry.install db;
      let rec refresh answer = function Task.Done value -> value | Fetch (request, rest) -> refresh answer (rest (answer request)) in
      let items = {|[{"source":"github","slug":"a","name":"Ünï","description":"100% done","adoptionCount":2.5},{"source":"github","slug":"b","name":"b","sourceRepo":"o/r"}]|} in
      Hunt.Unit.check "new" (refresh (list items) (Registry.refresh ~terms:[ "x" ] db) = (2, 0));
      Hunt.Unit.check "known" (refresh (list items) (Registry.refresh ~terms:[ "x" ] db) = (0, 2));
      Hunt.Unit.check "down" (refresh (fun _ -> Ok (reply "" ~status:500)) (Registry.refresh db) = (0, 0));
      eq "no list" "items is not iterable" (Sample.refused (fun () -> refresh (list "{}") (Registry.refresh db)));
      let found query = List.map (fun (known : Registry.known) -> (known.entry.slug, known.entry.adoptions)) (Registry.search_known db query) in
      Hunt.Unit.check "by description" (found "done" = [ ("a", Some 2.5) ]);
      Hunt.Unit.check "by name" (found "B" = [ ("b", None) ]));
  Hunt.Unit.check "analysis" (Json.print (drive world (Registry.analyze "o/r")) = {|{"url":"o/r"}|});
  eq "failed" "analyzeRepo failed: 500 Broken" (Sample.refused (fun () -> drive world (Registry.analyze "fail")));
  eq "blank" "analyzeRepo requires a non-empty URL" (Sample.refused (fun () -> Registry.analyze " "))

(* {1 The tool} *)

let%test_unit "the tool answers each action [budget 20s: commits]" =
  with_grimoire (fun repository db ->
      let world = new_world () in
      let tool = Option.get (Tools.find "scout_skills") in
      let call ?(db = Some db) fields =
        let input = Json.record (List.map (fun (name, value) -> (name, Json.text value)) fields) in
        Tool.to_json (drive world (Tools.run tool { repository; db; has_own_git_dir = false } input))
      in
      let summary json = Json.to_text (Json.get json "summary") in
      eq "search" "Found 5 skills." (summary (call [ ("action", "search"); ("query", "wrapped") ]));
      eq "adopt" "Adopted 2 spell(s), skipped 0." (summary (call [ ("action", "adopt"); ("source", "octo/many") ]));
      let again = call [ ("action", "adopt"); ("source", "octo/many") ] in
      Hunt.Unit.check "again" (List.length (Json.items (Json.get again "warnings")) = 2);
      Provenance.record db "general/first" { origin with path = Some "skills/first"; url = Some "octo/many" };
      eq "check" "Found 1 update available." (summary (call [ ("action", "check_updates") ]));
      let update = [ ("action", "apply_update"); ("path", "general/first") ] in
      eq "apply" "Applied update to `general/first`, new rank: 1." (summary (call update));
      ignore (Keeper.update repository "general/first" (Sample.skill "first" ~body:"Own words"));
      ignore (Seal.run repository []);
      eq "reconcile" "Update for `general/first` requires manual reconciliation." (summary (call update));
      Hunt.Unit.check "without a database" (Json.to_text (Json.get (call ~db:None update) "outcome") = "error"))
