(** The [ghostpaw-grimoire] command line. Pure control flow: all effects go through {!Host}, and
    what needs the network is a {!Task}. *)

open Task

let bin = Surface.bin
let about = "Local procedural knowledge"

type outcome = Exit of int | Serve_mcp of Opening.options

let exit code = Done (Exit code)

(* {1 Output} *)

let json_line ~compact value = (if compact then Json.print value else Json.print_pretty value) ^ "\n"

(* Tells about a failure, on standard output too if JSON is wanted there. *)
let complain ~json code message =
  Host.err (message ^ "\n");
  if json then
    Host.out
      (json_line ~compact:true
         (Json.record
            [
              ("ok", Json.boolean false);
              ("error", Json.record [ ("code", Json.text code); ("message", Json.text message) ]);
            ]))

let version argv =
  let has flag = List.mem flag argv in
  let { Host.variant; target } = Host.build () in
  (if has "--short" then Version.current
   else if has "--json" then
     let field (name, value) = (name, Json.text value) in
     Json.print
       (Json.record
          (List.map field
             [ ("name", bin); ("version", Version.current); ("variant", variant); ("target", target) ]))
   else
     bin ^ " " ^ Version.current ^ " ("
     ^ (if variant = "binary" then "binary, " ^ target else variant)
     ^ ")")
  ^ "\n"

let is_version flag = List.mem flag [ "--version"; "-V"; "-v" ]

let exit_code (result : Tool.t) =
  match result.body with
  | Success _ | No_op _ -> 0
  | Failure { code = "validation_failed" | "invalid_input"; _ } -> 2
  | Failure { code = "not_found"; _ } -> 3
  | Failure { code = "conflict"; _ } -> 4
  | Failure { code = "system_error"; _ } -> 70
  | Failure _ -> 1

(* {1 Shared} *)

(* Stores a global option that takes a path. *)
let with_path (options : Opening.options) flag value =
  match flag with
  | "--root" -> { options with root = Some value }
  | "--git-dir" -> { options with git_dir = Some value }
  | _ -> { options with db = Some value }

let takes_path flag = List.mem flag [ "--root"; "--git-dir"; "--db" ]
let missing_path flag = Args.usage_error (flag ^ " requires a path")

(* Opens the state a tool needs, runs it there and closes the state again. *)
let run_tool options argv (tool : Tools.t) input ~before =
  Opening.notice options argv;
  let context =
    if Surface.is_read_only tool input then Opening.open_read options else Opening.open_ options
  in
  Task.protect
    ~finally:(fun () -> Opening.close context)
    (fun () ->
      before context;
      Tools.start tool context input)

(* {1 Generic tool interface: tools, describe, call, <tool>, skill, mcp} *)

let bare name = Text.replace_all (Text.replace_all name "-" "") "_" ""
let normalize name = Text.lowercase (bare name)
let find_tool name = List.find_opt (fun (t : Tools.t) -> normalize t.name = normalize name) Surface.tools

let tool_json (tool : Tools.t) =
  Json.record
    [
      ("name", Json.text tool.name);
      ("description", Json.text tool.description);
      ("whenToUse", Json.text "");
      ("readOnly", Json.boolean tool.read_only);
      ("sideEffects", Json.text (Tools.side_effects tool));
      ("inputSchema", tool.schema.json);
    ]

let describe (tool : Tools.t) =
  let row (name, (schema : Json_schema.t)) =
    Text.concat " | "
      [
        name;
        Json_schema.kind_name schema;
        string_of_bool (List.mem name tool.schema.required);
        Json_schema.description schema;
      ]
  in
  tool.name ^ "\n" ^ tool.description ^ "\nUse when: \nNot for: \nRead only: "
  ^ string_of_bool tool.read_only ^ "\n\nParameter | Type | Required | Description\n"
  ^ Text.concat "\n" (List.map row tool.schema.properties)
  ^ "\n\n"
  ^ Json.print_pretty tool.schema.json
  ^ "\n"

let list_tools separator =
  Text.concat "\n" (List.map (fun (t : Tools.t) -> t.name ^ separator ^ t.description) Surface.tools) ^ "\n"

