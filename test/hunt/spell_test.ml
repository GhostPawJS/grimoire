(* What spells, notes and their history look like to a reader. *)

open Grimoire_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let forall = Hunt.Prop.forall
let eq label expected got = Hunt.Unit.check_eq label ~show:Fun.id ~expected ~got

let write (context : Git.context) file text =
  let path = context.root ^ "/" ^ file in
  Files.make_directories (Paths.dirname path);
  Files.write_text path text

(* {1 Rendering} *)

let%test_unit "a master's spell shows its summary and tools, and a rollback is no progress [budget 20s: 12 commits]" =
  Sample.with_root (fun context ->
      let text version =
        Printf.sprintf "---\nname: one\ndescription: d\nallowed-tools: Bash\n---\n# One\n\n## Steps\nx %d\n\n##\n\nCompiled\n\nDo %d.\n\n## More\ny\n" version version
      in
      ignore (Sample.inscribe context "one" (text 1));
      let hone version =
        write context "general/one/SKILL.md" (text version);
        ignore (Seal.run context [ "general/one" ])
      in
      let shown () =
        let r = Spell.render context "general/one" in
        (r.rank, r.tools, r.summary)
      in
      List.iter hone [ 2; 3; 4; 5 ];
      Hunt.Unit.check "journeyman" (shown () = (5, None, None));
      hone 6;
      Hunt.Unit.check "expert" (shown () = (6, Some "Bash", None));
      List.iter hone [ 7; 8; 9; 10 ];
      Hunt.Unit.check "master" (shown () = (10, Some "Bash", Some "Do 10."));
      let first = List.hd (List.rev (History.entries ~path:"general/one" (Git_dir.of_context context))) in
      Hunt.Unit.check "restored" (Rollback.run context "general/one" (Text.first 8 first.hash));
      Hunt.Unit.check "same rank" (shown () = (10, Some "Bash", Some "Do 1.")))

let%test_unit "a summary ends where the next section starts" =
  List.iter
    (fun (body, expected) -> Hunt.Unit.check (String.escaped body) (Spell.compiled_summary body = expected))
    [
      ("## Compiled\nx\n## Next\ny", Some "x"); ("## Summary\nx", Some "x"); ("## Summary\n", None); ("## Summary", None); ("", None);
      ("##Summary\nx", None); ("### Summary\nx", None); ("a\n##\n\nSummary\nx\n###\ny", Some "x\n###\ny"); ("##", None); ("## Other\nx", None);
    ]

let%prop "a tier says how many seals are missing" =
  forall ~print:Print.int Gen.(int_range (-2) 15) (fun rank ->
      let missing = Tier.seals_to_next rank in
      if missing = 0 then Tier.of_rank rank = Master
      else
        List.for_all (fun step -> Tier.of_rank (rank + step) = Tier.of_rank rank) (List.init missing Fun.id)
        && Tier.of_rank (rank + missing) <> Tier.of_rank rank)

let%test_unit "a spell keeps its text when it moves, and gets its old one under the new name [budget 10s: programs]" =
  Sample.with_root (fun context ->
      let text key ending = Printf.sprintf "---%s%s one%s\ndescription: d%s\nmetadata:%s\n  name: kept%s\n---%s\nname: kept" ending key ending ending ending ending ending in
      List.iteri
        (fun index (key, ending) ->
          let target = Printf.sprintf "general/two-%d" index in
          ignore (Sample.inscribe context "one" (text ("\n" ^ key) ending));
          Keeper.move context "general/one" target;
          eq target (Text.replace_all (text ("\n" ^ key) ending) " one" (Printf.sprintf " two-%d" index)) (Spell.content context.root target))
        [ ("name:", ""); ("name:", "\r"); ("\"name\" :", ""); ("'name':", "") ];
      Files.write_text (context.root ^ "/general/two-0/SKILL.md") (Sample.skill "two-0" ~body:"New");
      ignore (Seal.run context []);
      let first = List.hd (List.rev (History.entries ~path:"general/two-0" (Git_dir.of_context context))) in
      Hunt.Unit.check "restored" (Rollback.run context "general/two-0" first.hash);
      match Skill_md.parse (Spell.content context.root "general/two-0") with
      | Ok { frontmatter; body } -> Hunt.Unit.check "renamed" (frontmatter.name = "two-0" && not (Text.contains body "New"))
      | Error error -> Hunt.Unit.fail error)

(* {1 Changes} *)

