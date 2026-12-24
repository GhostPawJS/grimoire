(* Downloaded archives: honest ones come out as they went in, hostile ones never reach outside. *)

open Grimoire_engine
open Archives
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let forall = Hunt.Prop.forall
let secret = "nobody may see this"

(** Unpacks into a folder next to files that have to stay as they are. *)
let beside_secrets unpack =
  Sample.with_folder (fun folder ->
      Files.make_directories (folder ^ "/inside");
      Files.make_directories (folder ^ "/outside/deep");
      Files.write_text (folder ^ "/outside/secret") secret;
      let outside () = (Files.entries folder, Sample.tree (folder ^ "/outside")) in
      let before = outside () in
      let error =
        match unpack (folder ^ "/inside") with
        | () -> None
        | exception ((Fault.Other _ | Fault.Grimoire _ | Fault.System _) as error) -> Some (Fault.message error)
      in
      Hunt.Unit.check "outside nothing changed" (outside () = before);
      let inside = Sample.tree (folder ^ "/inside") in
      Hunt.Unit.check "the secret did not get in"
        (not (List.exists (fun (_, content) -> Text.contains content secret) inside));
      (error, inside))

(* {1 Honest archives} *)

let gen_word = Gen.oneof_list [ "a"; "b"; "SKILL.md"; "scripts"; "run me.sh"; "Müller"; "日本"; "-f"; "x\ny"; "..."; ".hidden"; String.make 90 'l' ]
let gen_content = Gen.(oneof_weighted [ (6, string); (1, map (String.make 3000) char); (1, return ""); (1, return (String.make 512 '\000')) ])

let gen_honest =
  Gen.(
    list_size (int_range 0 12)
      (map3
         (fun parts content is_program ->
           { name = "top/" ^ String.concat "/" parts; body = (if is_program then Program content else File content) })
         (list_size (int_range 1 4) gen_word)
         gen_content bool))

let gen_style = Gen.oneof_list [ Ustar; Pax; Gnu ]
let print_items items = String.concat "; " (List.map (fun item -> Printf.sprintf "%S" item.name) items)

(* Later files replace earlier ones; one that would need a folder where a file is, or the reverse, is left out. *)
let without_clashes items =
  let is_below a b = String.starts_with ~prefix:(a ^ "/") b in
  List.fold_left
    (fun kept item ->
      if List.exists (fun other -> is_below other.name item.name || is_below item.name other.name) kept then kept
      else item :: List.filter (fun other -> other.name <> item.name) kept)
    [] items
  |> List.rev

let expected items =
  let rec folders path =
    match Paths.dirname path with "." -> [] | folder -> ((folder ^ "/", "") : string * string) :: folders folder
  in
  List.concat_map
    (fun { name; body } ->
      let path = String.sub name 4 (String.length name - 4) in
      match body with
      | File content -> (path, "- " ^ content) :: folders path
      | Program content -> (path, "x " ^ content) :: folders path
      | _ -> [])
    items
  |> List.sort_uniq compare

let%prop "an honest archive comes out as it went in [budget 20s: 300 archives on the disk]" =
  forall ~count:300 ~print:Print.(pair print_items (fun _ -> "")) Gen.(pair (map without_clashes gen_honest) gen_style)
    (fun (items, style) ->
      beside_secrets (Tar.unpack (gzip (tar ~style items))) = (None, expected items))

let%prop "the archives of tar(1) come out as tar(1) unpacks them [budget 30s: 40 archives, four programs each]" =
  forall ~count:40 ~print:print_items (Gen.map without_clashes gen_honest) (fun items ->
      (* That of macOS spells some names anew. *)
      let items = List.filter (fun item -> String.for_all (fun c -> c < '\128') item.name) items in
      Sample.with_folder (fun folder ->
          List.iter
            (fun { name; body } ->
              let path = folder ^ "/" ^ name in
              Files.make_directories (Paths.dirname path);
              match body with
              | Program content -> Files.write_blob ~mode:0o755 path content
              | File content -> Files.write_blob path content
              | _ -> ())
            items;
          Files.make_directories (folder ^ "/top/empty");
          Files.make_link "empty" (folder ^ "/top/link");
          List.iter (fun name -> Files.make_directories (folder ^ "/" ^ name)) [ "ours"; "theirs" ];
          let packed = folder ^ "/packed.tgz" in
          ignore (Sample.shell "tar" [ "-czf"; packed; "-C"; folder; "top" ]);
          ignore (Sample.shell "tar" [ "-xzf"; packed; "--strip-components=1"; "-C"; folder ^ "/theirs" ]);
          Tar.unpack (Files.read_blob packed) (folder ^ "/ours");
          Hunt.Unit.check_eq "the same files" ~show:Print.(list (pair string string))
            ~expected:(Sample.tree (folder ^ "/theirs")) ~got:(Sample.tree (folder ^ "/ours"));
          true))

