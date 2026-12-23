(* Any sequence of writes, against a model of folders and commits made of plain lists. *)

open Grimoire_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

(* {1 Calls} *)

(* Few of everything, so that calls meet. *)
type spell = string

let spells = [ "a/x"; "a/y"; "b/x"; "b/z" ]
let gen_spell = Gen.oneof_list spells

type call =
  | Inscribe of spell * int * bool
  | Update of spell * int
  | Edit of spell * int  (** the user writes the file, which may be a new spell *)
  | Attach of spell * int  (** the user adds a script *)
  | Take_away of spell  (** the user removes the folder *)
  | Seal of spell option
  | Move of spell * spell * bool
  | Shelve of spell
  | Unshelve of spell * bool
  | Delete of spell
  | Rollback of spell * int  (** to so many commits before the last one *)
  | Forget  (** what is remembered between calls *)
  | Forget_all  (** what is kept on the disk as well *)

let gen_call =
  Gen.(
    let version = int_range 1 3 in
    oneof_weighted
      [
        (6, map3 (fun spell version force -> Inscribe (spell, version, force)) gen_spell version bool);
        (3, map2 (fun spell version -> Update (spell, version)) gen_spell version);
        (2, map2 (fun spell version -> Edit (spell, version)) gen_spell version);
        (2, map2 (fun spell version -> Attach (spell, version)) gen_spell version);
        (1, map (fun spell -> Take_away spell) gen_spell);
        (3, map (fun spell -> Seal spell) (option gen_spell));
        (3, map3 (fun a b force -> Move (a, b, force)) gen_spell gen_spell bool);
        (2, map (fun spell -> Shelve spell) gen_spell);
        (2, map2 (fun spell force -> Unshelve (spell, force)) gen_spell bool);
        (1, map (fun spell -> Delete spell) gen_spell);
        (3, map2 (fun spell back -> Rollback (spell, back)) gen_spell (int_range 0 6));
        (1, return Forget); (1, return Forget_all);
      ])

let show_call =
  let sure force = if force then "!" else "" in
  function
  | Inscribe (spell, version, force) -> Printf.sprintf "inscribe%s %s v%d" (sure force) spell version
  | Update (spell, version) -> Printf.sprintf "update %s v%d" spell version
  | Edit (spell, version) -> Printf.sprintf "edit %s v%d" spell version
  | Attach (spell, version) -> Printf.sprintf "attach %s v%d" spell version
  | Take_away spell -> "take away " ^ spell
  | Seal None -> "seal"
  | Seal (Some spell) -> "seal " ^ spell
  | Move (a, b, force) -> Printf.sprintf "move%s %s %s" (sure force) a b
  | Shelve spell -> "shelve " ^ spell
  | Unshelve (spell, force) -> Printf.sprintf "unshelve%s %s" (sure force) spell
  | Delete spell -> "delete " ^ spell
  | Rollback (spell, back) -> Printf.sprintf "rollback %s %d" spell back
  | Forget -> "forget"
  | Forget_all -> "forget all"

(* {1 The model} *)

module Paths_map = Map.Make (String)

(** Contents by path, spells and shelved ones alike. *)
type files = string Paths_map.t

type commit = { files : files; moved : (spell * spell) option }

type state = {
  disk : files;
  commits : commit list;  (** newest first *)
  ranks : (spell * int) list option;  (** none once renames that Git guesses could matter *)
}

exception Refused of state

let folder path = path ^ "/"
let is_in path file = String.starts_with ~prefix:(folder path) file
let below path files = Paths_map.filter (fun file _ -> is_in path file) files
let without path files = Paths_map.filter (fun file _ -> not (is_in path file)) files
let has path files = not (Paths_map.is_empty (below path files))
let put files more = Paths_map.union (fun _ _ added -> Some added) files more
let head state = (List.hd state.commits).files
let shelf spell = ".shelved/" ^ spell

(** The files of one folder under another. *)
let carried source target files =
  let size = String.length source in
  Paths_map.fold
    (fun file content moved -> Paths_map.add (target ^ String.sub file size (String.length file - size)) content moved)
    (below source files) Paths_map.empty

let name spell = List.nth (String.split_on_char '/' spell) 1

let front name version : Skill_md.frontmatter =
  {
    name; description = Printf.sprintf "Description %d of something" version; license = None; compatibility = None;
    allowed_tools = None; disable_model_invocation = None; metadata = None;
  }

let content spell version = Skill_md.print (front (name spell) version) (Printf.sprintf "# Title\n\nVersion %d" version)
let main spell = spell ^ "/SKILL.md"

(* A moved spell gets its new name in the one line that tells it; a restored one is printed anew. *)
let with_name spell content =
  let rest = String.index_from content 4 '\n' in
  "---\nname: " ^ name spell ^ String.sub content rest (String.length content - rest)

