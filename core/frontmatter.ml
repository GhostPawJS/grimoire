(** The YAML subset at the top of a SKILL.md: scalars, block scalars and one level of maps. *)

let is_comment line =
  let trimmed = Text.trim line in
  trimmed = "" || Text.starts_with trimmed "#"

let inner value = if Text.length value < 2 then "" else Text.sub value 1 (Text.length value - 2)

let strip_quotes value =
  if Text.starts_with value "\"" && Text.ends_with value "\"" then
    match Json.parse value with parsed -> Json.to_text parsed | exception error when Fault.is_own error -> inner value
  else if Text.starts_with value "'" && Text.ends_with value "'" then Text.replace_all (inner value) "''" "'"
  else value

let is_block = function ">" | "|" | ">+" | ">-" | "|+" | "|-" -> true | _ -> false

let rec drop_breaks text =
  if Text.ends_with text "\n" then drop_breaks (Text.sub text 0 (Text.length text - 1)) else text

(* A block scalar: [>] folds single line breaks, [|] keeps them. *)
let block_text mode lines =
  let indents = List.filter_map (fun line -> if Text.is_blank line then None else Some (Text.indentation line)) lines in
  let indent = match indents with [] -> 0 | first :: rest -> List.fold_left min first rest in
  let lines = List.map (fun line -> if Text.is_blank line then "" else Text.outdent line indent) lines in
  let is_open line = line <> "" && Text.indentation line = 0 in
  let is_deeper line = Text.indentation line > 0 in
  let[@tail_mod_cons] rec fold = function
    | [] -> []
    | [ last ] -> [ last; "\n" ]
    | line :: (next :: _ as rest) ->
        let gap =
          if Text.starts_with mode "|" || is_deeper line || is_deeper next then "\n"
          else if is_open line && is_open next then " "
          else if line <> "" || next = "" then "\n"
          else ""
        in
        line :: gap :: fold rest
  in
  let text = Text.concat "" (fold lines) in
  if Text.ends_with mode "+" then text
  else if Text.ends_with mode "-" then drop_breaks text
  else if text = "" then ""
  else drop_breaks text ^ "\n"

(* The lines that belong to a value because they are indented deeper than its key. *)
let rec split_block indent taken = function
  | line :: rest when Text.indentation line > indent || Text.is_blank line -> split_block indent (line :: taken) rest
  | rest -> (List.rev taken, rest)

(* The same for a plain value, which goes on in deeper lines up to a blank one. *)
let rec continue indent taken = function
  | line :: rest when Text.indentation line > indent && not (Text.is_blank line) ->
      continue indent (Text.trim line :: taken) rest
  | rest -> ((match taken with [ value ] -> value | _ -> Text.concat " " (List.rev taken)), rest)

type value = Scalar of Json.t | Map of (string, Json.t) Tbl.t

(* JavaScript objects have no ordinary field of this name, so releases before dropped it. *)
let without_proto fields = List.filter (fun (key, _) -> key <> "__proto__") fields

(* Reads line by line into [fields], or into [map] below a key without a value. *)
let rec read fields map = function
  | [] -> ()
  | line :: rest -> (
      match Text.index line ":" with
      | None -> read fields map rest
      | Some colon ->
          let key = Text.trim (Text.sub line 0 colon) in
          if Text.starts_with key "#" then read fields map rest
          else
            let key = strip_quotes key in
            let raw = Text.trim (Text.from line (colon + 1)) in
            let indent = Text.indentation line in
            let map = if indent = 0 then None else map in
            if raw = "" && indent = 0 then (
              let map = Tbl.create () in
              Tbl.set fields key (Map map);
              read fields (Some map) rest)
            else
              let value, rest =
                if is_block raw then
                  let lines, rest = split_block indent [] rest in
                  (Json.text (block_text raw lines), rest)
                else
                  let text, rest = continue indent [ raw ] rest in
                  ( (match text with
                    | "true" when indent = 0 -> Json.boolean true
                    | "false" when indent = 0 -> Json.boolean false
                    | _ -> Json.text (strip_quotes text)),
                    rest )
              in
              (match map with
              | Some map -> Tbl.set map key (Json.text (Json.display value))
              | None -> Tbl.set fields key (Scalar value));
              read fields map rest)