let overview =
  bin ^ " " ^ Version.current ^ "\n" ^ about ^ "\n\nUsage: " ^ bin
  ^ " [--db path] <command>\n\
     Commands: tools [--json], describe <tool>, call <tool> [JSON|-], <tool> --parameter value, mcp, \
     skill\n\
     Options: --help, --version [--short|--json], --compact\n\n" ^ list_tools "  "

let parse_boolean = function
  | "true" -> Json.boolean true
  | "false" -> Json.boolean false
  | _ -> Fault.other "Expected true or false"

let coerce (tool : Tools.t) name (schema : Json_schema.t) value =
  match (Option.bind name (Surface.parser tool), Json_schema.kind_name schema) with
  | Some parse, _ -> parse value
  | None, "integer" -> Json.number (Num.of_text value)
  | None, "boolean" -> parse_boolean value
  | None, ("object" | "array") -> Json.parse value
  | None, _ -> Json.text value

exception Misused of string

(* The input that flags named after its fields spell out. *)
let rec parameters (tool : Tools.t) values = function
  | [] -> Json.record values
  | flag :: rest when Text.starts_with flag "--" -> (
      let flag, inline = Args.split_flag flag in
      let key = Text.from flag 2 in
      match List.find_opt (fun (name, _) -> normalize name = normalize key) tool.schema.properties with
      | None -> raise (Misused ("Unknown parameter: " ^ key))
      | Some (name, schema) ->
          let stands_alone = function [] -> true | next :: _ -> next = "" || Text.starts_with next "--" in
          let raw, rest =
            match (inline, rest) with
            | Some raw, _ -> (raw, rest)
            | None, _ when Json_schema.kind_name schema = "boolean" && stands_alone rest -> ("true", rest)
            | None, raw :: rest -> (raw, rest)
            | None, [] -> raise (Misused ("Missing value: " ^ key))
          in
          let raw = if Surface.takes_file tool name then Args.read_file raw key else raw in
          let value =
            match schema.items with
            | Some items when not (Text.starts_with raw "[") ->
                let prior = Option.fold ~none:[] ~some:Json.items (List.assoc_opt name values) in
                Json.list Fun.id (prior @ [ coerce tool None items raw ])
            | _ -> coerce tool (Some name) schema raw
          in
          parameters tool (Json.assign values name value) rest)
  | flag :: _ -> raise (Misused ("Expected parameter flag: " ^ flag))

let input_of tool command args =
  match args with
  | _ when command <> "call" -> parameters tool [] args
  | _ :: _ :: _ -> raise (Misused "Expected a single JSON argument")
  | [ "-" ] -> Json.parse (Host.read_stdin ())
  | [ raw ] -> Json.parse raw
  | [] -> Json.parse (if Host.stdin_is_tty () then "{}" else Host.read_stdin ())

(* Takes the global options out, wherever they are before a lone [--]. *)
let generic_options args =
  let rec scan options compact kept = function
    | ([] | "--" :: _) as rest -> (options, compact, List.rev_append kept rest)
    | "--compact" :: rest -> scan options true kept rest
    | token :: rest -> (
        match (Args.split_flag token, rest) with
        | (flag, _), _ when not (takes_path flag) -> scan options compact (token :: kept) rest
        | (flag, Some value), _ when value <> "" -> scan (with_path options flag value) compact kept rest
        | (flag, None), value :: rest when value <> "" && not (Text.starts_with value "--") ->
            scan (with_path options flag value) compact kept rest
        | (flag, _), _ -> missing_path flag)
  in
  scan Opening.anywhere false [] args

let call options argv ~compact ~fail tool input =
  match Json_schema.validate tool.Tools.schema input with
  | _ :: _ as problems -> fail 2 (Text.concat "\n" problems)
  | [] ->
      let* result = run_tool options argv tool input ~before:ignore in
      Host.out (json_line ~compact (Tool.to_json result));
      exit (exit_code result)

