(** Bringing in skills that others wrote, and following their changes. *)

open Task

(* {1 Sources} *)

type place =
  | Hub of string  (** a name in the registry *)
  | Local of string
  | Repository of string  (** anything Git can clone *)
  | On_github of { owner : string; repo : string; reference : string option; folder : string option; url : string }

let github = "https://github.com/"

let read_github_url source =
  match Url.path_parts source ~origin:github with
  | owner :: repo :: rest when repo <> "" ->
      let repo = Registry.without repo ".git" in
      let reference, folder =
        match rest with
        | "tree" :: reference :: folder when reference <> "" ->
            (Some reference, if folder = [] then None else Some (Text.concat "/" folder))
        | _ -> (None, None)
      in
      On_github { owner; repo; reference; folder; url = source }
  | _ -> Repository source

(** What a source given by the user means. *)
let resolve source =
  if Text.starts_with source "skhub:" then Hub (Text.from source 6)
  else if Text.starts_with source "/" || Text.starts_with source "." then Local source
  else if Text.starts_with source "git@" then Repository source
  else if Text.starts_with source github then read_github_url source
  else if Text.ends_with source ".git" then Repository source
  else
    match Text.split source "/" with
    | [ owner; repo ] when owner <> "" && not (Text.contains source ":") ->
        On_github { owner; repo; reference = None; folder = None; url = github ^ source }
    | _ -> Repository source

(* {1 Fetching} *)

let has_control text =
  let units = Text.units text in
  Array.exists (fun unit -> unit < 32 || (unit >= 127 && unit < 160)) units

let clone url folder reference =
  let has_scheme = List.exists (Text.starts_with url) [ "http://"; "https://"; "file://" ] in
  if (not (has_scheme || Paths.is_absolute url)) || has_control url then
    Safe_path.invalid "Repository URL must use http, https, file, or an absolute local path";
  (match reference with
  | Some name when Text.starts_with name "-" || Text.collapse_spaces name <> name || Text.contains name " " || has_control name ->
      Safe_path.invalid "Repository ref must not start with a dash or contain whitespace or control characters"
  | _ -> ());
  let branch = match reference with Some name when name <> "" -> [ "--branch"; name ] | _ -> [] in
  ignore
    (Git.start ~environment:[ "GIT_TERMINAL_PROMPT=0" ] ~timeout:60_000.
       ([ "-c"; "protocol.ext.allow=never"; "clone"; "--depth=1" ] @ branch @ [ "--"; url; folder ]))

let download url folder =
  let* response = fetch url in
  if not (is_ok response) then
    Fault.other ("Failed to download tarball: " ^ string_of_int response.status ^ " " ^ response.reason);
  Tar.unpack response.body folder;
  Done ()

let archive_url repo reference = "https://codeload.github.com/" ^ repo ^ "/tar.gz/" ^ reference

(* Fills the folder and answers the name of the repository. *)
let fetch_into folder = function
  | Hub name ->
      let* response = fetch (Registry.hub ^ "/skills/" ^ name) in
      if not (is_ok response) then
        Fault.other ("AgentSkillHub lookup failed: " ^ string_of_int response.status ^ " " ^ response.reason);
      let data = json response in
      let repo = Json.get data "repo" and reference = Json.get data "ref" in
      if not (Json.is_truthy repo) then Fault.other "AgentSkillHub response missing repo field";
      let repo = Json.display repo in
      let reference = if Json.is_nullish reference then "HEAD" else Json.display reference in
      map (download (archive_url repo reference) folder) (fun () -> repo)
  | On_github { owner; repo; reference; _ } ->
      let repo = owner ^ "/" ^ repo in
      map (download (archive_url repo (Option.value reference ~default:"HEAD")) folder) (fun () -> repo)
  | Repository url ->
      clone url folder None;
      Done url
  | Local path -> Done path

type skill = {
  name : string;
  description : string;
  folder : string;
  inner_path : string;  (** from the folder that was searched *)
  report : Skill_md.report;
}

