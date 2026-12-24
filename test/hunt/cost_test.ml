(* Work must grow with the data at most as fast as the task does. *)

open Hunt.Unit
open Grimoire_engine

(* A busy machine slows most runs, slow code slows all. *)
let fastest work = List.fold_left min infinity (List.init 5 (fun _ -> median_ms ~runs:1 work))

(** Eight times the data may take [limit] times as long, where quadratic work would take 64 times.
    Another program can disturb a measurement but not several, so a bad one is repeated. *)
let rec is_linear ?(limit = 20.) ?(attempts = 4) name small large =
  let before = Float.max 0.05 (fastest small) and after = fastest large in
  if after > limit *. before then
    if attempts > 1 then is_linear ~limit ~attempts:(attempts - 1) name small large
    else fail (Printf.sprintf "%s: %.2f ms, then %.2f ms" name before after)

let grows ?limit name make work =
  let small = make 1000 and large = make 8000 in
  is_linear ?limit name (fun () -> work small) (fun () -> work large)

let words count = String.concat " " (List.init count (fun i -> "Müller-" ^ string_of_int i))

let%test_unit "text work is linear [budget 10s: a megabyte]" =
  let make count = words (10 * count) in
  let front text = "---\nname: x\ndescription: " ^ text ^ "\n---\n" ^ Text.replace_all text " " "\n" in
  List.iter
    (fun (name, work) -> grows ~limit:24. name make work)
    [
      ("lowercase", fun text -> ignore (Text.lowercase text)); ("replace", fun text -> ignore (Text.replace_all text "e" "ee"));
      ("JSON", fun text -> ignore (Json.parse (Json.print (Json.text text)))); ("trigrams", fun text -> ignore (Trigrams.of_text text));
      ("skill", fun text -> ignore (Skill_md.validate ~strict:true (front text)));
    ]

let%test_unit "front matter of many lines is read in linear time [budget 10s: 80,000 lines]" =
  let lines each count = "---\nname: x\n" ^ String.concat "\n" (List.init (10 * count) each) ^ "\n---\nbody" in
  List.iter
    (fun (name, each) -> grows ~limit:24. name (lines each) (fun text -> ignore (Skill_md.parse text)))
    [
      ("fields", fun i -> Printf.sprintf "key%d: value" i); ("metadata", fun i -> if i = 0 then "metadata:" else Printf.sprintf "  key%d: value" i);
      ("block", fun i -> if i = 0 then "description: >" else "  a line"); ("continued", fun i -> if i = 0 then "description: a" else "  a line");
      ("blank", fun _ -> "");
    ]

let commit index : History_log.commit =
  let spell = Printf.sprintf "chapter-%d/spell-%d" (index mod 20) (index mod 500) in
  let change status first second : History_log.change = { status; first; second } in
  if index mod 10 = 0 then
    let target = spell ^ "-moved" in
    { hash = string_of_int index; date = ""; subject = Printf.sprintf "move %s -> %s" spell target; body = ""; changes = [ change "R100" (spell ^ "/SKILL.md") (Some (target ^ "/SKILL.md")) ] }
  else { hash = string_of_int index; date = ""; subject = "seal"; body = ""; changes = [ change "M" (spell ^ "/SKILL.md") None ] }

let%test_unit "ranks are counted in linear time [budget 10s: 80,000 commits]" =
  grows "ranks" (fun count -> List.init (10 * count) commit) (fun commits -> ignore (History.count commits))

let%test_unit "an index of the working tree is read in linear time [budget 10s: 80,000 files]" =
  let entry index =
    let name = Printf.sprintf "chapter/spell-%06d/SKILL.md" index in
    let size = 62 + String.length name in
    let head = Bytes.make 62 '\000' in
    Bytes.to_string head ^ name ^ String.make (8 - (size mod 8)) '\000'
  in
  let make count =
    let count = 10 * count in
    let number = Bytes.create 4 in
    Bytes.set_int32_be number 0 (Int32.of_int count);
    "DIRC\000\000\000\002" ^ Bytes.to_string number ^ String.concat "" (List.init count entry) ^ String.make 20 '\000'
  in
  check "all are read" (match Git_index.parse (make 100) with Some names -> List.length names = 1000 | None -> false);
  grows "index" make (fun index -> ignore (Git_index.parse index))

let%test_unit "an archive of many files is listed in linear time [budget 10s: 8,000 files]" =
  let make count = Archives.(tar (List.init count (fun index -> { name = Printf.sprintf "top/%d" index; body = File "x" }))) in
  grows "archive" make (fun archive -> ignore (Tar.entries archive))

(** Spells as if they had been read from the disk. *)
let index count : Spell_index.entry list =
  List.init count (fun at : Spell_index.entry ->
      let path = Printf.sprintf "chapter-%d/spell-%d" (at mod 20) at in
      { place = Spell.place path; rank = at mod 40; description = Printf.sprintf "Deploys service %d to berlin" at; body = words 20 })

let%test_unit "searching spells is linear [budget 20s: 8,000 spells]" =
  grows "search" index (fun entries -> ignore (Spell_index.search entries "deploy service berlin 7"))

let%test_unit "notes are listed, counted and expired in linear time [budget 20s: 88,000 notes]" =
  let make count =
    let db = Db.open_write Opening.memory in
    Schema.ensure db;
    Db.transaction db (fun () ->
        for i = 1 to 10 * count do
          ignore (Notes.drop db ~domain:(string_of_int (i mod 7)) ~now:(float i) ~source:"hunt" "Check the build before release")
        done);
    db
  in
  grows "notes" make (fun db -> ignore (Notes.pending db));
  grows "counts" make (fun db -> ignore (Notes.counts db));
  grows "expire" make (fun db -> ignore (Notes.keep_latest db 1e9))

let%test_unit "resonance of all spells is linear [budget 20s: 88,000 events]" =
  let make count =
    let db = Db.open_write Opening.memory in
    Schema.ensure db;
    Db.transaction db (fun () ->
        for i = 1 to 10 * count do
          ignore (Events.log db ~now:(float i) (Printf.sprintf "a/spell-%d" (i mod (count / 10))) (if i mod 50 = 0 then Seal else Read))
        done);
    db
  in
  grows "resonance" make (fun db -> ignore (Events.all_resonance db ~half_life:14. ~now:1e9))
