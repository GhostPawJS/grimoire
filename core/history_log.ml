(** The commits of a repository with the files each one touched.

    Git takes longer for this than everything else together, so its answer is kept in the Git
    directory. Commits only ever get added; what is kept is a chain of answers, each for the commits
    since the one before. *)

type change = { status : string; first : string; second : string option }

type commit = {
  hash : string;
  date : string;
  subject : string;
  body : string;
  changes : change list;
}

(* {1 Git's answer} *)

let arguments =
  [ "log"; "--no-show-signature"; "--name-status"; "-M"; "--format=%x00%H%x00%P%x00%aI%x00%s%x00%b%x00" ]

(* The first request may have many years to go through. *)
let limit = 600_000.

let read_change line =
  match Text.split line "\t" with
  | [ status; first ] -> Some { status; first; second = None }
  | status :: first :: second :: _ -> Some { status; first; second = Some second }
  | _ -> None

(** The commits with their parents, newest first. *)
let parse text =
  let rec commits found = function
    | hash :: parents :: date :: subject :: body :: files :: rest ->
        let changes = List.filter_map read_change (Text.split files "\n") in
        commits ((parents, { hash; date; subject; body; changes }) :: found) rest
    | _ -> List.rev found
  in
  match Text.split text "\000" with _ :: fields -> commits [] fields | [] -> []

(* {1 The kept answers} *)

let file_name = "grimoire-log"
let header = "grimoire-log 1\n"

type kept = {
  head : string;  (** the newest commit it knows *)
  size : int;  (** bytes *)
  last : int * string;  (** where its last answer starts, and with which line *)
  commits : commit list;
}

let no_commits = { head = ""; size = 0; last = (0, ""); commits = [] }
let memory = ref ("", no_commits)
let chunk_head before after size = before ^ " " ^ after ^ " " ^ Num.show size ^ "\n"

(* A process may have died while it was adding: what is incomplete does not count. *)
let read_chunks blob =
  let size = Blob.length blob in
  let line_end at =
    let rec search at = if at >= size then None else if Blob.byte blob at = 10 then Some at else search (at + 1) in
    search at
  in
  let rec go known at =
    match line_end at with
    | None -> known
    | Some stop -> (
        match Text.split (Blob.text (Blob.sub blob at (stop - at))) " " with
        | [ before; after; length ] when Text.is_digits length && before = known.head ->
            let length = Num.of_text length in
            if length > float_of_int (size - stop - 1) then known
            else
              let next = stop + 1 + int_of_float length in
              let text = Blob.text (Blob.sub blob (stop + 1) (next - stop - 1)) in
              let commits = List.rev_append (List.rev_map snd (parse text)) known.commits in
              go { head = after; size = next; last = (at, chunk_head before after (next - stop - 1)); commits } next
        | _ -> known)
  in
  let start = Text.length header in
  if size >= start && Blob.text (Blob.sub blob 0 start) = header then go no_commits start
  else no_commits

let load path =
  match Files.read_blob path with blob -> read_chunks blob | exception error when Fault.is_own error -> no_commits

let replace path content =
  let draft = Lock.draft path in
  try
    Files.write_blob draft content;
    Files.rename draft path
  with error ->
    (try Files.remove draft with error when Fault.is_own error -> ());
    if not (Fault.is_own error) then Fault.rethrow error

(* Whether a file still starts with these answers. Another process may have put other ones there, even
   ones that reach as far. *)
let starts_with known blob =
  let at, line = known.last in
  Blob.length blob >= known.size && Blob.text (Blob.sub blob at (Text.length line)) = line

(* Only a holder of the lock may add to the file; everybody else replaces it as a whole. A chunk that
   ends up in a file it does not continue is not read, and the next one to save removes it. *)
let save dir path known chunk =
  let complete = match Files.size path with size -> size = known.size | exception error when Fault.is_own error -> false in
  if known.size = 0 then replace path (Blob.join (Blob.of_text header) chunk)
  else if complete && Lock.is_held dir then Files.append path chunk
  else
    let blob = Files.read_blob path in
    if starts_with known blob then replace path (Blob.join (Blob.sub blob 0 known.size) chunk)

let ask dir range = Git.query ~timeout:limit dir (arguments @ range)

(* Whether the commits, newest first, lead to [before] one by one. *)
let rec leads_to before = function
  | [] -> false
  | [ (parents, _) ] -> parents = before
  | (parents, _) :: ((_, { hash; _ }) :: _ as rest) -> parents = hash && leads_to before rest

let extend dir path known head =
  let answer known range =
    let out = ask dir range in
    (known, out, parse (Blob.text out))
  in
  let known, out, found =
    let newer =
      if known.head = "" then None
      else match answer known [ known.head ^ ".." ^ head ] with
        | (_, _, found) as newer when leads_to known.head found -> Some newer
        | _ -> None
        | exception error when Fault.is_own error -> None
    in
    match newer with Some newer -> newer | None -> answer no_commits [ head ]
  in
  let line = chunk_head known.head head (Blob.length out) in
  let chunk = Blob.join (Blob.of_text line) out in
  (try save dir path known chunk with error when Fault.is_own error -> ());
  let start = if known.size = 0 then Text.length header else known.size in
  {
    head;
    size = start + Blob.length chunk;
    last = (start, line);
    commits = List.rev_append (List.rev_map snd found) known.commits;
  }

(** All commits, newest first. *)
let commits dir =
  match Git_refs.head dir with
  | None -> []
  | Some head ->
      let path = Paths.join dir file_name in
      let place, remembered = !memory in
      let known = if place = dir && remembered.head <> "" then remembered else load path in
      let known = if known.head = head then known else extend dir path known head in
      memory := (dir, known);
      known.commits