let generic argv =
  let json = List.mem "--json" argv && not (List.mem "tools" argv) in
  let fail code message =
    complain ~json "cli_error" message;
    exit code
  in
  let is_skipped token = List.mem token [ "--quiet"; "-q"; "--no-color" ] || (json && token = "--json") in
  let print text =
    Host.out text;
    exit 0
  in
  let run () =
    let options, compact, args = generic_options (List.filter (fun t -> not (is_skipped t)) argv) in
    let command, args = match args with [] -> ("help", []) | command :: args -> (command, args) in
    match command with
    | "help" | "--help" | "-h" -> print overview
    | "version" -> print (version argv)
    | "tools" ->
        print
          (if List.mem "--json" args then
             json_line ~compact:false (Json.list tool_json Surface.tools)
           else list_tools "\t")
    | "skill" -> print (Skill.command args)
    | "mcp" ->
        Opening.check_default options;
        Done (Serve_mcp options)
    | _ -> (
        let name, args =
          match args with
          | _ when command <> "call" && command <> "describe" -> (command, args)
          | name :: args -> (name, args)
          | [] -> ("", [])
        in
        match find_tool name with
        | None -> fail 2 ("Unknown tool: " ^ name)
        | Some tool when command = "describe" -> print (describe tool)
        | Some tool -> (
            match input_of tool command args with
            | input -> call options argv ~compact ~fail tool input
            | exception Misused message -> fail 2 message
            | exception Opening.Refused { message; _ } -> fail 2 ("Invalid input: " ^ message)
            | exception error -> fail 2 ("Invalid input: " ^ Fault.message error)))
  in
  Task.catch run (function
    | Opening.Refused { message; _ } -> fail 2 message
    | error -> fail 70 (Fault.message error))

(* {1 Command interface} *)

(** What the global flags said, as far as they have been read: an error is reported accordingly. *)
type globals = {
  mutable options : Opening.options;
  mutable json : bool;
  mutable quiet : bool;
  mutable compact : bool;
  mutable help : bool;
}

(* Flags that take a value, which must not be mistaken for a global flag. *)
let takes_value token =
  Surface.is_edit_flag token
  || List.exists
       (fun (tool : Tools.t) ->
         List.exists
           (fun (name, schema) -> Json_schema.kind_name schema <> "boolean" && token = "--" ^ Args.kebab name)
           tool.schema.properties)
       Surface.tools

(** Reads the global flags, which may appear anywhere before [--], and answers the other tokens. *)
let read_globals g argv =
  let rec scan kept = function
    | ([] | "--" :: _) as rest -> List.rev_append kept rest
    | "--json" :: rest ->
        g.json <- true;
        scan kept rest
    | ("--quiet" | "-q") :: rest ->
        g.quiet <- true;
        scan kept rest
    | "--compact" :: rest ->
        g.compact <- true;
        scan kept rest
    | ("--help" | "-h") :: rest ->
        g.help <- true;
        scan kept rest
    | "--no-color" :: rest -> scan kept rest
    | token :: rest -> (
        let store flag value rest =
          g.options <- with_path g.options flag value;
          scan kept rest
        in
        let is_flag flag value =
          if flag = "--db" then Args.looks_like_flag value else Text.starts_with value "--"
        in
        match (Args.split_flag token, rest) with
        | (flag, inline), _ when takes_path flag -> (
            match (inline, rest) with
            | Some value, _ when value <> "" -> store flag value rest
            | None, value :: rest when value <> "" && not (is_flag flag value) -> store flag value rest
            | _ -> missing_path flag)
        | _, value :: rest when takes_value token -> scan (value :: token :: kept) rest
        | _ -> scan (token :: kept) rest)
  in
  scan [] argv

let rec starts_with_path path args =
  match (path, args) with
  | [], _ -> true
  | (part : string) :: path, arg :: args -> part = arg && starts_with_path path args
  | _ :: _, [] -> false

let find_command args =
  List.find_opt (fun (command : Surface.command) -> starts_with_path command.path args) Surface.commands

let unknown_command args = Args.usage_error ("Unknown command: " ^ Text.concat " " args)