let%test_unit "changes are told by spell until they are sealed [budget 10s: programs]" =
  Sample.with_root (fun context ->
      List.iter (fun name -> ignore (Sample.inscribe context name (Sample.skill name))) [ "one"; "two" ];
      write context "general/one/SKILL.md" (Sample.skill "one" ~body:"New");
      write context "general/one/a.md" "x";
      Files.remove (context.root ^ "/general/two");
      write context "loose" "x";
      let expected = [ ("general/one", [ (Seal.Modified, "general/one/SKILL.md"); (Created, "general/one/a.md") ]); ("general/two", [ (Seal.Deleted, "general/two/SKILL.md") ]) ] in
      let show = List.map (fun (spell, files) -> spell ^ ": " ^ String.concat ", " (List.map (fun (status, file) -> Codec.status_name status ^ " " ^ file) files)) in
      Hunt.Unit.check_eq "all" ~show:(String.concat "\n") ~expected:(show expected) ~got:(show (Seal.changes context ()));
      Hunt.Unit.check "one" (Seal.changes context ~path:"general/two" () = List.tl expected);
      Hunt.Unit.check "diff" (Text.contains (Seal.diff context "general/one") "+New");
      Hunt.Unit.check "pending" (List.sort compare (Seal.pending context) = [ "general/one"; "general/two" ]);
      let sealed = Seal.run context [] in
      Hunt.Unit.check "sealed" (List.sort compare sealed.paths = [ "general/one"; "general/two" ]);
      Hunt.Unit.check "nothing left" (Seal.changes context () = [] && Seal.pending context = [] && Seal.diff context "general/one" = "");
      Hunt.Unit.check "nothing to do" (Seal.run context [] = { sealed with paths = []; ranks = [] });
      eq "unknown" "Spell not found: general/three" (Sample.refused (fun () -> Seal.run context [ "general/three" ])))

let%test_unit "names are read as Git quotes them [budget 5s: programs]" =
  let odd = [ "\""; "\\"; "é"; "日"; "\127"; " " ] @ List.init 31 (fun code -> String.make 1 (Char.chr (code + 1))) in
  let names = List.concat_map (fun text -> [ text; "a" ^ text ^ "1"; text ^ text ]) odd in
  Sample.with_root (fun context ->
      List.iter (fun name -> write context ("a/x/" ^ name) "x") names;
      ignore (Sample.git context [ "add"; "--"; context.root ]);
      let listed separator options = List.filter (( <> ) "") (Text.split (Sample.git context ("ls-files" :: options)) separator) in
      let plain = listed "\000" [ "-z" ] in
      Hunt.Unit.check "all there" (List.length plain = List.length names);
      Hunt.Unit.check "alike" (List.map Seal.unquote (listed "\n" []) = plain))

(* {1 The repository beside the root} *)

let%test_unit "history beside the root moves into it, unless it is of another root [budget 20s: programs]" =
  Sample.with_folder (fun folder ->
      let context = { Git.root = folder ^ "/root"; git_dir = None } in
      let legacy = folder ^ "/.grimoire-git" in
      let beside = { context with git_dir = Some legacy } in
      Schema.prepare_root beside;
      ignore (Sample.inscribe beside "one" (Sample.skill "one"));
      let commits = History.commits legacy in
      Hunt.Unit.check "beside" (Files.exists (legacy ^ "/HEAD") && not (Files.exists (context.root ^ "/.grimoire-git")));
      let other = { Git.root = folder ^ "/other"; git_dir = None } in
      write other "general/two/SKILL.md" (Sample.skill "two");
      Hunt.Unit.check "not of the other" (not (Files.exists (Git_dir.of_context other)));
      let own = Git_dir.of_context context in
      Hunt.Unit.check "moved" (own = context.root ^ "/.grimoire-git" && Files.exists (own ^ "/HEAD"));
      Hunt.Unit.check "with its commits" (commits <> [] && History.commits own = commits);
      eq "who names the old one gets the new one" own (Git_dir.of_context beside))

(* {1 Notes} *)

let%test_unit "similar notes of several sources are a cluster [budget 5s: a commit]" =
  Sample.with_root (fun context ->
      Sample.with_db (fun db ->
          let drop source content = Notes.drop db ~now:(Clock.now ()) ~source content in
          let ids = List.map (fun (source, text) -> drop source text)
              [ ("a", "Rotate the signing keys every month"); ("b", "rotate the signing keys each month"); ("a", "Rotate all signing keys every month"); ("a", "Lunch was good") ] in
          let first = Health.readiness db in
          Hunt.Unit.check "never ran" (first.ready && first.reason = "no_prior_run");
          (match Clusters.find db ~threshold:0.3 with
          | [ cluster ] -> Hunt.Unit.check "cluster" (cluster.notes = List.take 3 ids && cluster.sources = 2 && List.hd cluster.terms = "signing keys")
          | _ -> Hunt.Unit.fail "one cluster");
          ignore (Catalogue.run context db (Catalogue.defaults (Clock.now ())));
          let idle = Health.readiness db in
          Hunt.Unit.check "idle" (idle.reason = "idle" && not idle.ready);
          ignore (Drafts.submit db ~now:(Clock.now ()) ~title:"t" ~rationale:"r" ~notes:(Json.list Json.int (List.take 1 ids)) ~chapter:"general");
          Hunt.Unit.check "drafted" (Clusters.find db ~threshold:0.3 = [])))

let%prop "the best few are the first of all" =
  forall ~print:Print.(pair int (list int)) Gen.(pair (int_range (-3) 40) (list nat_small)) (fun (limit, list) ->
      let by_tens a b = compare (a / 10) (b / 10) in
      Slice.best limit by_tens list = Slice.first limit (List.stable_sort by_tens list))