let printed_anew spell content =
  match Skill_md.parse content with
  | Ok { frontmatter; body } -> Skill_md.print { frontmatter with name = name spell } body
  | Error _ -> content

let renamed how spell files = Paths_map.mapi (fun file content -> if file = main spell then how spell content else content) files

(** The disk as it is, and a commit with everything below [paths] if that differs from the last one. *)
let commit ?moved ?(counts = true) paths state =
  let before = head state in
  let files =
    List.fold_left (fun files path -> put (without path files) (below path state.disk)) before paths
  in
  if Paths_map.equal String.equal files before then state
  else
    let touched = List.filter (fun spell -> not (Paths_map.equal String.equal (below spell files) (below spell before))) spells in
    let gone = List.exists (fun spell -> not (has spell files)) touched in
    let ranks =
      match (state.ranks, moved) with
      | None, _ -> None
      | Some ranks, Some (source, target) ->
          let rank = Option.value (List.assoc_opt source ranks) ~default:0 in
          Some ((target, rank) :: List.remove_assoc source (List.remove_assoc target ranks))
      | Some ranks, None ->
          if gone && List.length touched > 1 then None
          else if not counts then Some ranks
          else
            Some
              (List.fold_left
                 (fun ranks spell ->
                   (spell, 1 + Option.value (List.assoc_opt spell ranks) ~default:0) :: List.remove_assoc spell ranks)
                 ranks touched)
    in
    { state with commits = { files; moved } :: state.commits; ranks }

let refuse_if state condition = if condition then raise (Refused state)
let exists spell state = Paths_map.mem (main spell) state.disk

(* Git knows no path that was never committed, and says so only after the folder has moved. *)
let checkpoint ?moved ?counts paths state =
  let is_known path = has path (head state) || has path state.disk in
  refuse_if state (not (List.for_all is_known paths));
  commit ?moved ?counts paths state

let write spell version state = { state with disk = Paths_map.add (main spell) (content spell version) state.disk }

(** What a call does; raises [Refused] with what is left. *)
let expect state = function
  | Inscribe (spell, version, force) ->
      refuse_if state (has spell state.disk && not force);
      let is_there files = Paths_map.find_opt (main spell) files = Some (content spell version) in
      if is_there state.disk && is_there (head state) then state else commit [ spell ] (write spell version state)
  | Update (spell, version) ->
      refuse_if state (not (exists spell state));
      write spell version state
  | Edit (spell, version) -> write spell version state
  | Attach (spell, version) ->
      if exists spell state then { state with disk = Paths_map.add (spell ^ "/scripts/run.sh") (string_of_int version) state.disk }
      else state
  | Take_away spell -> { state with disk = without spell state.disk }
  | Seal None -> commit spells state
  | Seal (Some spell) ->
      refuse_if state (not (has spell state.disk || has spell (head state)));
      commit [ spell ] state
  | Move (source, target, force) ->
      refuse_if state (not (exists source state));
      refuse_if state (source = target || (has target state.disk && not force));
      let files = carried source target state.disk in
      let files = if name source = name target then files else renamed with_name target files in
      let state = { state with disk = put (without source (without target state.disk)) files } in
      checkpoint ~moved:(source, target) [ source; target ] state
  | Shelve spell ->
      refuse_if state (not (exists spell state));
      let state = { state with disk = put (without spell state.disk) (carried spell (shelf spell) state.disk); ranks = None } in
      checkpoint [ spell; shelf spell ] state
  | Unshelve (spell, force) ->
      refuse_if state (not (has (shelf spell) state.disk));
      refuse_if state (has spell state.disk && not force);
      let disk = without spell state.disk in
      let state = { state with disk = put (without (shelf spell) disk) (carried (shelf spell) spell disk); ranks = None } in
      checkpoint [ spell; shelf spell ] state
  | Delete spell ->
      refuse_if state (not (exists spell state) && (has spell state.disk || not (has spell (head state))));
      checkpoint [ spell ] { state with disk = without spell state.disk }
  | Rollback (spell, back) -> (
      let rec earlier spell back = function
        | [ commit ] -> (spell, commit)
        | commit :: _ when back = 0 -> (spell, commit)
        | commit :: rest -> (
            match commit.moved with
            | Some (source, target) when target = spell -> earlier source (back - 1) rest
            | _ -> earlier spell (back - 1) rest)
        | [] -> assert false
      in
      let before, commit' = earlier spell back state.commits in
      match below before commit'.files with
      | files when Paths_map.is_empty files -> raise (Refused state)
      | _ ->
          let files = carried before spell commit'.files in
          let files = if before = spell then files else renamed printed_anew spell files in
          commit ~counts:false [ spell ] { state with disk = put (without spell state.disk) files })
  | Forget | Forget_all -> state

(* {1 The engine} *)