let state options =
  "State: DB " ^ Opening.database options ^ "\nRoot " ^ Opening.root options ^ "\nGit "
  ^ Opening.git_dir options
  ^ "\n\
     Environment: GHOSTPAW_GRIMOIRE_DB, GHOSTPAW_GRIMOIRE_ROOT, GHOSTPAW_GRIMOIRE_GIT_DIR\n\
     Default DB notice: stderr; suppress with -q/--quiet or GHOSTPAW_QUIET=1. \
     GHOSTPAW_GRIMOIRE_REQUIRE_EXPLICIT=1 refuses default DB and bare hone; pass spell paths or --all."

let help options args =
  match find_command args with
  | Some command -> Args.help (Surface.spec command)
  | None ->
      let prefix = Text.concat " " args in
      let is_meant command = Text.starts_with (Surface.path_name command) prefix in
      let matching = List.filter is_meant Surface.commands in
      if matching = [] then unknown_command args
      else
        bin ^ " " ^ Version.current ^ "\n" ^ about ^ "\n\n" ^ state options ^ "\n\nCommands:\n"
        ^ Text.concat "\n"
            (List.map
               (fun (command : Surface.command) -> "  " ^ Surface.path_name command ^ "  " ^ command.about)
               matching)
        ^ "\n\
          \  mcp, skill, tools [--json], describe <tool>, call <tool> [JSON|-], completions \
           <bash|zsh|fish>, version\n\
           Global flags: --db <path>, --root <path>, --git-dir <path>, --json, -q, --quiet, --compact, \
           --help/-h, --version/-V/-v, --no-color\n"

let list_choices command choices =
  let name = Surface.path_name command in
  "Usage: " ^ bin ^ " " ^ name ^ " <view>\n"
  ^ Text.concat "\n"
      (List.map (fun choice -> "  " ^ name ^ " " ^ choice ^ "  Review the " ^ choice ^ " view.") choices)
  ^ "\n"

(* {2 Input} *)

let read_object () =
  let raw = Host.read_stdin () in
  if Text.is_blank raw then []
  else
    match Json.parse raw with
    | exception error when Fault.is_own error -> Args.usage_error "Invalid stdin JSON"
    | json when Json.is_object json -> Json.fields json
    | _ -> Args.usage_error "Expected stdin JSON object"

(** Fields from standard input, asked for by a final [-] or by the lack of any argument. *)
let with_stdin (command : Surface.command) (spec : Args.spec) rest =
  let skips_next token =
    (not (Text.contains token "="))
    && List.exists (fun (a : Args.argument) -> token = "--" ^ a.name && a.kind <> Boolean) spec.flags
  in
  let rec last_position index found = function
    | [] -> found
    | "--" :: rest -> last_ended (index + 1) found rest
    | token :: rest when Text.starts_with token "--" -> (
        match rest with
        | _ :: rest when skips_next token -> last_position (index + 2) found rest
        | _ -> last_position (index + 1) found rest)
    | token :: rest -> last_position (index + 1) (Some (index, token)) rest
  and last_ended index found = function
    | [] -> found
    | token :: rest -> last_ended (index + 1) (Some (index, token)) rest
  in
  match last_position 0 None rest with
  | Some (at, "-") -> (read_object (), List.filteri (fun index _ -> index <> at) rest)
  | _ when rest = [] && command.path <> [ "check" ] && not (Host.stdin_is_tty ()) -> (read_object (), rest)
  | _ -> ([], rest)

