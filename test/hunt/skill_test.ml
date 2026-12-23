(* SKILL.md: what is written reads back, and anything at all is read or refused. *)

open Grimoire_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let forall = Hunt.Prop.forall

let gen_line =
  Gen.(
    map (String.concat "")
      (list_size (int_range 1 6)
         (oneof_list [ "word"; " "; ":"; "#"; "'"; "\""; "\\"; "-"; "---"; "é"; "日本"; ">"; "|"; "["; "{"; "true"; "42"; "null"; "@"; "%"; "~" ])))

let gen_front =
  Gen.(
    (* Values are printed without quotes, so one that YAML reads differently does not come back. *)
    let gen_line = map (fun line -> "a" ^ Text.trim_end line) gen_line in
    let some = option ~ratio:0.4 gen_line in
    map3
      (fun (name, description) (license, compatibility, allowed_tools) disable_model_invocation : Skill_md.frontmatter ->
        { name; description; license; compatibility; allowed_tools; disable_model_invocation; metadata = None })
      (pair (oneof_list [ "a"; "release-check"; "42"; "true" ]) gen_line)
      (triple some some some) (option bool))

let print_front (front : Skill_md.frontmatter) = Skill_md.print front ""

let%prop "what is printed reads back" =
  forall ~count:3000 ~print:Print.(pair print_front string) Gen.(pair gen_front gen_line) (fun (front, body) ->
      match Skill_md.parse (Skill_md.print front body) with
      | Ok read -> read.frontmatter = front && Text.trim read.body = Text.trim body
      | Error _ -> false)

let gen_text =
  Gen.(
    map (String.concat "\n")
      (list_size (int_range 0 12)
         (oneof_weighted
            [
              (3, return "---"); (2, gen_line); (1, string);
              ( 5,
                map3 (fun indent key value -> indent ^ key ^ ": " ^ value) (oneof_list [ ""; ""; "  "; "\t" ])
                  (oneof_list [ "name"; "description"; "metadata"; "license"; "a"; "__proto__"; "\"name\""; "allowed-tools" ])
                  (oneof [ gen_line; oneof_list [ ""; ">"; "|"; ">-"; "|+"; "'"; "\""; "\"\\u12\"" ] ]) );
            ])))

let%prop "any text is a skill or has an error [budget 2s: 5,000 texts]" =
  forall ~count:5000 ~print:Print.string gen_text (fun text ->
      let text = Unicode.well_formed ("---\n" ^ text) in
      let errors strict = List.length (Skill_md.validate ~strict text).errors in
      (match Skill_md.parse text with Ok _ -> true | Error message -> message <> "" && errors false > 0)
      && errors true >= errors false)

(* {1 Similar descriptions} *)

(** All pieces of three units, as a set. *)
let plain_similarity a b =
  let pieces text =
    let units = Array.to_list (Text.units (Text.trim (Text.lowercase text))) in
    let rec cut = function a :: (b :: c :: _ as rest) -> [ a; b; c ] :: cut rest | _ -> [] in
    match cut units with [] when units <> [] -> [ units ] | pieces -> List.sort_uniq compare pieces
  in
  let a = pieces a and b = pieces b in
  let shared = List.length (List.filter (fun piece -> List.mem piece b) a) in
  let all = List.length a + List.length b - shared in
  if all = 0 then 1. else float shared /. float all

let gen_description = Gen.(map (String.concat " ") (list_size (int_range 0 5) (oneof_list [ "deploy"; "Deploys"; "check"; "Müller"; "a"; "🙂"; "İ"; "日本" ])))

let%prop "similarity is the share of common pieces" =
  Hunt.Prop.agree ~count:1000 ~print:Print.(pair string string) ~show:string_of_float Gen.(pair gen_description gen_description)
    (fun (a, b) -> plain_similarity a b)
    (fun (a, b) -> Trigrams.(similarity (of_text a) (of_text b)))
