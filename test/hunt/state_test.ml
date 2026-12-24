(* Notes and events, against plain lists of them; and the connection, used as no one should. *)

open Grimoire_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

(* {1 Notes} *)

type domain = string

let gen_domain = Gen.oneof_list [ "ops"; "Ops"; "" ]

type call =
  | Drop of string * domain option * int
  | Distill of int
  | Expire of int
  | Keep of int
  | Undone of call list  (** in a transaction that fails *)

let gen_call =
  Gen.(
    let time = int_range 0 5 in
    let plain =
      [
        (6, map3 (fun content domain time -> Drop (content, domain, time)) (oneof_list [ "a"; "b  c"; " d\n"; "é" ]) (option gen_domain) time);
        (3, map (fun id -> Distill id) (int_range 0 12)); (1, map (fun time -> Expire time) time); (1, map (fun count -> Keep count) (int_range (-1) 4));
      ]
    in
    oneof_weighted ((1, map (fun calls -> Undone calls) (list_size (int_range 1 4) (oneof_weighted plain))) :: plain))

let rec show_call = function
  | Drop (content, domain, time) -> Printf.sprintf "drop %S %s at %d" content (Option.value domain ~default:"-") time
  | Distill id -> Printf.sprintf "distill %d" id
  | Expire time -> Printf.sprintf "expire %d" time
  | Keep count -> Printf.sprintf "keep %d" count
  | Undone calls -> "undone (" ^ String.concat "; " (List.map show_call calls) ^ ")"

let squeezed text = String.concat " " (List.filter (( <> ) "") (String.split_on_char ' ' (String.map (function '\n' -> ' ' | c -> c) text)))

let apply (notes : Notes.t list) = function
  | Drop (content, domain, time) ->
      notes
      @ [
          {
            id = List.length notes + 1; source = "hunt"; source_id = None; content = squeezed content; domain; status = "pending";
            distilled_by = None; created = float time;
          };
        ]
  | Distill id -> List.map (fun (note : Notes.t) -> if note.id = id && note.status = "pending" then { note with status = "distilled"; distilled_by = Some "a/x" } else note) notes
  | Expire time -> List.map (fun (note : Notes.t) -> if note.status = "pending" && note.created < float time then { note with status = "expired" } else note) notes
  | Keep count ->
      let latest = List.stable_sort (fun (a : Notes.t) (b : Notes.t) -> compare b.created a.created) (List.filter (fun (note : Notes.t) -> note.status = "pending") notes) in
      let kept = if count < 0 then latest else List.take (min count (List.length latest)) latest in
      List.map (fun (note : Notes.t) -> if note.status = "pending" && not (List.memq note kept) then { note with status = "expired" } else note) notes
  | Undone _ -> notes

let rec run db = function
  | Drop (content, domain, time) -> ignore (Notes.drop db ?domain ~now:(float time) ~source:"hunt" content)
  | Distill id -> ( try Notes.distill db (float id) "a/x" with Fault.Grimoire (Not_found, _) -> ())
  | Expire time -> ignore (Notes.expire_before db (float time))
  | Keep count -> ignore (Notes.keep_latest db (float count))
  | Undone calls -> (
      try
        Db.transaction db (fun () ->
            List.iter (run db) calls;
            raise Exit)
      with Exit -> ())

(* Which of two notes of the same moment is kept is up to the database, so each gets its own. *)
let apart = List.mapi (fun index -> function Drop (content, domain, time) -> Drop (content, domain, (100 * time) + index) | Expire time -> Expire (100 * time) | call -> call)

let%prop "notes are the list that the calls describe [budget 5s: 500 databases]" =
  Hunt.Prop.forall ~count:500 ~print:(Print.list show_call) Gen.(list_size (int_range 0 15) gen_call) (fun calls ->
      Sample.with_db (fun db ->
          let calls = apart calls in
          List.iter (run db) calls;
          let notes = List.fold_left apply [] calls in
          let of_status status = List.filter (fun (note : Notes.t) -> note.status = status) notes in
          let all = Notes.list ~limit:(-1.) db in
          let count status = List.length (List.filter (fun (note : Notes.t) -> note.status = status) all) in
          let domains = [ "ops"; "Ops"; "" ] in
          List.rev all = notes
          && count "pending" = List.length (of_status "pending")
          && Notes.count_pending db = count "pending"
          && Notes.list ~limit:2. ~offset:1. db = List.take (max 0 (min 2 (List.length all - 1))) (List.drop (min 1 (List.length all)) all)
          && List.for_all (fun domain -> Notes.pending ~domain db = List.filter (fun (n : Notes.t) -> n.status = "pending" && n.domain = Some domain) all) domains
          && List.fold_left (fun sum (count : Notes.count) -> sum + count.count) 0 (Notes.counts db) = List.length notes))

(* {1 Resonance} *)

let%prop "resonance weighs the reads since the last seal [budget 5s: 500 databases]" =
  Hunt.Prop.forall ~count:500 ~print:Print.(list (pair bool int)) Gen.(list_size (int_range 0 12) (pair bool (int_range 0 30)))
    (fun events ->
      Sample.with_db (fun db ->
          let time days = Sample.start +. (float days *. Sample.day) in
          List.iter (fun (is_read, days) -> ignore (Events.log db ~now:(time days) "a/x" (if is_read then Read else Seal))) events;
          let last_seal = List.fold_left (fun last (is_read, days) -> if is_read then last else Some days) None events in
          let reads = List.filter (fun (is_read, days) -> is_read && match last_seal with Some seal -> days > seal | None -> true) events in
          let now = time 31 in
          let weight = List.fold_left (fun sum (_, days) -> sum +. exp (-.(now -. time days) /. Sample.day /. 14.)) 0. reads in
          let found = Events.resonance db ~half_life:14. ~now "a/x" in
          found.reads = List.length reads && Float.abs (found.weight -. weight) < 1e-9 && found.last_seal = Option.map time last_seal))