(* {1 Hostile archives} *)

let gen_path =
  Gen.(
    let part = oneof_list_weighted [ (6, "a"); (6, "b"); (4, "link"); (3, ".."); (1, "."); (1, ""); (1, "outside"); (1, "secret"); (1, "inside") ] in
    map2 (fun start parts -> start ^ String.concat "/" parts)
      (oneof_list_weighted [ (12, "top/"); (1, "../"); (1, "") ])
      (list_size (int_range 1 4) part))

let gen_target =
  Gen.(oneof [ gen_path; oneof_list [ ".."; "../.."; "../outside"; "../outside/secret"; "a"; "."; "../../outside/secret"; "link" ] ])

let gen_hostile =
  Gen.(
    list_size (int_range 1 10)
      (map2 (fun name body -> { name; body }) gen_path
         (oneof_weighted
            [
              (4, map (fun text -> File text) (string_size (int_range 0 5)));
              (2, return Folder);
              (5, map (fun target -> Soft_link target) gen_target);
              (3, map (fun target -> Hard_link target) gen_target);
              (1, map (fun kind -> Special kind) (oneof_list [ '3'; '4'; '6'; '7'; 'S'; 'z' ]));
            ])))

let print_hostile items =
  let show { name; body } =
    match body with
    | File _ | Program _ -> name
    | Folder -> name ^ "/"
    | Soft_link target -> name ^ " -> " ^ target
    | Hard_link target -> name ^ " = " ^ target
    | Special kind -> Printf.sprintf "%s (%c)" name kind
  in
  String.concat "; " (List.map show items)

let%prop "no archive reaches outside its folder [budget 60s: 1,500 archives on the disk]" =
  forall ~count:1500 ~print:print_hostile gen_hostile (fun items ->
      ignore (beside_secrets (Tar.unpack (gzip (tar items))));
      true)

let is_refused name items =
  let error, _ = beside_secrets (Tar.unpack (gzip (tar items))) in
  Hunt.Unit.check name (match error with Some error -> error <> "" | None -> false)

let%test_unit "the classic attacks are refused [budget 1s: files]" =
  let file name = { name; body = File "x" } and link name target = { name; body = Soft_link target } in
  is_refused "parent" [ file "top/../../outside/new" ];
  is_refused "parent deep inside" [ file "top/a/../../../outside/new" ];
  is_refused "file through a link" [ link "top/a" "../outside"; file "top/a/new" ];
  is_refused "folder through a link" [ link "top/a" "../outside"; { name = "top/a/b/"; body = Folder } ];
  is_refused "file through two links" [ link "top/a" ".."; link "top/b" "a/outside"; file "top/b/new" ];
  is_refused "hard link outside" [ { name = "top/a"; body = Hard_link "top/../../outside/secret" } ];
  is_refused "hard link to an absolute path" [ { name = "top/a"; body = Hard_link "/outside/secret" } ];
  is_refused "hard link through a link" [ link "top/a" "../outside"; { name = "top/b"; body = Hard_link "top/a/secret" } ];
  is_refused "hard link to a link" [ link "top/a" "../outside/secret"; { name = "top/b"; body = Hard_link "top/a" } ];
  is_refused "device" [ { name = "top/a"; body = Special '3' } ];
  is_refused "pipe" [ { name = "top/a"; body = Special '6' } ]

let%test_unit "a file replaces a link and does not follow it [budget 1s: files]" =
  let items = [ { name = "top/a"; body = Soft_link "../outside/secret" }; { name = "top/a"; body = File "new" } ] in
  Hunt.Unit.check "replaced" (beside_secrets (Tar.unpack (gzip (tar items))) = (None, [ ("a", "- new") ]))

(* {1 Damaged archives} *)

let sound =
  tar
    [
      { name = "top/SKILL.md"; body = File (String.make 700 's') };
      { name = "top/scripts/" ^ String.make 120 'n'; body = Program "echo" };
      { name = "top/link"; body = Soft_link "SKILL.md" };
    ]

let gen_damage = Gen.(list_size (int_range 1 4) (pair (int_bound (String.length sound - 1)) char))

let damage text changes =
  let bytes = Bytes.of_string text in
  List.iter (fun (at, by) -> Bytes.set bytes at by) changes;
  bytes

let%prop "a damaged archive is unpacked or refused [budget 30s: 1,000 archives]" =
  forall ~count:1000 ~print:Print.(list (pair int char)) gen_damage (fun changes ->
      ignore (beside_secrets (Tar.unpack (gzip (Bytes.to_string (damage sound changes)))));
      true)