let read_skill ~strict ~is_direct folder inner_path =
  let content = Files.read_text (Paths.join folder "SKILL.md") in
  let report = Skill_md.validate ~strict content in
  match Skill_md.parse content with
  | Ok { frontmatter; _ } ->
      { name = frontmatter.name; description = frontmatter.description; folder; inner_path; report }
  | Error error ->
      let report = if is_direct then report else { errors = [ error ]; warnings = [] } in
      { name = Paths.basename folder; description = ""; folder; inner_path; report }

let has_own_file folder =
  let file = Paths.join folder "SKILL.md" in
  (* In this order: nobody knows where the link of a stranger leads. *)
  Files.kind file <> Link && Files.exists file

(** The skills in a folder: itself, or every one below it. *)
let find_skills ?(strict = false) folder =
  let rec below current =
    Slice.concat_map
      (fun (name, kind) ->
        let full = Paths.join current name in
        if kind <> Files.Directory || Text.starts_with name "." then []
        else
          let inner_path = Paths.relative folder full in
          match Safe_path.check_name name with
          | exception error when Fault.is_own error ->
              let report = { Skill_md.errors = [ Fault.message error ]; warnings = [] } in
              [ { name; description = ""; folder = full; inner_path; report } ]
          | () ->
              if has_own_file full then [ read_skill ~strict ~is_direct:false full inner_path ] else below full)
      (Files.entries current)
  in
  if has_own_file folder && Files.kind folder <> Link then [ read_skill ~strict ~is_direct:true folder "" ]
  else if Files.exists folder then below folder
  else []

type fetched = { repository : string option; skills : skill list; clean_up : unit -> unit }

(** Gets the skills of a source; [clean_up] has to follow once they are no longer needed. *)
let fetch_skills ?strict source =
  match resolve source with
  | Local folder -> Done { repository = None; skills = find_skills ?strict folder; clean_up = ignore }
  | place ->
      let staging = Files.make_temporary "grimoire-scout-" in
      let clean_up () = try Files.remove staging with error when Fault.is_own error -> () in
      catch
        (fun () ->
          let* repository = fetch_into staging place in
          (* A link to a folder of a repository means only that folder. *)
          let folder =
            match place with
            | On_github { folder = Some folder; _ } -> Safe_path.inside staging folder
            | _ -> staging
          in
          Done { repository = Some repository; skills = find_skills ?strict folder; clean_up })
        (fun error ->
          clean_up ();
          Fault.rethrow error)

(* {1 Adopting} *)

type origin = { source : Provenance.source; now : float option }
type adoption = { spell : Spell.t; warnings : Keeper.duplicate list; provenance : Provenance.t option }

(* Notes in the file itself where it came from. *)
let write_origin folder { source; now } =
  let file = Spell.file folder in
  match Skill_md.parse (Files.read_text file) with
  | Error _ -> ()
  | Ok { frontmatter; body } ->
      let present = function Some "" -> None | value -> value in
      let set name value fields =
        match value with Some value -> Json.assign fields name (Json.text value) | None -> fields
      in
      let from = match present source.url with None -> present source.repo | url -> url in
      let imported = Calendar.to_iso (Option.value now ~default:(Clock.now ())) in
      let metadata =
        Option.value frontmatter.metadata ~default:[]
        |> set "source" from
        |> set "sourceVersion" (present source.version)
        |> set "importedAt" (Some imported)
      in
      Files.write_text file (Skill_md.print { frontmatter with metadata = Some metadata } body)

let is_wanted name kind = kind <> Files.Link && name <> ".git" && name <> Git_dir.name

