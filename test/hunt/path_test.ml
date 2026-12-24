(* Paths and names: no way leads out of a root. *)

open Grimoire_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let forall = Hunt.Prop.forall
let agree = Hunt.Prop.agree

let gen_path =
  Gen.(
    map2 (fun start parts -> start ^ String.concat "/" parts) (oneof_list [ ""; "/"; "//"; "./" ])
      (list_size (int_range 0 7) (oneof_list_weighted [ (4, "a"); (4, "b"); (3, ".."); (2, "."); (2, ""); (1, "..."); (1, "ä b") ])))

(** A path as POSIX reads it when there are no links. *)
let plain_normalize path =
  let is_absolute = String.starts_with ~prefix:"/" path in
  let step found part =
    match (part, found) with
    | ("" | "."), _ -> found
    | "..", last :: rest when last <> ".." -> rest
    | "..", _ -> if is_absolute then found else ".." :: found
    | part, _ -> part :: found
  in
  let parts = List.rev (List.fold_left step [] (String.split_on_char '/' path)) in
  let is_open = path <> "" && path.[String.length path - 1] = '/' in
  match (is_absolute, parts) with
  | true, [] -> "/"
  | false, [] -> if is_open then "./" else "."
  | _ -> (if is_absolute then "/" else "") ^ String.concat "/" parts ^ if is_open then "/" else ""

let%prop "normalizing is walking" = agree ~count:2000 ~print:Print.string ~show:Fun.id gen_path plain_normalize (Paths.join "")

let%prop "a relative path leads from one place to the other" =
  forall ~count:300 ~print:Print.(pair string string) Gen.(pair gen_path gen_path) (fun (a, b) ->
      let a = Paths.absolute a in
      Paths.resolve a (Paths.relative a b) = Paths.absolute b)

let%prop "folder and name make the path" =
  forall ~count:1000 ~print:Print.string gen_path (fun path ->
      let path = Paths.absolute path in
      path = "/" || Paths.join (Paths.dirname path) (Paths.basename path) = path)

(* {1 Names} *)

let gen_name =
  Gen.(
    oneof
      [
        string; string_size ~gen:(oneof_list [ 'a'; 'z'; '0'; '-'; 'A'; '.'; '_' ]) (int_range 0 8);
        map (fun size -> String.make size 'a') (int_range 60 130); oneof_list [ "é"; "a\n"; "a/b"; "."; ".."; "-a"; "a\000" ];
      ])

let is_low c = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')

let%prop "a strict name is words and single hyphens" =
  agree ~count:3000 ~print:Print.string ~show:string_of_bool gen_name
    (fun name -> List.for_all (fun word -> word <> "" && String.for_all is_low word) (String.split_on_char '-' name))
    Safe_path.is_segment

let%prop "an old name is letters, digits, dots and lines, and starts with a letter or digit" =
  agree ~count:3000 ~print:Print.string ~show:string_of_bool gen_name
    (fun name ->
      let is_plain c = is_low c || (c >= 'A' && c <= 'Z') in
      name <> "" && String.length name <= 128 && is_plain name.[0]
      && String.for_all (fun c -> is_plain c || c = '.' || c = '_' || c = '-') name)
    Safe_path.is_legacy_segment

(* {1 Links} *)

type place = Folder of string | File of string | Link of string * string

(* No target reaches beyond the folders that [Sample.with_folder] made. *)
let gen_places =
  Gen.(
    let path = map (String.concat "/") (list_size (int_range 1 3) (oneof_list [ "a"; "b"; "c" ])) in
    list_size (int_range 0 8)
      (oneof
         [
           map (fun path -> Folder path) path; map (fun path -> File path) path;
           map2 (fun path target -> Link (path, target)) path
             (oneof_list [ "../outside"; "../../outside"; "."; ".."; "a"; "b/c"; "nowhere"; "a/../../outside" ]);
         ]))

let build folder places =
  let attempt run = try run () with Fault.System _ -> () in
  List.iter
    (function
      | Folder path -> attempt (fun () -> Files.make_directories (folder ^ "/" ^ path))
      | File path -> attempt (fun () -> ignore (Files.create_new (folder ^ "/" ^ path) "x"))
      | Link (path, target) -> attempt (fun () -> Files.make_link target (folder ^ "/" ^ path)))
    places

let show_place = function Folder path -> path ^ "/" | File path -> path | Link (path, target) -> path ^ " -> " ^ target

let%prop "an accepted path leads where it says, inside the root [budget 30s: 1,000 folders]" =
  forall ~count:1000 ~print:Print.(pair (list show_place) string) Gen.(pair gen_places gen_path)
    (fun (places, path) ->
      Sample.with_folder (fun folder ->
          let root = folder ^ "/root" in
          Files.make_directories root;
          Files.make_directories (folder ^ "/outside");
          build root places;
          match Safe_path.inside root path with
          | exception (Fault.Grimoire (Validation, _) | Fault.System _) -> true
          | target ->
              (target = root || Text.starts_with target (root ^ "/"))
              && ((not (Files.exists target)) || Files.real_path target = target)))

let%prop "removing a folder never follows a link [budget 30s: 300 folders]" =
  forall ~count:300 ~print:(Print.list show_place) gen_places (fun places ->
      Sample.with_folder (fun folder ->
          Files.make_directories (folder ^ "/root");
          Files.make_directories (folder ^ "/outside");
          Files.write_text (folder ^ "/outside/kept") "x";
          build (folder ^ "/root") places;
          let before = Sample.tree (folder ^ "/outside") in
          Files.remove (folder ^ "/root");
          Files.kind (folder ^ "/root") = Missing && Sample.tree (folder ^ "/outside") = before))

let%prop "nothing behind a link is adopted [budget 60s: 60 folders, each committed]" =
  forall ~count:60 ~print:(Print.list show_place) gen_places (fun places ->
      Sample.with_root (fun context ->
          let folder = Paths.dirname context.root in
          let source = folder ^ "/source/found" in
          Files.make_directories source;
          Files.make_directories (folder ^ "/outside");
          List.iter (fun name -> Files.write_text (folder ^ "/outside/" ^ name) "secret") [ "a"; "b"; "SKILL.md" ];
          Files.write_text (source ^ "/SKILL.md") (Sample.skill "found");
          build source places;
          (* Some of the places are themselves behind a link. *)
          let before = Sample.tree (folder ^ "/outside") in
          (match Http.run (Scouting.scout context (folder ^ "/source")) with
          | _ -> ()
          | exception (Fault.Grimoire _ | Fault.Other _) -> ());
          let adopted = Sample.tree (context.root ^ "/general") in
          Hunt.Unit.check "outside is whole" (Sample.tree (folder ^ "/outside") = before);
          not (List.exists (fun (_, content) -> Text.contains content "secret" || Text.starts_with content "->") adopted)))
