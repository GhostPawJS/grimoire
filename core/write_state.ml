(** Tells edits made with the tools from edits made to the file directly. *)

let path dir spell = Paths.join dir ("grimoire-writes/" ^ Blob.hash spell)

let record dir spell content =
  Files.make_directories (Paths.join dir "grimoire-writes");
  Files.write_text (path dir spell) (Blob.hash content)

(** The SKILL.md of spells as last committed. *)
let committed dir spells =
  let names = List.map (fun spell -> "HEAD:" ^ Spell.file spell ^ "\n") spells in
  match Git_objects.read dir names with
  | contents -> contents
  | exception error when Fault.is_own error -> List.map (fun _ -> None) spells

(** The spells whose SKILL.md was changed since a tool wrote it. *)
let direct_edits (context : Git.context) spells =
  let dir = Git_dir.of_context context in
  let look spell =
    let file = Spell.file (Paths.join context.root spell) in
    if not (Files.exists file) then `No
    else
      let content = Files.read_text file in
      match Files.read_text (path dir spell) with
      | known -> if known <> Blob.hash content then `Yes else `No
      | exception error when Fault.is_own error -> `Unknown content
  in
  let looked = List.map (fun spell -> (spell, look spell)) spells in
  let unknown = List.filter_map (function spell, `Unknown content -> Some (spell, content) | _ -> None) looked in
  let compared = Tbl.create () in
  if unknown <> [] then
    List.iter2
      (fun (spell, content) committed ->
        let is_same = match committed with Some text -> Text.trim text = Text.trim content | None -> false in
        Tbl.set compared spell (not is_same))
      unknown
      (List.map (Option.map Blob.text) (committed dir (List.map fst unknown)));
  List.filter_map
    (fun (spell, state) ->
      match state with
      | `Yes -> Some spell
      | `Unknown _ when Tbl.find compared spell = Some true -> Some spell
      | `No | `Unknown _ -> None)
    looked
