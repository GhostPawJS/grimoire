(** Finding skills in public registries, and a local index of what was found. *)

open Task

type source = Agentskillhub | Github

let source_name = function Agentskillhub -> "agentskillhub" | Github -> "github"

(* {1 The local index} *)

let install db =
  Db.exec db
    {|
		CREATE TABLE IF NOT EXISTS scout_index (
			id              INTEGER PRIMARY KEY,
			source          TEXT NOT NULL CHECK(source IN ('agentskillhub','github')),
			slug            TEXT NOT NULL,
			name            TEXT NOT NULL,
			description     TEXT,
			adoption_count  INTEGER,
			source_repo     TEXT,
			source_path     TEXT,
			fetch_url       TEXT,
			last_seen       TEXT NOT NULL,
			UNIQUE(source, slug)
		)
	|};
  Db.exec db {|
		CREATE INDEX IF NOT EXISTS idx_scout_search ON scout_index(name, description)
	|}

type entry = {
  source : string;
  slug : string;
  name : string;
  description : string option;
  adoptions : float option;
  repo : string option;
  path : string option;
  url : string option;
}

type known = { id : int; entry : entry; last_seen : string }

let read =
  let id = Db.col 0 "id" and source = Db.col 1 "source" and slug = Db.col 2 "slug" in
  let name = Db.col 3 "name" and description = Db.col 4 "description" in
  let adoptions = Db.col 5 "adoption_count" and repo = Db.col 6 "source_repo" in
  let path = Db.col 7 "source_path" and url = Db.col 8 "fetch_url" and last_seen = Db.col 9 "last_seen" in
  fun row ->
    {
      id = Db.int row id;
      entry =
        {
          source = Db.text row source;
          slug = Db.text row slug;
          name = Db.text row name;
          description = Db.text_opt row description;
          adoptions = Db.real_opt row adoptions;
          repo = Db.text_opt row repo;
          path = Db.text_opt row path;
          url = Db.text_opt row url;
        };
      last_seen = Db.text row last_seen;
    }

(** Known skills whose name or description contains the text. *)
let search_known db query =
  let pattern = Db.of_text ("%" ^ query ^ "%") in
  Db.all db
    "SELECT id, source, slug, name, description, adoption_count, source_repo, source_path, fetch_url, last_seen FROM scout_index WHERE name LIKE ? OR description LIKE ? ORDER BY name ASC"
    [ pattern; pattern ] read

let remember db entry =
  Db.insert db
    "INSERT INTO scout_index (source, slug, name, description, adoption_count, source_repo, source_path, fetch_url, last_seen) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(source, slug) DO UPDATE SET name = excluded.name, description = excluded.description, adoption_count = excluded.adoption_count, source_repo = excluded.source_repo, source_path = excluded.source_path, fetch_url = excluded.fetch_url, last_seen = excluded.last_seen"
    [
      Db.of_text entry.source;
      Db.of_text entry.slug;
      Db.of_text entry.name;
      Db.of_text_opt entry.description;
      (match entry.adoptions with Some count -> Exact.real count | None -> Db.of_real_opt None);
      Db.of_text_opt entry.repo;
      Db.of_text_opt entry.path;
      Db.of_text_opt entry.url;
      Db.of_text (Calendar.to_iso (Clock.now ()));
    ]

let is_known db entry =
  Db.one db "SELECT id FROM scout_index WHERE source = ? AND slug = ?" [ Db.of_text entry.source; Db.of_text entry.slug ] ignore
  <> None

(* {1 The registry} *)

let hub = "https://agentskillhub.dev/api/v1"
let search_url query limit = hub ^ "/search?q=" ^ Url.encode query ^ "&limit=" ^ limit
let default_terms = [ "development"; "devops"; "data"; "testing"; "productivity"; "security" ]

let entry_of_json item =
  let text name = Json.to_text (Json.get item name) in
  let optional name = let value = Json.get item name in if Json.is_nullish value then None else Some value in
  {
    source = text "source";
    slug = text "slug";
    name = text "name";
    description = Option.map Json.to_text (optional "description");
    adoptions = Option.map Json.to_number (optional "adoptionCount");
    repo = Option.map Json.to_text (optional "sourceRepo");
    path = Option.map Json.to_text (optional "sourcePath");
    url = Option.map Json.to_text (optional "fetchUrl");
  }

(** Fills the local index with what the registry finds; answers how many entries are new and how
    many were known. *)