(** The fields of a block in their order: texts, booleans and maps of texts. *)
let parse block =
  let fields = Tbl.create () in
  read fields None (Text.split (Text.replace_all block "\r" "") "\n");
  Tbl.bindings fields |> without_proto
  |> List.map (function
       | key, Scalar value -> (key, value)
       | key, Map map -> (key, Json.dictionary (without_proto (Tbl.bindings map))))

(* {1 Warnings} *)

let is_word_character code =
  (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code = 95 || code = 45

(* What follows the key and its colon in a trimmed line. *)
let value_of line =
  let size = Text.length line in
  let breaks = "\r" :: Text.unicode_breaks in
  let after at =
    if at < size && Text.code line at = 58 then
      let value = Text.trim_start (Text.from line (at + 1)) in
      if List.exists (Text.contains value) breaks then None else Some value
    else None
  in
  let quoted quote =
    match Text.index (Text.from line 1) quote with Some stop when stop > 0 -> after (stop + 2) | _ -> None
  in
  let rec word at = if at < size && is_word_character (Text.code line at) then word (at + 1) else at in
  if Text.starts_with line "\"" then quoted "\""
  else if Text.starts_with line "'" then quoted "'"
  else match word 0 with 0 -> None | stop -> after stop

let opening_quote value =
  let quote = if Text.starts_with value "\"" then "\"" else if Text.starts_with value "'" then "'" else "" in
  if quote <> "" && (Text.length value = 1 || not (Text.ends_with value quote)) then Some quote else None

let is_unsupported value =
  match if value = "" then "" else Text.sub value 0 1 with
  | ">" | "|" -> not (is_block value)
  | "[" | "]" | "{" | "&" | "*" | "!" -> true
  | _ -> false

(** What {!parse} does not understand; [details] names the lines as well. *)
let warnings ~details block =
  let found = ref [] in
  let warn text = found := text :: !found in
  let unterminated line = warn ("Unterminated quoted frontmatter scalar" ^ if details then ": " ^ line else "") in
  (* [value]: the indentation of a key whose value may go on; [quote]: the one still open. *)
  let rec go ~value ~quote ~in_map = function
    | [] -> Option.iter (fun (_, line) -> unterminated line) quote
    | line :: rest when is_comment line -> go ~value ~quote ~in_map rest
    | line :: rest -> (
        let indent = Text.indentation line and trimmed = Text.trim line in
        match value with
        | Some start when indent > start ->
            let closes = match quote with Some (quote, _) -> Text.ends_with trimmed quote | None -> false in
            go ~value ~quote:(if closes then None else quote) ~in_map rest
        | _ -> (
            Option.iter (fun (_, line) -> unterminated line) quote;
            match value_of trimmed with
            | Some raw when indent = 0 || in_map ->
                if is_unsupported raw then
                  warn
                    ("Unsupported frontmatter value: "
                    ^ (if details then Text.sub trimmed 0 (Option.get (Text.index trimmed ":")) ^ ": " else "")
                    ^ raw);
                go
                  ~value:(if raw = "" then None else Some indent)
                  ~quote:(Option.map (fun quote -> (quote, trimmed)) (opening_quote raw))
                  ~in_map:(if indent = 0 then raw = "" else in_map)
                  rest
            | _ ->
                warn ("Unparsed frontmatter line: " ^ trimmed);
                go ~value:None ~quote:None ~in_map rest))
  in
  go ~value:None ~quote:None ~in_map:false (Text.split block "\n");
  List.rev !found