(** Takes the flags that build edits out of the arguments of [spell update]. *)
let read_edits rest =
  let found = ref [] in
  let rec scan kept = function
    | ([] | "--" :: _) as rest -> List.rev_append kept rest
    | token :: rest -> (
        match (Args.split_flag token, rest) with
        | (flag, _), _ when not (Surface.is_edit_flag flag) -> scan (token :: kept) rest
        | (flag, Some value), _ -> store flag value kept rest
        | (flag, None), value :: rest when not (Text.starts_with value "--") -> store flag value kept rest
        | (flag, None), _ -> Args.usage_error (flag ^ " requires a value"))
  and store flag value kept rest =
    let value = if flag = "--append-section" then value else Args.read_file value flag in
    found := (flag, value) :: !found;
    scan kept rest
  in
  let rest = scan [] rest in
  let given flag = List.filter_map (fun (name, value) -> if name = flag then Some value else None) (List.rev !found) in
  let last flag = List.assoc_opt flag !found in
  let old = given "--replace" and replacements = given "--with" in
  if List.length old <> List.length replacements then
    Args.usage_error "--replace and --with counts must match";
  let pair first second a b = Json.record [ (first, Json.text a); (second, Json.text b) ] in
  let replace =
    if old = [] then []
    else [ ("replace", Json.list Fun.id (List.map2 (pair "old" "with") old replacements)) ]
  in
  let section =
    match (last "--append-section", last "--body") with
    | None, None -> []
    | Some heading, Some body -> [ ("appendSection", pair "heading" "body" heading body) ]
    | _ -> Args.usage_error "--append-section requires --body"
  in
  (replace @ section, rest)

let missing_field problem =
  if Text.starts_with problem "$." && Text.ends_with problem ": required" then
    let name = Text.sub problem 2 (Text.length problem - 12) in
    if name = "" || Text.contains name ":" then None else Some name
  else None

let check_input (command : Surface.command) spec input =
  match Json_schema.validate command.tool.schema input with
  | [] -> ()
  | problems ->
      let missing = List.filter_map missing_field problems in
      Args.usage_error
        ((if missing = [] then Text.concat "\n" problems
          else "Missing required argument: " ^ Text.concat ", " missing ^ ".")
        ^ " " ^ Args.usage spec ^ ". See " ^ spec.command ^ " --help.")

let without name = List.filter (fun (key, _) -> key <> name)
let spread = List.fold_left (fun fields (name, value) -> Json.assign fields name value)

(* What a command was told to do, and whether it is a hone of everything that nobody asked for. *)
let read_input (command : Surface.command) rest =
  let spec = Surface.spec command in
  let base, rest = with_stdin command spec rest in
  let edits, rest = if Surface.is_update command then read_edits rest else ([], rest) in
  let fixed = Option.fold ~none:[] ~some:(fun (name, value) -> [ (name, Json.text value) ]) command.fixed in
  let fields = spread (spread (spread base (Args.parse rest spec)) edits) fixed in
  let is_bare, fields =
    if not (Surface.is_hone command) then (false, fields)
    else
      let has_paths =
        match List.assoc_opt "paths" fields with
        | Some paths -> Json.items paths <> [] || (Json.is_text paths && Json.to_text paths <> "")
        | None -> false
      in
      let wants_all = Option.fold ~none:false ~some:Json.is_truthy (List.assoc_opt "all" fields) in
      if wants_all && has_paths then Args.usage_error "--all cannot be combined with spell paths";
      let is_bare = not (wants_all || has_paths) in
      if is_bare && Opening.must_be_explicit () then
        Args.usage_error "pass spell paths or --all; bare hone will require --all in a future minor";
      (is_bare, without "all" fields)
  in
  let input = Json.record fields in
  check_input command spec input;
  (input, is_bare)

(* {2 Results} *)

(* An inspected spell without its content and history. *)
let summary_of_inspection result =
  let data = Json.get result "data" in
  let history = Json.items (Json.get data "history") in
  let spell = without "body" (Json.fields (Json.get data "spell")) in
  let data =
    spread
      (without "history" (Json.fields data))
      [
        ("spell", Json.record spell);
        ("historyCount", Json.int (List.length history));
        ("lastCommit", match history with last :: _ -> last | [] -> Json.null);
      ]
  in
  Json.record (spread (Json.fields result) [ ("data", Json.record data) ])

let print_result g (tool : Tools.t) (result : Tool.t) =
  let json = Tool.to_json result in
  if g.compact && tool.name = "inspect_grimoire_item" && Tool.is_ok result then
    json_line ~compact:true (summary_of_inspection json)
  else json_line ~compact:g.compact json

