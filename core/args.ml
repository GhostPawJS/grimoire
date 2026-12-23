(** Command-line grammar: typed flags and positionals. *)

type kind = String | Integer | Boolean

type argument = {
  name : string;
  kind : kind;
  shown : string;  (** type label in help *)
  repeated : bool;  (** a repeatable flag, or a variadic positional *)
  description : string;
  enum : string list;
  file : bool;  (** accepts [@path], [@-] and [@@literal] *)
  parse : (string -> Json.t) option;
}

type spec = {
  command : string;
  about : string;
  flags : argument list;
  positionals : argument list;
  required : string list;  (** input fields that may also come from standard input *)
}

let usage_error message = Opening.refuse message

(* {1 Names} *)

let is_letter ~from code = code >= from && code < from + 26

(** [noteIds] as a flag: [note-ids]. *)
let kebab name =
  Text.concat ""
    (List.init (Text.length name) (fun index ->
         let letter = Text.sub name index 1 in
         if is_letter ~from:65 (Text.code name index) then "-" ^ Text.lowercase letter else letter))

(** The input field of a flag: [note-ids] and [note_ids] both mean [noteIds]. *)
let key name =
  let size = Text.length name in
  let rec spell parts at =
    if at >= size then Text.concat "" (List.rev parts)
    else
      let letter = Text.sub name at 1 in
      if (letter = "-" || letter = "_") && at + 1 < size && is_letter ~from:97 (Text.code name (at + 1)) then
        spell (Text.capitalize (Text.sub name (at + 1) 1) :: parts) (at + 2)
      else spell (letter :: parts) (at + 1)
  in
  spell [] 0

(* {1 Values} *)

(** Resolves a value that may name a file. *)
let read_file raw name =
  if not (Text.starts_with raw "@") then raw
  else
    let path = Text.from raw 1 in
    if Text.starts_with path "@" then path
    else if path = "" then
      usage_error ("Empty file path for " ^ name ^ "; use @@ for a literal leading @")
    else
      match if path = "-" then Some (Host.read_stdin ()) else Host.read_file path with
      | Some text -> text
      | None ->
          usage_error
            ("Cannot read value file for " ^ name ^ ": " ^ path
           ^ " (use @@ for a literal leading @)")

let convert argument raw =
  let value = if argument.file then read_file raw argument.name else raw in
  match argument.parse with
  | Some parse -> parse value
  | None ->
      let is_known = List.is_empty argument.enum || List.mem value argument.enum in
      (match argument.kind with
      | String when is_known -> Json.text value
      | String -> usage_error (argument.name ^ " must be one of: " ^ Text.concat ", " argument.enum)
      | Integer ->
          let number = Num.of_text value in
          if Text.is_blank value || not (Num.is_integer number) then
            usage_error ("Expected integer for " ^ argument.name ^ ": " ^ value)
          else Json.number number
      | Boolean -> (
          match value with
          | "true" -> Json.boolean true
          | "false" -> Json.boolean false
          | _ -> usage_error ("Expected boolean for " ^ argument.name)))

(* {1 Parsing} *)

(* [--db] style lookahead: such a token is never consumed as a value. *)
let looks_like_flag token =
  Text.length token > 2 && Text.starts_with token "--" && is_letter ~from:97 (Text.code token 2 lor 32)

let unknown_flag flag name flags =
  let prefix = Text.first 3 name in
  let suggestion =
    if prefix = "" then None else List.find_opt (fun a -> Text.starts_with a.name prefix) flags
  in
  let allowed = Text.concat ", " (List.map (fun a -> "--" ^ a.name) flags) in
  usage_error
    ("Unknown flag: " ^ flag
    ^ (match suggestion with Some a -> "; did you mean --" ^ a.name ^ "?" | None -> "")
    ^ ". Allowed flags: "
    ^ if allowed = "" then "(none)" else allowed)

let split_flag token =
  match Text.index token "=" with
  | Some at -> (Text.sub token 0 at, Some (Text.from token (at + 1)))
  | None -> (token, None)

let strip prefix text = if Text.starts_with text prefix then Text.from text (Text.length prefix) else text
let bare_name flag = strip "no-" (if Text.starts_with flag "--" then strip "--" flag else strip "-" flag)

(** Parsed values in the order of their first assignment, by input field. *)
let parse argv spec =
  let values = ref [] in
  let set name value = values := Json.assign !values (key name) value in
  let assign argument raw =
    let value = convert argument raw in
    if argument.repeated then
      let prior =
        match List.assoc_opt (key argument.name) !values with Some list -> Json.items list | None -> []
      in
      set argument.name (Json.list Fun.id (prior @ [ value ]))
    else set argument.name value
  in
  let rec scan positions = function
    | [] -> List.rev positions
    | "--" :: rest -> List.rev_append positions rest
    | token :: rest when token = "-" || not (Text.starts_with token "-") ->
        scan (token :: positions) rest
    | token :: rest -> (
        let flag, inline = split_flag token in
        let is_negative = Text.starts_with flag "--no-" in
        let name = bare_name flag in
        match List.find_opt (fun a -> a.name = name || key a.name = key name) spec.flags with
        | None -> unknown_flag flag name spec.flags
        | Some argument -> (
            if is_negative && argument.kind <> Boolean then
              usage_error ("--no-" ^ argument.name ^ " requires a boolean flag");
            match (inline, rest) with
            | Some raw, _ ->
                assign argument raw;
                scan positions rest
            | None, _ when argument.kind = Boolean ->
                assign argument (if is_negative then "false" else "true");
                scan positions rest
            | None, next :: rest when not (looks_like_flag next) ->
                assign argument next;
                scan positions rest
            | None, _ -> usage_error ("Missing value: --" ^ argument.name)))
  in
  let rec place positions arguments =
    match (positions, arguments) with
    | [], _ -> ()
    | position :: _, [] -> usage_error ("Unexpected positional: " ^ position)
    | _, argument :: _ when argument.repeated ->
        set argument.name (Json.list (convert argument) positions)
    | position :: positions, argument :: rest ->
        set argument.name (convert argument position);
        place positions rest
  in
  place (scan [] argv) spec.positionals;
  !values

(* {1 Help} *)

let usage spec =
  let is_needed flag =
    List.mem (key flag.name) spec.required
    && not (List.exists (fun p -> key p.name = key flag.name) spec.positionals)
  in
  Text.concat " "
    ((("Usage: " ^ spec.command)
     :: List.map (fun p -> "<" ^ p.name ^ (if p.repeated then "..." else "") ^ ">") spec.positionals)
    @ List.map (fun flag -> "--" ^ flag.name ^ " <" ^ flag.name ^ ">") (List.filter is_needed spec.flags)
    @ [ "[flags]" ])

let help spec =
  let describe a =
    a.name ^ "  " ^ a.shown
    ^ (if List.is_empty a.enum then "" else " (" ^ Text.concat "|" a.enum ^ ")")
    ^ (if a.file then " (@file, @- stdin, @@ literal @)" else "")
    ^ "  " ^ a.description
  in
  let lines prefix list = Text.concat "\n" (List.map (fun a -> prefix ^ describe a) list) in
  usage spec ^ "\nUse --flag=value for dash-leading values; -- ends flag parsing.\n" ^ spec.about
  ^ "\n\nPositionals:\n"
  ^ lines "  " spec.positionals
  ^ "\nFlags:\n"
  ^ lines "  --" spec.flags
  ^ "\n"