(* {1 The connection} *)

let count db sql = Option.get (Db.one db ("SELECT " ^ sql ^ " AS n") [] (fun row -> Db.int row 0))

let%test_unit "a closed connection refuses everything" =
  let db = Db.open_write Opening.memory in
  Db.close db;
  let is_closed name run = Hunt.Unit.check name (Sample.refused run = "database is not open") in
  is_closed "close" (fun () -> Db.close db);
  is_closed "exec" (fun () -> Db.exec db "SELECT 1");
  is_closed "check" (fun () -> Db.check db "SELECT 1");
  is_closed "run" (fun () -> Db.run db "SELECT 1" []);
  is_closed "transaction" (fun () -> Db.transaction db ignore);
  is_closed "notes" (fun () -> ignore (Notes.list db))

let%test_unit "a connection cannot be closed while its rows are read, and a query may run inside itself" =
  Sample.with_db (fun db ->
      List.iter (fun content -> ignore (Notes.drop db ~now:0. ~source:"hunt" content)) [ "a"; "b"; "c" ];
      let sql = "SELECT id FROM spell_notes ORDER BY id" in
      Hunt.Unit.check "refused" (Sample.refused (fun () -> Db.iter db sql [] (fun _ -> Db.close db)) = "database is in use");
      let ids () = Db.all db sql [] (fun row -> Db.int row 0) in
      Hunt.Unit.check "nested" (Db.all db sql [] (fun row -> (Db.int row 0, ids ())) = List.map (fun id -> (id, [ 1; 2; 3 ])) [ 1; 2; 3 ]))

let%test "integers beyond OCaml's saturate" =
  Sample.with_db (fun db -> count db "9223372036854775807" = max_int && count db "-9223372036854775807" = min_int)

let%test_unit "queries use the indexes made for them" =
  Sample.with_db (fun db ->
      let uses index sql =
        let plan = String.concat "; " (Db.all db ("EXPLAIN QUERY PLAN " ^ sql) [] (fun row -> Db.text row 3)) in
        Hunt.Unit.check plan (Text.contains plan index)
      in
      uses "idx_events_spell" "SELECT ts FROM spell_events WHERE spell = ? AND event = 'read' AND ts > ? ORDER BY id";
      uses "COVERING INDEX idx_events_spell" "SELECT DISTINCT spell FROM spell_events";
      uses "COVERING INDEX idx_notes_status" "SELECT COUNT(*) as count FROM spell_notes WHERE status = 'pending'")

let%test_unit "an integer that Node.js could not read is an error, a real number is not" =
  Sample.with_db (fun db ->
      Db.exec db "CREATE TABLE sizes(whole INTEGER, real REAL)";
      Db.run db "INSERT INTO sizes VALUES (?, ?)" [ Db.of_real 1e16; Db.of_real 1e16 ];
      let read name = Db.one db ("SELECT " ^ name ^ " FROM sizes") [] (fun row -> Db.real row (Db.col 0 name)) in
      let message = Sample.refused (fun () -> read "whole") in
      Hunt.Unit.check message (message = "Value is too large to be represented as a JavaScript number: 10000000000000000");
      Hunt.Unit.check "real" (read "real" = Some 1e16))

let%test_unit "after SQLite has ended a transaction, nothing more is stored" =
  Sample.with_db (fun db ->
      (* A full disk, for one, ends all of it at once. The trigger does the same. *)
      Db.exec db
        "CREATE TABLE items(x); CREATE TRIGGER full BEFORE INSERT ON items WHEN NEW.x = 2 BEGIN SELECT RAISE(ROLLBACK, 'disk is full'); END";
      let alone x = Db.run db (Printf.sprintf "INSERT INTO items VALUES (%d)" x) [] in
      let nested x = Db.transaction db (fun () -> alone x) in
      List.iter
        (fun (name, store) ->
          let store x = ignore (Sample.refused (fun () -> store x)) in
          Hunt.Unit.check (name ^ " refused") (Sample.refused (fun () -> Db.transaction db (fun () -> List.iter store [ 1; 2; 3 ])) <> "");
          Hunt.Unit.check name (count db "(SELECT COUNT(*) FROM items)" = 0))
        [ ("alone", alone); ("nested", nested) ])

exception Timeout

(* A signal handler that raises while the rollback of [failure] runs. *)
let%test_unit "a timeout during a rollback comes out, and the rollback is done" =
  List.iter
    (fun (depth, failure) ->
      let is_open = ref false and left = ref 2 in
      let exec sql =
        if Text.starts_with sql "ROLLBACK" && !left > 0 then (decr left; raise Timeout);
        is_open := Text.starts_with sql "BEGIN" || Text.starts_with sql "SAVEPOINT"
      in
      let attempt () =
        is_open := depth > 0;
        Nesting.attempt ~exec ~is_idle:(fun () -> not !is_open) ~is_patient:false ~depth ~set_depth:ignore (fun () -> raise failure)
      in
      Hunt.Unit.check "the timeout" (match attempt () with _ -> false | exception Timeout -> true | exception _ -> false);
      Hunt.Unit.check "rolled back" (not !is_open);
      Hunt.Unit.check "else the failure" (match attempt () with _ -> false | exception error -> error == failure))
    [ (0, Fault.Other "x"); (1, Fault.Other "x") ]