(* A write in a few words, for a person at a terminal. *)
let print_write (result : Tool.t) =
  let hash name =
    match result.body with
    | Success data | No_op data -> (
        match Json.get data name with hash when Json.is_text hash -> Json.to_text hash | _ -> "")
    | Failure _ -> ""
  in
  let is_no_op = match result.body with No_op _ -> true | _ -> false in
  let line label hash = label ^ " " ^ Codec.short hash ^ "\n" in
  result.summary ^ "\n"
  ^
  match (hash "commitHash", hash "rollbackHash") with
  | "", "" -> ""
  | "", rollback -> line "rollback" rollback
  | commit, _ -> line (if is_no_op then "rollback" else "commit") commit

let report g (tool : Tools.t) (result : Tool.t) =
  (match result.body with
  | Failure { message; recovery; _ } ->
      Host.err (message ^ "\n" ^ match recovery with Some text -> text ^ "\n" | None -> "")
  | Success _ | No_op _ -> ());
  if g.json || not (Host.stdout_is_tty ()) then Host.out (print_result g tool result)
  else if Tool.is_ok result then (
    Host.out (if tool.read_only then print_result g tool result else print_write result);
    if not g.quiet then
      List.iter
        (fun ({ code; text } : Tool.warning) ->
          if code <> "empty_result" then Host.err ("warning: " ^ text ^ "\n"))
        result.warnings);
  exit_code result

let warn_of_bare_hone (context : Tools.context) =
  Host.err
    ("WARNING: sealing pending edits: "
    ^ Text.concat ", " (Seal.pending context.repository)
    ^ "\npass spell paths or --all; bare hone will require --all in a future minor\n")

let execute g argv (command : Surface.command) rest =
  let input, is_bare = read_input command rest in
  let before context = if is_bare then warn_of_bare_hone context in
  let* result = run_tool g.options argv command.tool input ~before in
  exit (report g command.tool result)

let command_line g argv =
  let args = read_globals g argv in
  let print text =
    Host.out text;
    exit 0
  in
  match args with
  | "version" :: _ -> print (version argv)
  | "help" :: args -> print (help g.options args)
  | [] -> print (help g.options [])
  | _ when g.help -> print (help g.options args)
  | ("completion" | "completions") :: rest -> (
      match rest with
      | (("bash" | "zsh" | "fish") as shell) :: _ -> print (Completion.script shell)
      | _ -> Args.usage_error "Expected completion shell: bash, zsh or fish")
  | _ -> (
      match find_command args with
      | Some command -> (
          let rest = List.filteri (fun index _ -> index >= List.length command.path) args in
          match Surface.choices command with
          | _ :: _ as choices when rest = [] -> print (list_choices command choices)
          | _ -> execute g argv command rest)
      | None ->
          let is_noun (command : Surface.command) =
            match (command.path, args) with noun :: _ :: _, [ arg ] -> noun = arg | _ -> false
          in
          if List.exists is_noun Surface.commands then print (help g.options args)
          else unknown_command args)

(** The first bare word decides between the command and the generic tool interface. *)
let is_generic argv =
  let rec first = function
    | flag :: _ :: rest when takes_path flag -> first rest
    | token :: rest when Text.starts_with token "-" -> first rest
    | token :: _ -> Some token
    | [] -> None
  in
  match first argv with
  | None -> false
  | Some ("tools" | "describe" | "call" | "mcp" | "skill") -> true
  | Some word -> List.exists (fun (tool : Tools.t) -> bare tool.name = bare word) Surface.tools

let run argv =
  if List.exists is_version (Opening.before_separator argv) then (
    Host.out (version argv);
    exit 0)
  else if is_generic argv then generic argv
  else
    let g =
      { options = Opening.anywhere; json = false; quiet = Host.env "GHOSTPAW_QUIET" = Some "1"; compact = false; help = false }
    in
    Task.catch
      (fun () -> command_line g argv)
      (function
        | Opening.Refused { code; message } ->
            complain ~json:g.json code message;
            exit 2
        | error ->
            complain ~json:g.json "internal_error" (Fault.message error);
            exit 70)