let run (context : Git.context) db call =
  let dir = Git_dir.of_context context in
  let main spell = Paths.join context.root (main spell) in
  let write file content =
    Files.make_directories (Paths.dirname file);
    Files.write_text file content
  in
  let split spell = match String.split_on_char '/' spell with [ chapter; name ] -> (chapter, name) | _ -> assert false in
  match call with
  | Inscribe (spell, version, force) ->
      let chapter, name = split spell in
      ignore (Keeper.inscribe ~db ~force ~chapter context ~name (content spell version))
  | Update (spell, version) -> Keeper.update context spell (content spell version)
  | Edit (spell, version) -> write (main spell) (content spell version)
  | Attach (spell, version) ->
      if Files.exists (main spell) then write (Paths.join context.root (spell ^ "/scripts/run.sh")) (string_of_int version)
  | Take_away spell -> Files.remove (Paths.join context.root spell)
  | Seal spell -> ignore (Seal.run ~db context (Option.to_list spell))
  | Move (source, target, force) -> Keeper.move ~db ~force context source target
  | Shelve spell -> ignore (Keeper.shelve ~db context spell)
  | Unshelve (spell, force) -> ignore (Keeper.unshelve ~db ~force context spell)
  | Delete spell -> Keeper.delete ~db context spell
  | Rollback (spell, back) ->
      let commits = History.commits dir in
      let commit = List.nth commits (min back (List.length commits - 1)) in
      if not (Rollback.run context spell commit.hash) then Fault.other "not restored"
  | Forget -> History_log.memory := ("", History_log.no_commits)
  | Forget_all ->
      History_log.memory := ("", History_log.no_commits);
      Files.remove (dir ^ "/" ^ History_log.file_name)

(* {1 Both together} *)

let disk_of (context : Git.context) =
  Files.entries context.root
  |> List.filter (fun (name, _) -> name <> ".grimoire-git")
  |> List.concat_map (fun (name, _) -> List.map (fun (path, content) -> (name ^ "/" ^ path, content)) (Sample.tree (context.root ^ "/" ^ name)))
  |> List.filter (fun (path, _) -> not (String.ends_with ~suffix:"/" path))
  |> List.map (fun (path, content) -> (path, String.sub content 2 (String.length content - 2)))
  |> List.sort compare

let show_files files = String.concat "\n" (List.map (fun (path, content) -> path ^ ": " ^ String.escaped content) files)

let step (context, db) state call =
  let shown = show_call call in
  let state, is_refused = match expect state call with state -> (state, false) | exception Refused state -> (state, true) in
  let error = match run context db call with () -> None | exception (Fault.Grimoire _ | Fault.Other _ as error) -> Some (Fault.message error) in
  Hunt.Unit.check (shown ^ (match error with Some error -> " was refused: " ^ error | None -> " was not refused")) (is_refused = (error <> None));
  Hunt.Unit.check_eq ("files after " ^ shown) ~show:show_files ~expected:(Paths_map.bindings state.disk) ~got:(disk_of context);
  let dir = Git_dir.of_context context in
  let commits = History.commits dir in
  Hunt.Unit.check_eq ("commits after " ^ shown) ~show:string_of_int ~expected:(List.length state.commits) ~got:(List.length commits);
  let changed = List.filter (fun spell -> not (Paths_map.equal String.equal (below spell state.disk) (below spell (head state)))) spells in
  Hunt.Unit.check_eq ("pending after " ^ shown) ~show:Print.(list string) ~expected:changed ~got:(List.sort compare (Seal.pending context));
  Option.iter
    (fun ranks ->
      let counted = History.ranks dir in
      List.iter
        (fun spell ->
          Hunt.Unit.check_eq (Printf.sprintf "rank of %s after %s" spell shown) ~show:string_of_int
            ~expected:(Option.value (List.assoc_opt spell ranks) ~default:0) ~got:(History.rank counted spell))
        spells)
    state.ranks;
  state

let play calls =
  Sample.with_root (fun context ->
      Sample.with_db (fun db ->
          let empty = { disk = Paths_map.empty; commits = [ { files = Paths_map.empty; moved = None } ]; ranks = Some [] } in
          ignore (List.fold_left (step (context, db)) empty calls);
          let dir = Git_dir.of_context context in
          let ranks () = let ranks = History.ranks dir in List.map (History.rank ranks) spells in
          let kept = (History.commits dir, ranks ()) in
          run context db Forget_all;
          Hunt.Unit.check "what is kept is what Git says" (kept = (History.commits dir, ranks ()));
          ignore (Sample.git context [ "fsck"; "--strict" ]);
          true))

let%prop "any sequence of writes does to files and commits what the model says [budget 5m: 60 histories of up to 15 calls]" =
  Hunt.Prop.forall ~count:60 ~print:(Print.list show_call) Gen.(list_size (int_range 1 15) gen_call) play