let refresh ?(terms = default_terms) db =
  let learn (added, updated) item =
    let entry = entry_of_json item in
    let known = is_known db entry in
    (* Node.js could not read a larger number back, and then none of the entries. *)
    let adoptions = match entry.adoptions with Some count when Exact.is_lost count -> None | known -> known in
    ignore (remember db { entry with adoptions });
    if known then (added, updated + 1) else (added + 1, updated)
  in
  let rec go counts = function
    | [] -> Done counts
    | term :: rest ->
        let* response = fetch (search_url term "50") in
        if not (is_ok response) then go counts rest
        else
          let items = json response in
          if not (Json.is_array items) then Fault.other "items is not iterable";
          go (List.fold_left learn counts (Json.items items)) rest
  in
  go (0, 0) terms

(** What the registry knows about a repository, as it says it. *)
let analyze url =
  if Text.is_blank url then Fault.other "analyzeRepo requires a non-empty URL";
  let* response =
    fetch (hub ^ "/repos/analyze")
      ~headers:[ ("Content-Type", "application/json") ]
      ~body:(Json.print (Json.record [ ("url", Json.text url) ]))
  in
  if not (is_ok response) then
    Fault.other ("analyzeRepo failed: " ^ string_of_int response.status ^ " " ^ response.reason);
  Done (json response)

(* {1 Searching} *)

type result = {
  source : source;
  slug : string;
  name : string;
  description : string;
  adoptions : Json.t option;
  repo : string;
  mutable path : string option;
  mutable url : string;
}

type warning = { code : string; message : string }

