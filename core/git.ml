(** Running [git], the one program this library starts. *)

type context = { root : string; git_dir : string option }

let limit = 10_000.

(* {1 Availability} *)

let is_program path =
  match Files.target path with
  | File -> Files.mode path land 0o111 <> 0
  | Missing | Directory | Link | Other -> false

let search_path () =
  let folders = Text.split (Option.value (Host.env "PATH") ~default:"/usr/bin:/bin") ":" in
  List.find_opt is_program (List.map (fun folder -> Paths.join folder "git") folders)

(* What macOS puts there only asks to install the developer tools as long as they are missing. *)
let is_placeholder path =
  path = "/usr/bin/git"
  && Files.exists "/usr/bin/xcode-select"
  && not (Files.exists "/Library/Developer/CommandLineTools/usr/bin/git" || Files.exists "/var/db/xcode_select_link")

let running = ref None

(** Whether [git] can do anything, which takes a process; found out once. It cannot if its
    configuration is broken, or before the licence of Apple's tools is accepted. *)
let is_running () =
  match !running with
  | Some known -> known
  | None ->
      let found =
        match Program.start ~timeout:limit "git" [ "--version" ] with
        | outcome -> outcome.code = 0
        | exception error when Fault.is_own error -> false
      in
      running := Some found;
      found

let available = ref None

(** Whether there is a [git] to run; found out once. *)
let is_available () =
  match !available with
  | Some known -> known
  | None ->
      let found =
        match
          (* Windows has rules of its own for finding programs. *)
          if Paths.is_windows () then is_running ()
          else match search_path () with
            | None -> false
            | Some path -> (not (is_placeholder path)) || is_running ()
        with
        | found -> found
        | exception error when Fault.is_own error -> false
      in
      available := Some found;
      found

(* {1 Commands} *)

(* Git tells its hooks and aliases with these which repository it is working on. It is not ours, which
   is always named by [--git-dir]: with them, our files would end in its index, or in objects that it
   throws away. Git removes them itself before it works on a submodule ([git rev-parse
   --local-env-vars]); what configures it stays. *)
let foreign =
  [
    "GIT_DIR"; "GIT_WORK_TREE"; "GIT_IMPLICIT_WORK_TREE"; "GIT_COMMON_DIR"; "GIT_INDEX_FILE"; "GIT_OBJECT_DIRECTORY";
    "GIT_ALTERNATE_OBJECT_DIRECTORIES"; "GIT_QUARANTINE_PATH"; "GIT_GRAFT_FILE"; "GIT_SHALLOW_FILE";
    "GIT_NO_REPLACE_OBJECTS"; "GIT_REPLACE_REF_BASE"; "GIT_PREFIX"; "GIT_NAMESPACE";
  ]

let failure arguments (outcome : Program.outcome) =
  "Command failed: git " ^ Text.concat " " arguments ^ if outcome.err = "" then "" else "\n" ^ outcome.err

(** Runs [git] and answers its raw output. [shown] is the command that an error names. *)
let start ?environment ?input ?(timeout = limit) ?shown arguments =
  let outcome = Program.start ?environment ~without:foreign ?input ~timeout "git" arguments in
  if outcome.code <> 0 then
    Fault.other (failure (Option.value shown ~default:arguments) outcome);
  outcome.out

(** Runs a command on a repository, without looking at the files of the root. *)
let query ?input ?timeout dir arguments = start ?input ?timeout ("--git-dir" :: dir :: arguments)

(* Another Git at work, such as one whose program was killed, is done in a moment. *)
let rec unless_locked ?(attempts = 20) run =
  match run () with
  | out -> out
  | exception error when attempts > 0 && Text.contains (Fault.message error) ".lock': File exists" ->
      for _ = 1 to 50 do
        Clock.pause ()
      done;
      unless_locked ~attempts:(attempts - 1) run
  | exception error -> Fault.rethrow error

(* Users set these on purpose. A relative path must not name another file because Git starts elsewhere. *)
let located () =
  List.filter_map
    (fun name ->
      match Host.env name with
      | None | Some "" -> None
      | Some value -> if Paths.is_absolute value then None else Some (name ^ "=" ^ Paths.absolute value))
    [ "GIT_CONFIG_GLOBAL"; "GIT_CONFIG_SYSTEM"; "GIT_TEMPLATE_DIR"; "HOME"; "XDG_CONFIG_HOME" ]

(** Runs a command that works with the files of the root. It starts there: Git takes paths relative
    to the current directory if that happens to be inside. *)
let work ?shown context dir arguments =
  let shown = Option.value shown ~default:arguments in
  let root = Paths.absolute context.root in
  let run () =
    let shown = "--work-tree" :: context.root :: "--git-dir" :: dir :: shown in
    (* Git refuses an empty name, which must not mean the current directory. *)
    if context.root = "" then start shown
    else start ~environment:(located ()) ~shown ("-C" :: root :: "--work-tree" :: root :: "--git-dir" :: dir :: arguments)
  in
  Blob.text (unless_locked run)

(* {1 Committing} *)

(* Whether some file sets an address, as far as that can be told without Git. *)
let has_address path =
  match Files.read_text path with
  | exception error when Fault.is_own error -> `Unset
  (* A value may go on in the next line. *)
  | text when Text.contains text "\\\n" || Text.contains text "\\\r\n" -> `Unknown
  | text ->
      let lines = List.map Text.trim (Text.split text "\n") in
      let value line =
        match Text.index line "=" with
        | Some at when Text.lowercase (Text.trim_end (Text.sub line 0 at)) = "email" -> Some (Text.trim (Text.from line (at + 1)))
        | _ -> None
      in
      let rec scan section found = function
        | [] -> found
        | line :: rest when Text.starts_with line "[" ->
            let section = Text.lowercase line in
            if Text.starts_with section "[include" then `Unknown else scan section found rest
        | line :: rest -> (
            match value line with
            | Some value when section = "[user]" ->
                let is_plain = value <> "" && not (List.exists (Text.contains value) [ "\""; "#"; ";"; "\\" ]) in
                if is_plain then scan section `Set rest else `Unknown
            | Some _ when Text.starts_with section "[user" -> `Unknown
            | _ -> scan section found rest)
      in
      scan "" `Unset lines

let is_set name = Host.env name <> None

let nobody = [ "-c"; "user.name=grimoire"; "-c"; "user.email=grimoire@localhost" ]

(** What a commit needs if nobody has told Git who is writing. *)
let identity dir =
  let ask () =
    match query dir [ "config"; "user.email" ] with
    | out when Text.trim (Blob.text out) <> "" -> []
    | _ -> nobody
    | exception error when Fault.is_own error -> nobody
  in
  if List.exists is_set [ "GIT_CONFIG_COUNT"; "GIT_CONFIG_PARAMETERS"; "GIT_CONFIG_GLOBAL"; "GIT_CONFIG"; "XDG_CONFIG_HOME" ] then ask ()
  else
    match has_address (Paths.join dir "config") with
    | `Set -> []
    | `Unknown -> ask ()
    | `Unset -> (
        (* Git goes by this variable alone, and does not look up the home of the account without it. *)
        match Host.env "HOME" with
        | Some home when Paths.is_absolute home && has_address (Paths.join home ".gitconfig") = `Set -> []
        | _ -> ask ())

(* After every commit, Git starts another process that looks whether it is time to tidy up. These are
   its own signs for that, so the process is only needed when they show. *)
let tidying dir =
  let count name =
    match Files.entries (Paths.join dir name) with
    | found -> List.length found
    | exception error when Fault.is_own error -> 0
  in
  if count "objects/17" > 26 || count "objects/pack" > 100 then []
  else [ "-c"; "maintenance.auto=false"; "-c"; "gc.auto=0" ]

let commit context dir message paths =
  let who = identity dir and rest = "-m" :: message :: paths in
  ignore (work context dir ~shown:(who @ ("commit" :: rest)) (tidying dir @ who @ ("commit" :: "-q" :: rest)))