let%prop "so is one whose headers were forged with care [budget 30s: 1,000 archives]" =
  forall ~count:1000 ~print:Print.(list (pair int char))
    Gen.(list_size (int_range 1 4) (pair (oneof [ int_bound 156; int_range 156 511 ]) (oneof [ char; oneof_list [ '0'; '7'; '/'; '.'; '\000'; '\128'; '\255' ] ])))
    (fun changes ->
      let forged = damage sound changes in
      let header = Bytes.sub forged 0 block in
      seal header;
      Bytes.blit header 0 forged 0 block;
      ignore (beside_secrets (Tar.unpack (gzip (Bytes.to_string forged))));
      true)

let%prop "extended headers are read or refused [budget 20s: 500 archives]" =
  forall ~count:500 ~print:Print.string
    Gen.(map (String.concat "") (list_size (int_range 1 6) (oneof_list [ "20 "; "9"; " "; "path="; "size="; "linkpath=../outside"; "top/x"; "\n"; "="; "99999999999999999999 "; "12 path=ab\n"; "-1 " ])))
    (fun records ->
      let archive = extension 'x' records ^ item Pax { name = "top/a"; body = File "x" } in
      ignore (beside_secrets (Tar.unpack (gzip archive)));
      true)

let%test_unit "so is one that ends within the padding of its last file" =
  let whole = tar [ { name = "a/b"; body = File "text" } ] in
  match Tar.entries (String.sub whole 0 700) with
  | _ -> Hunt.Unit.fail "it was read"
  | exception Fault.Other message -> Hunt.Unit.check message (message = "The archive is incomplete")

let%test "an archive that ends early is refused [budget 2s: files]" =
  let ends = [ 1; 100; 511; 512; 600; 1024 ] in
  List.for_all (fun size -> fst (beside_secrets (Tar.unpack (gzip (String.sub sound 0 size)))) <> None) (List.filter (fun size -> size mod 512 <> 0) ends)

(* {1 Gzip} *)

let system_gzip text =
  Sample.with_folder (fun folder ->
      Files.write_blob (folder ^ "/plain") text;
      Sample.shell "gzip" [ "-c"; folder ^ "/plain" ])

let%prop "what gzip(1) packs is unpacked [budget 20s: 60 programs]" =
  forall ~count:60 ~print:Print.(pair string string) Gen.(pair gen_content gen_content) (fun (a, b) ->
      Blob.gunzip (system_gzip a ^ system_gzip b) ~limit:1_000_000 = a ^ b)

let%prop "damaged gzip data is refused, or was only a name or a time" =
  forall ~count:3000 ~print:Print.(triple string int char) Gen.(triple gen_content nat char) (fun (text, at, by) ->
      let packed = gzip text in
      let at = at mod String.length packed in
      match Blob.gunzip (Bytes.to_string (damage packed [ (at, by) ])) ~limit:100_000 with
      | read -> read = text
      | exception Fault.Other _ -> true
      | exception Failure _ -> true)

let%test_unit "every shorter file is refused" =
  let packed = system_gzip (String.init 2000 (fun at -> Char.chr (at * at mod 251))) in
  for size = 0 to String.length packed - 1 do
    Hunt.Unit.check (string_of_int size) (Sample.refused (fun () -> Blob.gunzip (String.sub packed 0 size) ~limit:10_000) <> "")
  done

let%test_unit "a bomb does not explode [budget 2s: packs 50 MB]" =
  let packed = system_gzip (String.make 50_000_000 'x') in
  Hunt.Unit.check "refused" (Text.contains (Sample.refused (fun () -> Blob.gunzip packed ~limit:1_000_000)) "too large");
  Hunt.Unit.check "at its limit" (String.length (Blob.gunzip (gzip (String.make 1000 'x')) ~limit:1000) = 1000);
  Hunt.Unit.check "beyond its limit" (Sample.refused (fun () -> Blob.gunzip (gzip (String.make 1001 'x')) ~limit:1000) <> "")

let%prop "SHA-256 is the one of shasum(1) [budget 20s: 20 programs]" =
  forall ~count:20 ~print:Print.string Gen.(map (fun size -> String.init size (fun at -> Char.chr (at land 255))) (oneof [ int_range 50 70; int_range 110 130; int_range 0 5000 ]))
    (fun text ->
      Sample.with_folder (fun folder ->
          Files.write_blob (folder ^ "/text") text;
          let program, arguments = if Sys.file_exists "/usr/bin/sha256sum" then ("sha256sum", []) else ("shasum", [ "-a"; "256" ]) in
          String.sub (Sample.shell program (arguments @ [ folder ^ "/text" ])) 0 64 = Blob.sha256 text))
