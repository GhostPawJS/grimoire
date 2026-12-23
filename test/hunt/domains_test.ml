(* An OCaml program may use the library from several domains, each with its own connection and root. *)

open Grimoire_engine

let together count work =
  List.init count (fun index -> Domain.spawn (fun () -> work index)) |> List.map Domain.join

let%test "domains compare descriptions alike from the start [budget 2s: six of them start]" =
  let text index = String.concat " " (List.init 50 (fun word -> "Wörter " ^ string_of_int (word * index))) in
  let all () = List.init 20 (fun index -> Trigrams.(similarity (of_text (text index)) (of_text (text (index + 1))))) in
  match together 6 (fun _ -> all ()) with first :: rest -> List.for_all (( = ) first) rest | [] -> false

let%test "every domain has its own database and root [budget 60s: 5 roots, 20 commits]" =
  together 5 (fun index ->
      Sample.with_root (fun context ->
          Sample.with_db (fun db ->
              let names = List.init 4 (fun at -> Printf.sprintf "spell-%d-%d" index at) in
              List.iter (fun name -> ignore (Sample.inscribe ~db context name (Sample.skill name))) names;
              let ranks = History.ranks (Git_dir.of_context context) in
              List.for_all (fun name -> History.rank ranks ("general/" ^ name) = 1) names
              && List.length (Spell.discover context.root) = 4
              && List.length (Events.since db 0.) >= 4)))
  |> List.for_all Fun.id