let is_repository text =
  let is_name part =
    part <> "" && part <> "." && part <> ".."
    &&
    let rec check at =
      at = Text.length part
      || (let code = Text.code part at in
          (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
          || code = 95 || code = 46 || code = 45)
         && check (at + 1)
    in
    check 0
  in
  match Text.split text "/" with [ owner; name ] -> is_name owner && is_name name | _ -> false

let tree_url ?(reference = "HEAD") repo folder =
  let base = "https://github.com/" ^ repo in
  if folder = "" then base
  else
    base ^ "/tree/" ^ Url.encode reference ^ "/"
    ^ Text.concat "/" (List.map Url.encode (Text.split folder "/"))

let without text ending = if Text.ends_with text ending then Text.sub text 0 (Text.length text - Text.length ending) else text

(* The folder that a SKILL.md is in. *)
let folder_of path = if Text.ends_with path "SKILL.md" then without (without path "SKILL.md") "/" else path

(* Registries name the same thing in many ways; the first name with a value counts. *)
let first item names =
  Option.value ~default:Json.undefined
    (List.find_opt (fun value -> not (Json.is_nullish value)) (List.map (Json.get item) names))

let or_else value other = if Json.is_nullish value then other () else value

let hub_repository item =
  let found =
    or_else
      (first item
         [ "sourceRepo"; "sourceIdentifier"; "source_repo"; "repo_url"; "repository_url"; "github_url"; "repo" ])
      (fun () ->
        let repository = Json.get item "repository" in
        or_else (Json.get repository "full_name") (fun () -> repository))
  in
  if not (Json.is_text found) then None
  else
    let text = Json.to_text found in
    let site = "https://github.com/" in
    Some (without (if Text.starts_with text site then Text.from text (Text.length site) else text) ".git")

let text_field item name = let value = Json.get item name in if Json.is_text value then Some (Json.to_text value) else None
let as_text value = if Json.is_text value then Some (Json.to_text value) else None

(* A result, and whether nothing tells yet which folder it is in. *)
let read_hub_item item =
  let path = first item [ "sourcePath"; "source_path"; "file_path"; "skillPath"; "path"; "skill_path" ] in
  let repo = hub_repository item in
  let given_url = first item [ "fetchUrl"; "fetch_url" ] in
  let url =
    if not (Json.is_nullish given_url) then as_text given_url
    else
      match (repo, as_text path) with
      | Some repo, Some path ->
          Some (tree_url repo (folder_of (without path "/")) ~reference:(Option.value (text_field item "ref") ~default:"HEAD"))
      | _ -> None
  in
  match (text_field item "slug", text_field item "name", text_field item "description", repo) with
  | Some slug, Some name, Some description, Some repo when is_repository repo ->
      let count name = let value = Json.get item name in if Json.is_number value then Some value else None in
      let adoptions = match count "adoptionCount" with None -> count "totalInstalls" | found -> found in
      let result =
        {
          source = Agentskillhub;
          slug;
          name;
          description;
          adoptions;
          repo;
          path = as_text path;
          url = Option.value url ~default:(tree_url repo "");
        }
      in
      Some (result, url = None)
  | _ -> None

let search_hub query limit =
  let* response = fetch (search_url query limit) in
  if not (is_ok response) then Done []
  else
    let payload = json response in
    let lists = payload :: List.map (Json.get payload) [ "results"; "skills"; "data" ] in
    let items = match List.find_opt Json.is_array lists with Some list -> Json.items list | None -> [] in
    Done (List.filter_map (fun item -> if Json.is_container item then read_hub_item item else None) items)

let authorization () =
  match Host.env "GITHUB_TOKEN" with
  | Some token when token <> "" -> [ ("Authorization", "Bearer " ^ token) ]
  | _ -> []

let read_github_item item =
  match (text_field (Json.get item "repository") "full_name", text_field item "path", text_field item "name") with
  | Some repo, Some path, Some name ->
      Some
        {
          source = Github;
          slug = repo ^ "/" ^ path;
          name;
          description = "SKILL.md in " ^ repo;
          adoptions = None;
          repo;
          path = Some path;
          url = tree_url repo (folder_of path);
        }
  | _ -> None

let search_github query warn =
  let* response =
    fetch ("https://api.github.com/search/code?q=filename:SKILL.md+" ^ Url.encode query) ~headers:(authorization ())
  in
  if response.status = 401 || response.status = 403 then
    warn { code = "auth_required"; message = "Set GITHUB_TOKEN to search GitHub" };
  if not (is_ok response) then Done []
  else Done (List.filter_map read_github_item (Json.items (Json.get (json response) "items")))

(* The folders of all skills in a repository. *)
let skill_folders repo =
  catch
    (fun () ->
      let* response =
        fetch
          ("https://api.github.com/repos/" ^ repo ^ "/git/trees/HEAD?recursive=1")
          ~headers:(("Accept", "application/vnd.github+json") :: authorization ())
      in
      let folder node =
        match (text_field node "type", text_field node "path") with
        | Some "blob", Some path when path = "SKILL.md" || Text.ends_with path "/SKILL.md" -> Some (folder_of path)
        | _ -> None
      in
      Done (if is_ok response then List.filter_map folder (Json.items (Json.get (json response) "tree")) else []))
    (fun _ -> Done [])

let last_part folder = List.hd (List.rev (Text.split folder "/"))
let most_repositories = 5

(* Registry entries name a repository but not the folder of the skill. One request for each
   repository finds the folders, so that adopting an entry brings only that skill. *)
let locate results warn =
  let by_repo = Tbl.create () in
  List.iter
    (fun result -> Tbl.set by_repo result.repo (result :: Option.value (Tbl.find by_repo result.repo) ~default:[]))
    results;
  let place folders result =
    let fitting = List.filter (fun folder -> last_part folder = result.slug) folders in
    match List.stable_sort (fun a b -> compare (Text.measure a) (Text.measure b)) fitting with
    | folder :: _ when folder <> "" ->
        result.path <- Some (folder ^ "/SKILL.md");
        result.url <- tree_url result.repo folder;
        None
    | _ -> Some (result.slug ^ " (" ^ result.repo ^ ")")
  in
  let look index repo =
    let* folders = if index < most_repositories then skill_folders repo else Done [] in
    Done (List.filter_map (place folders) (List.rev (Option.get (Tbl.find by_repo repo))))
  in
  let* lost = each (List.mapi (fun index repo -> (index, repo)) (Tbl.keys by_repo)) (fun (index, repo) -> look index repo) in
  (match Slice.concat lost with
  | [] -> ()
  | lost ->
      warn
        {
          code = "path_unresolved";
          message =
            "Could not locate the skill folder for " ^ Text.concat ", " lost
            ^ "; adopting that source imports every skill in the repository.";
        });
  Done ()

let unique results =
  let seen = Tbl.create () in
  List.filter
    (fun result ->
      let is_new = not (Tbl.mem seen result.slug) in
      Tbl.set seen result.slug ();
      is_new)
    results

(** Skills that fit a query, from each of the sources in turn. *)
let search ?(sources = [ Agentskillhub; Github ]) ?(limit = 10) ?(warn = ignore) query =
  if Text.is_blank query then Done []
  else
    let* from_hub =
      if List.mem Agentskillhub sources then search_hub query (string_of_int limit) else Done []
    in
    let* from_github = if List.mem Github sources then search_github query warn else Done [] in
    let* () = locate (List.filter_map (fun (result, is_lost) -> if is_lost then Some result else None) from_hub) warn in
    Done (Slice.first (Slice.whole (float_of_int limit)) (unique (List.map fst from_hub @ from_github)))