(** Copies a skill from a local folder and seals it as a new spell. *)
let adopt ?db ?now ?origin ?(strict = false) ?(chapter = Defaults.chapter) (context : Git.context) folder =
  let root = context.root in
  Exact.demand_time ?db now;
  Keeper.exclusively context (fun _ _ ->
      let file = Safe_path.inside folder "SKILL.md" in
      if not (Files.exists file) then Safe_path.invalid ("No SKILL.md found at " ^ folder);
      let content = Files.read_text file in
      let report = Skill_md.validate ~strict content in
      let frontmatter =
        match Skill_md.parse content with
        | Ok { frontmatter; _ } when Skill_md.is_valid report -> frontmatter
        | _ -> Safe_path.invalid ("Invalid SKILL.md at " ^ folder ^ ": " ^ Text.concat "; " report.errors)
      in
      let path = chapter ^ "/" ^ frontmatter.name in
      Safe_path.check_chapter chapter;
      Safe_path.check_name frontmatter.name;
      let target = Safe_path.inside root path in
      if Files.exists target then Safe_path.invalid ("Spell already exists at " ^ path);
      let warnings = Keeper.duplicates root path frontmatter.description in
      Files.make_directories (Paths.dirname target);
      Folder.copy ~keep:is_wanted folder target;
      Option.iter (fun source -> write_origin target { source; now }) origin;
      if Git.is_available () then ignore (Seal.run ?db ~message:("adopt " ^ path) context [ path ]);
      let finish () =
        let provenance =
          Option.bind db (fun db ->
              Option.iter (Provenance.record db path) origin;
              ignore (Events.log db ~now:(Option.value now ~default:(Clock.now ())) path Events.Adopt);
              if origin = None then None else Provenance.find db path)
        in
        { spell = Spell.get context path; warnings; provenance }
      in
      match db with Some db -> Db.transaction db finish | None -> finish ())

type refusal = { folder : string; error : string; is_seal : bool }

(** Adopts each folder on its own; what fails does not keep the others from it. *)
let adopt_all ?db ?now ?origin ?strict ?chapter (context : Git.context) folders =
  let check () =
    let dir = Git_dir.of_context context in
    if Git_dir.has_repository dir then Git_index.check_scope (Git_index.ask context dir)
  in
  match check () with
  | exception error when Fault.is_own error ->
      ([], [ { folder = context.root; error = Fault.message error; is_seal = true } ])
  | () ->
      List.partition_map
        (fun folder ->
          match adopt ?db ?now ?origin ?strict ?chapter context folder with
          | adoption -> Left adoption
          | exception error when Fault.is_own error ->
              Right { folder; error = Fault.message error; is_seal = Fault.code error = Some State })
        folders

(** Fetches a source and adopts its valid skills, or those that [filter] picks. *)
let scout ?db ?(strict = false) ?chapter ?filter context source =
  Option.iter Safe_path.check_chapter chapter;
  let* fetched = fetch_skills ~strict source in
  protect ~finally:fetched.clean_up (fun () ->
      let is_picked skill = match filter with Some filter -> filter skill | None -> true in
      let is_valid skill = Skill_md.is_valid skill.report in
      (if strict then
         match List.filter (fun skill -> (not (is_valid skill)) && is_picked skill) fetched.skills with
         | [] -> ()
         | invalid ->
             Safe_path.invalid
               (Text.concat "; "
                  (List.map (fun (skill : skill) -> skill.folder ^ ": " ^ Text.concat "; " skill.report.errors) invalid)));
      let picked = List.filter (if filter = None then is_valid else is_picked) fetched.skills in
      Done (adopt_all ?db ~strict ?chapter context (List.map (fun (skill : skill) -> skill.folder) picked)))

(* {1 Updates} *)

type check = { provenance : Provenance.t; latest : Json.t option; rank : int }

let present value = if Json.is_undefined value then None else Some value

let latest_commit (source : Provenance.source) =
  let attempt start = catch start (fun _ -> Done None) in
  let field response read = Done (if is_ok response then present (read (json response)) else None) in
  match (source.kind, source.repo, source.commit) with
  | "github", Some repo, _ when repo <> "" ->
      let path =
        match source.path with Some path when path <> "" -> "path=" ^ Url.encode path ^ "&" | _ -> ""
      in
      let url = "https://api.github.com/repos/" ^ repo ^ "/commits?" ^ path ^ "per_page=1" in
      attempt (fun () ->
          let* response = fetch url in
          field response (fun data ->
              match Json.items data with commit :: _ -> Json.get commit "sha" | [] -> Json.undefined))
  | "agentskillhub", _, Some commit when commit <> "" ->
      attempt (fun () ->
          let* response =
            fetch (Registry.hub ^ "/skills/check-updates")
              ~headers:[ ("Content-Type", "application/json") ]
              ~body:(Json.print (Json.record [ ("commits", Json.list Json.text [ commit ]) ]))
          in
          field response (fun data -> Json.get data commit))
  | _ -> Done None

