(** The YAML subset at the top of a SKILL.md: scalars, block scalars and one level of maps. *)

let is_comment line = Text.is_blank line || Text.starts_with (Text.trim line) "#"

let strip_quotes value =
  let inner () = if Text.length value < 2 then "" else Text.sub value 1 (Text.length value - 2) in
  if Text.starts_with value "\"" && Text.ends_with value "\"" then
    match Json.parse value with parsed -> Json.to_text parsed | exception _ -> inner ()
  else if Text.starts_with value "'" && Text.ends_with value "'" then Text.replace_all (inner ()) "''" "'"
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
  let rec fold = function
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
  | line :: rest when Text.is_blank line || Text.indentation line > indent -> split_block indent (line :: taken) rest
  | rest -> (List.rev taken, rest)

let rec continue indent value = function
  | line :: rest when (not (Text.is_blank line)) && Text.indentation line > indent ->
      continue indent (value ^ " " ^ Text.trim line) rest
  | rest -> (value, rest)

type value = Scalar of Json.t | Map of (string, string) Tbl.t

(* JavaScript objects have no ordinary field of this name, so releases before dropped it. *)
let is_field key = key <> "__proto__"

let to_json table encode =
  Tbl.keys table |> List.filter is_field
  |> List.map (fun key -> (key, encode (Option.get (Tbl.find table key))))
  |> Json.dictionary

(** The fields of a block, as text, booleans and maps of texts. *)
let parse block =
  let fields = Tbl.create () in
  let rec go map = function
    | [] -> ()
    | line :: rest when is_comment line -> go map rest
    | line :: rest -> (
        match Text.index line ":" with
        | None -> go map rest
        | Some colon ->
            let key = strip_quotes (Text.trim (Text.sub line 0 colon)) in
            let raw = Text.trim (Text.from line (colon + 1)) in
            let indent = Text.indentation line in
            let map = if indent = 0 then None else map in
            if raw = "" && indent = 0 then (
              let map = Tbl.create () in
              Tbl.set fields key (Map map);
              go (Some map) rest)
            else
              let value, rest =
                if is_block raw then
                  let lines, rest = split_block indent [] rest in
                  (Json.text (block_text raw lines), rest)
                else
                  let text, rest = continue indent raw rest in
                  ( (match text with
                    | "true" when indent = 0 -> Json.boolean true
                    | "false" when indent = 0 -> Json.boolean false
                    | _ -> Json.text (strip_quotes text)),
                    rest )
              in
              (match map with
              | Some map -> Tbl.set map key (Json.display value)
              | None -> Tbl.set fields key (Scalar value));
              go map rest)
  in
  go None (Text.split (Text.replace_all block "\r" "") "\n");
  to_json fields (function Scalar value -> value | Map map -> to_json map Json.text)

(* {1 Warnings} *)

let is_word_character code =
  (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code = 95 || code = 45

(* What follows the key and its colon in a trimmed line. *)
let value_of line =
  let size = Text.length line in
  let breaks = [ "\r"; "\u{2028}"; "\u{2029}" ] in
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