(** Every adopted spell with the latest commit of its source. *)
let check_updates (context : Git.context) db =
  let ranks = lazy (Spell.ranks context) in
  each (Provenance.all db) (fun provenance ->
      ignore (Safe_path.spell context.root provenance.spell);
      map (latest_commit provenance.source) (fun latest ->
          { provenance; latest; rank = History.rank (Lazy.force ranks) provenance.spell }))

type reconciliation = {
  original : string;
  current : string;
  upstream : string;
  rank : int;
  history : History.entry list;
}

type update = Applied of int | Reconcile of reconciliation

let original_content (context : Git.context) dir path history =
  let committed =
    match List.rev history with
    | [] -> None
    | (first : History.entry) :: _ -> (
        match Git_objects.read dir [ first.hash ^ ":" ^ Spell.file path ^ "\n" ] with
        | [ Some blob ] -> Some (Text.trim (Blob.text blob))
        | _ -> None
        | exception error when Fault.is_own error -> None)
  in
  match committed with
  | Some text -> text
  | None -> ( match Spell.content context.root path with text -> text | exception error when Fault.is_own error -> "")

(* A spell that nobody honed here takes over what its source offers now. *)
let take_over (context : Git.context) db (provenance : Provenance.t) rank upstream =
  let path = provenance.spell in
  Files.write_text (Spell.file (Paths.join context.root path)) upstream;
  let sealed = Seal.run ~db ~message:("update " ^ path) context [ path ] in
  Provenance.update db path provenance.source;
  Applied (Option.value (List.assoc_opt path sealed.ranks) ~default:rank)

(** Applies the present state of the source, or, for a spell that has changed here as well, answers
    all versions so that somebody can bring them together. *)
let apply_update ?(strict = false) (context : Git.context) db path =
  ignore (Safe_path.spell context.root path);
  ignore (Safe_path.inside context.root (Spell.file path));
  let missing message = Fault.raise_ Not_found message in
  let provenance =
    match Provenance.find db path with
    | Some provenance -> provenance
    | None -> missing ("No provenance record for " ^ path)
  in
  let origin = provenance.source in
  let source =
    match (origin.url, origin.repo) with
    | Some source, _ | None, Some source when source <> "" -> source
    | _ -> missing ("Provenance for " ^ path ^ " has no source URL or repo")
  in
  let* fetched = fetch_skills ~strict source in
  protect ~finally:fetched.clean_up (fun () ->
      let is_origin (skill : skill) =
        match origin.path with Some path when path <> "" -> skill.inner_path = path | _ -> true
      in
      match List.find_opt is_origin fetched.skills with
      | None ->
          missing
            ("Upstream skill not found for " ^ path ^ " (sourcePath: " ^ Option.value origin.path ~default:"none" ^ ")")
      | Some skill ->
          if strict && not (Skill_md.is_valid skill.report) then
            Safe_path.invalid (Text.concat "; " skill.report.errors);
          let upstream = Files.read_text (Paths.join skill.folder "SKILL.md") in
          (match Skill_md.parse upstream with
          | Ok { frontmatter; _ } -> Safe_path.check_name frontmatter.name
          | Error _ -> ());
          Done
            (Keeper.exclusively context (fun dir _ ->
                 let rank = History.rank (Spell.ranks context) path in
                 if rank <= 1 then take_over context db provenance rank upstream
                 else
                   let history = History.entries ~path dir in
                   Reconcile
                     {
                       original = original_content context dir path history;
                       current = Spell.content context.root path;
                       upstream;
                       rank;
                       history;
                     })))
